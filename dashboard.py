"""Module 5: Live UART Bridge, ECDSA P-256 Verifier, and Web Dashboard Server.
Run:
  python dashboard.py --port COM4
  (Or offline rehearsal without board: python dashboard.py --sim)
Then open: http://localhost:8000
"""

import argparse
import csv
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import serial
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

# Matches s_demo_priv_key in signer.c (used as fallback if board booted before COM4 opened)
DEMO_PRIV_HEX = "4b912e7a10c3588f64d2093eb7419a5c2287f10d6ba435e81974c0528a3fd617"


def make_fallback_pubkey():
    priv_int = int(DEMO_PRIV_HEX, 16)
    priv_key = ec.derive_private_key(priv_int, ec.SECP256R1())
    return priv_key.public_key()


def verify_ecdsa_p256(pub_key, seq: int, claim10: int, wit10: int, pack_id: int, sig_hex: str) -> bool:
    if len(sig_hex) != 128 or sig_hex == ("0" * 128):
        return False
    try:
        raw = bytes.fromhex(sig_hex)
        r = int.from_bytes(raw[:32], "big")
        s = int.from_bytes(raw[32:], "big")
        der_sig = encode_dss_signature(r, s)
        msg = f"{seq},{claim10},{wit10},{pack_id}".encode("ascii")
        pub_key.verify(der_sig, msg, ec.ECDSA(hashes.SHA256()))
        return True
    except (ValueError, InvalidSignature):
        return False


class DemoState:
    def __init__(self, csv_path: str, port: str | None, sim: bool):
        self.lock = threading.Lock()
        self.samples = self._load_csv(csv_path)
        self.idx = 0
        self.seq_counter = 0
        self.running = True
        self.mode = "HONEST"  # HONEST, LIE, REPLAY, ROLLBACK, PACK_SWAP
        self.sim = sim
        self.port_name = port
        self.ser = None
        self.pub_key = make_fallback_pubkey()
        self.pubkey_source = "Board Default Key"
        self.last_sent_frame = None
        self.latest = {
            "seq": 0,
            "mV": 0,
            "mA": 0,
            "dC": 0,
            "claim_soh": 100.0,
            "wit_soh": 100.0,
            "pack_id": 1,
            "verdict": "WAITING",
            "reason": "READY",
            "sig_valid": False,
            "sig_hex": "",
            "mode": "HONEST",
            "running": True,
            "sim": sim,
            "pubkey_source": self.pubkey_source,
        }
        self.history = []
        self.logs = []

        if not self.sim:
            self.ser = serial.Serial(port, 115200, timeout=1.5)
            time.sleep(0.3)
            self.ser.reset_input_buffer()

    @staticmethod
    def _load_csv(path: str):
        rows = []
        with open(path, "r", newline="") as f:
            reader = csv.DictReader(f)
            for row in reader:
                rows.append({
                    "seq": int(row["seq"]),
                    "mV": int(row["mV"]),
                    "mA": int(row["mA"]),
                    "dC": int(row["dC"]),
                    "true_soh10": int(row["true_soh10"]),
                    "pack_id": int(row["pack_id"]),
                })
        return rows

    def set_mode(self, mode: str):
        with self.lock:
            self.mode = mode
            self.latest["mode"] = mode

    def toggle_running(self, run: bool):
        with self.lock:
            self.running = run
            self.latest["running"] = run

    def reset_stream(self):
        with self.lock:
            self.idx = 0
            self.seq_counter = 0
            self.mode = "HONEST"
            self.last_sent_frame = None
            self.history.clear()
            self.logs.clear()
            self.latest["mode"] = "HONEST"

    def _build_next_frame(self):
        sample = self.samples[self.idx]
        if self.mode == "REPLAY" and self.last_sent_frame is not None:
            return self.last_sent_frame

        self.seq_counter += 1
        seq = self.seq_counter
        mV = sample["mV"]
        mA = sample["mA"]
        dC = sample["dC"]
        claim10 = sample["true_soh10"]
        pack_id = sample["pack_id"]

        if self.mode == "LIE":
            claim10 = 950  # Fake 95.0% SoH
        elif self.mode == "ROLLBACK":
            seq = max(1, self.seq_counter - 5)
        elif self.mode == "PACK_SWAP":
            pack_id = 2

        frame = (seq, mV, mA, dC, claim10, pack_id)
        if self.mode in ("HONEST", "LIE"):
            self.last_sent_frame = frame
            self.idx = (self.idx + 1) % len(self.samples)
        return frame

    def step_loop(self):
        while True:
            time.sleep(0.75)
            with self.lock:
                if not self.running:
                    continue
                seq, mV, mA, dC, claim10, pack_id = self._build_next_frame()
                mode_snap = self.mode

            if self.sim:
                # Local rehearsal simulation only (used when --sim is passed)
                true10 = self.samples[max(0, (seq - 1) % len(self.samples))]["true_soh10"]
                if mode_snap == "REPLAY":
                    verdict, reason, sig_valid = "BLOCKED", "REPLAY", False
                    sig_hex = "0" * 128
                elif mode_snap == "ROLLBACK":
                    verdict, reason, sig_valid = "BLOCKED", "ROLLBACK", False
                    sig_hex = "0" * 128
                elif mode_snap == "PACK_SWAP":
                    verdict, reason, sig_valid = "BLOCKED", "PACK_SWAP", False
                    sig_hex = "0" * 128
                elif abs(claim10 - true10) > 30:
                    verdict, reason, sig_valid = "BLOCKED", "SOH_MISMATCH", False
                    sig_hex = "0" * 128
                else:
                    verdict, reason, sig_valid = "APPROVED", "OK", True
                    sig_hex = "sim_ecdsa_p256_" + ("a" * 113)
                wit10 = true10
            else:
                line_out = f"F,{seq},{mV},{mA},{dC},{claim10},{pack_id}\n"
                self.ser.write(line_out.encode("ascii"))

                verdict = "TIMEOUT"
                reason = "NO_RESPONSE"
                wit10 = 0
                sig_hex = "0" * 128
                sig_valid = False

                deadline = time.time() + 1.5
                while time.time() < deadline:
                    raw_line = self.ser.readline().decode("ascii", errors="ignore").strip()
                    if not raw_line:
                        continue
                    if raw_line.startswith("PUBKEY,"):
                        pk_hex = raw_line.split(",", 1)[1].strip()
                        if len(pk_hex) == 128:
                            with self.lock:
                                self.pub_key = ec.EllipticCurvePublicKey.from_encoded_point(
                                    ec.SECP256R1(), b"\x04" + bytes.fromhex(pk_hex)
                                )
                                self.pubkey_source = "Live UART from Arty A7-35T"
                        continue
                    if raw_line.startswith("RESET,"):
                        with self.lock:
                            self.idx = 0
                            self.last_sent_frame = None
                        continue
                    if raw_line.startswith("R,"):
                        parts = raw_line.split(",")
                        if len(parts) >= 7:
                            r_seq = int(parts[1])
                            claim10 = int(parts[2])
                            wit10 = int(parts[3])
                            verdict = parts[4]
                            reason = parts[5]
                            sig_hex = parts[6]
                            with self.lock:
                                pk = self.pub_key
                            sig_valid = verify_ecdsa_p256(pk, r_seq, claim10, wit10, pack_id, sig_hex)
                        break

            with self.lock:
                entry = {
                    "seq": seq,
                    "mV": mV,
                    "mA": mA,
                    "dC": dC,
                    "claim_soh": round(claim10 / 10.0, 1),
                    "wit_soh": round(wit10 / 10.0, 1),
                    "pack_id": pack_id,
                    "verdict": verdict,
                    "reason": reason,
                    "sig_valid": sig_valid,
                    "sig_hex": sig_hex,
                    "mode": mode_snap,
                    "running": self.running,
                    "sim": self.sim,
                    "pubkey_source": self.pubkey_source,
                }
                self.latest = entry
                self.history.append({
                    "seq": seq,
                    "claim": entry["claim_soh"],
                    "wit": entry["wit_soh"],
                    "verdict": verdict,
                })
                if len(self.history) > 40:
                    self.history.pop(0)
                self.logs.insert(0, entry)
                if len(self.logs) > 12:
                    self.logs.pop()


def make_handler(state: DemoState, html_path: str):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format, *args):
            return  # keep console clean

        def _send_json(self, obj, code=200):
            data = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path == "/" or self.path == "/index.html":
                with open(html_path, "rb") as f:
                    body = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif self.path == "/api/state":
                with state.lock:
                    payload = {
                        "latest": state.latest,
                        "history": list(state.history),
                        "logs": list(state.logs),
                    }
                self._send_json(payload)
            else:
                self.send_error(404)

        def do_POST(self):
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length) or b"{}")
            if self.path == "/api/mode":
                state.set_mode(body.get("mode", "HONEST"))
                self._send_json({"ok": True})
            elif self.path == "/api/control":
                action = body.get("action")
                if action == "pause":
                    state.toggle_running(False)
                elif action == "play":
                    state.toggle_running(True)
                elif action == "reset":
                    state.reset_stream()
                self._send_json({"ok": True})
            else:
                self.send_error(404)

    return Handler


def main():
    parser = argparse.ArgumentParser(description="BMS Witness Live Dashboard")
    parser.add_argument("--port", default="COM4", help="Serial port (default: COM4)")
    parser.add_argument("--csv", default="nasa_b0005.csv", help="Battery dataset CSV")
    parser.add_argument("--sim", action="store_true", help="Run offline without FPGA")
    args = parser.parse_args()

    here = os.path.dirname(os.path.abspath(__file__))
    csv_path = args.csv if os.path.isabs(args.csv) else os.path.join(here, args.csv)
    html_path = os.path.join(here, "index.html")

    state = DemoState(csv_path, args.port, args.sim)
    t = threading.Thread(target=state.step_loop, daemon=True)
    t.start()

    server = ThreadingHTTPServer(("127.0.0.1", 8000), make_handler(state, html_path))
    mode_txt = "SIMULATION" if args.sim else f"LIVE FPGA ({args.port})"
    print(f"BMS Witness Dashboard [{mode_txt}] running at http://localhost:8000")
    print("Press Ctrl+C to stop.")
    server.serve_forever()


if __name__ == "__main__":
    main()
