"""v2.0 Live UART Bridge, Hardware Benchmark Monitor, ECDSA P-256 Verifier & Web Dashboard.
Run:
  python dashboard_v2.py --port COM4
  (Offline simulation without board: python dashboard_v2.py --sim)
Then open: http://localhost:8000
"""

import argparse
import csv
import json
import os
import struct
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

try:
    import serial
except ImportError:
    serial = None

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

from train_tinyml import extract_features_int8, forward_int_exact
import numpy as np

DEMO_PRIV_HEX = "4b912e7a10c3588f64d2093eb7419a5c2287f10d6ba435e81974c0528a3fd617"


def make_fallback_keypair():
    priv_int = int(DEMO_PRIV_HEX, 16)
    priv_key = ec.derive_private_key(priv_int, ec.SECP256R1())
    return priv_key, priv_key.public_key()


def verify_ecdsa_p256_v2(
    pub_key, seq: int, claim10: int, wit10: int, anom: int, pack_id: int, sig_hex: str
) -> bool:
    if len(sig_hex) != 128 or sig_hex == ("0" * 128):
        return False
    try:
        raw = bytes.fromhex(sig_hex)
        r = int.from_bytes(raw[:32], "big")
        s = int.from_bytes(raw[32:], "big")
        der_sig = encode_dss_signature(r, s)
        msg = struct.pack(">IHHHH", seq, claim10, wit10, anom, pack_id)
        pub_key.verify(der_sig, msg, ec.ECDSA(hashes.SHA256()))
        return True
    except (ValueError, InvalidSignature):
        return False


def load_mem_signed(path: str, bits: int):
    vals = []
    mask = 1 << (bits - 1)
    mod = 1 << bits
    with open(path, "r") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            v = int(line, 16)
            if v & mask:
                v -= mod
            vals.append(v)
    return vals


class SimModel:
    """Bit-exact mirror of rtl/tinyml_dsp_accel.v + rtl/hw_witness_gate.v for --sim mode."""

    def __init__(self, rtl_dir: str):
        self.W1 = np.array(load_mem_signed(os.path.join(rtl_dir, "weights_l1.mem"), 8), dtype=np.int32).reshape(16, 6).T
        self.B1 = np.array(load_mem_signed(os.path.join(rtl_dir, "biases_l1.mem"), 32), dtype=np.int32)
        self.W2 = np.array(load_mem_signed(os.path.join(rtl_dir, "weights_l2.mem"), 8), dtype=np.int32).reshape(8, 16).T
        self.B2 = np.array(load_mem_signed(os.path.join(rtl_dir, "biases_l2.mem"), 32), dtype=np.int32)
        self.W3 = np.array(load_mem_signed(os.path.join(rtl_dir, "weights_l3.mem"), 8), dtype=np.int32).reshape(2, 8).T
        self.B3 = np.array(load_mem_signed(os.path.join(rtl_dir, "biases_l3.mem"), 32), dtype=np.int32)
        self.last_seq = 0
        self.locked_pack = None
        self.prev_mv = 4020
        self.prev_ma = -500
        self.prev_dc = 260
        self.r_int = 48

    def reset(self):
        self.last_seq = 0
        self.locked_pack = None
        self.prev_mv = 4020
        self.prev_ma = -500
        self.prev_dc = 260
        self.r_int = 48

    def step(self, seq: int, mv: int, ma: int, dc: int, claim10: int, pack_id: int):
        if abs(ma - self.prev_ma) >= 500:
            self.r_int = min(250, int(abs(mv - self.prev_mv) * 1000 // abs(ma - self.prev_ma)))
        feats = extract_features_int8(mv, ma, dc, self.prev_mv, self.prev_dc, self.r_int)
        ml_soh10, anom = forward_int_exact(feats, self.W1, self.B1, self.W2, self.B2, self.W3, self.B3)
        self.prev_mv, self.prev_ma, self.prev_dc = mv, ma, dc

        if mv > 4300 or mv < 2800 or dc > 450 or anom >= 128:
            return ml_soh10, anom, "BLOCKED", "FAULT_TRIP"
        if self.locked_pack is not None and pack_id != self.locked_pack:
            return ml_soh10, anom, "BLOCKED", "PACK_SWAP"
        if self.locked_pack is not None and seq == self.last_seq:
            return ml_soh10, anom, "BLOCKED", "REPLAY"
        if self.locked_pack is not None and seq < self.last_seq:
            return ml_soh10, anom, "BLOCKED", "ROLLBACK"
        if abs(claim10 - ml_soh10) > 30:
            return ml_soh10, anom, "BLOCKED", "SOH_MISMATCH"

        self.last_seq = seq
        self.locked_pack = pack_id
        return ml_soh10, anom, "APPROVED", "OK"


class DemoState:
    def __init__(self, csv_path: str, rtl_dir: str, port: str | None, sim: bool):
        self.lock = threading.Lock()
        self.samples = self._load_csv(csv_path)
        self.idx = 0
        self.seq_counter = 0
        self.running = True
        self.mode = "HONEST"  # HONEST, LIE, REPLAY, ROLLBACK, PACK_SWAP, FAULT_TRIP
        self.sim = sim
        self.port_name = port
        self.ser = None
        self.priv_key, self.pub_key = make_fallback_keypair()
        self.pubkey_source = "Sim Fallback Key (P-256)" if sim else "Board Default Key"
        self.last_sent_frame = None
        self.sim_model = SimModel(rtl_dir) if sim else None
        self.latest = {
            "seq": 0, "mV": 0, "mA": 0, "dC": 0,
            "claim_soh": 100.0, "wit_soh": 100.0, "pack_id": 1,
            "anom_score": 0, "xadc_temp_c": 36.5,
            "hw_cycles": 105, "sw_cycles": 0, "speedup": "--",
            "verdict": "WAITING", "reason": "READY",
            "sig_valid": False, "sig_hex": "",
            "mode": "HONEST", "running": True, "sim": sim,
            "pubkey_source": self.pubkey_source,
        }
        self.history = []
        self.logs = []

        if not self.sim:
            if serial is None:
                raise SystemExit("pyserial not installed")
            self.ser = serial.Serial(port, 115200, timeout=1.5)
            time.sleep(0.3)
            self.ser.reset_input_buffer()

    @staticmethod
    def _load_csv(path: str):
        rows = []
        with open(path, "r", newline="") as f:
            for row in csv.DictReader(f):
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
            if self.sim_model:
                self.sim_model.reset()
            self.history.clear()
            self.logs.clear()
            self.latest["mode"] = "HONEST"

    def _build_next_frame(self):
        sample = self.samples[self.idx]
        if self.mode == "REPLAY" and self.last_sent_frame is not None:
            return self.last_sent_frame

        self.seq_counter += 1
        seq = self.seq_counter
        mV, mA, dC = sample["mV"], sample["mA"], sample["dC"]
        claim10 = sample["true_soh10"]
        pack_id = sample["pack_id"]

        if self.mode == "LIE":
            claim10 = 950
        elif self.mode == "ROLLBACK":
            seq = max(1, self.seq_counter - 5)
        elif self.mode == "PACK_SWAP":
            pack_id = 2
        elif self.mode == "FAULT_TRIP":
            dC = 520   # 52.0 C thermal runaway spike
            mV = 3380  # Severe voltage collapse / ISC

        frame = (seq, mV, mA, dC, claim10, pack_id)
        if self.mode in ("HONEST", "LIE", "FAULT_TRIP"):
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
                wit10, anom, verdict, reason = self.sim_model.step(seq, mV, mA, dC, claim10, pack_id)
                xadc_c = 36.8
                hw_cyc = 105  # Exact XSim RTL pipeline cycle count
                sw_cyc = 0    # SW benchmark only measured on live MicroBlaze silicon
                if verdict == "APPROVED":
                    # Real local ECDSA P-256 signature over 12B canonical tuple in sim mode
                    msg = struct.pack(">IHHHH", seq, claim10, wit10, anom, pack_id)
                    der = self.priv_key.sign(msg, ec.ECDSA(hashes.SHA256()))
                    # Convert DER to 64-byte raw (r||s) for identical verification path
                    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
                    r, s = decode_dss_signature(der)
                    sig_hex = (r.to_bytes(32, "big") + s.to_bytes(32, "big")).hex()
                    sig_valid = verify_ecdsa_p256_v2(self.pub_key, seq, claim10, wit10, anom, pack_id, sig_hex)
                else:
                    sig_hex = "0" * 128
                    sig_valid = False
            else:
                line_out = f"F,{seq},{mV},{mA},{dC},{claim10},{pack_id}\n"
                self.ser.write(line_out.encode("ascii"))
                verdict, reason, wit10, anom = "TIMEOUT", "NO_RESPONSE", 0, 0
                xadc_c, hw_cyc, sw_cyc = 0.0, 0, 0
                sig_hex, sig_valid = "0" * 128, False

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
                    if raw_line.startswith("R,"):
                        parts = raw_line.split(",")
                        if len(parts) >= 11:
                            r_seq = int(parts[1])
                            claim10 = int(parts[2])
                            wit10 = int(parts[3])
                            verdict = parts[4]
                            reason = parts[5]
                            anom = int(parts[6])
                            xadc_raw = int(parts[7])
                            xadc_c = round((xadc_raw * 503.975 / 4096.0) - 273.15, 1)
                            hw_cyc = int(parts[8])
                            sw_cyc = int(parts[9])
                            sig_hex = parts[10]
                            with self.lock:
                                pk = self.pub_key
                            sig_valid = verify_ecdsa_p256_v2(
                                pk, r_seq, claim10, wit10, anom, pack_id, sig_hex
                            )
                        break

            speedup_txt = f"{sw_cyc / hw_cyc:.1f}x" if (hw_cyc > 0 and sw_cyc > 0) else "105 HW cyc (XSim)"
            with self.lock:
                entry = {
                    "seq": seq, "mV": mV, "mA": mA, "dC": dC,
                    "claim_soh": round(claim10 / 10.0, 1),
                    "wit_soh": round(wit10 / 10.0, 1),
                    "pack_id": pack_id,
                    "anom_score": anom,
                    "xadc_temp_c": xadc_c,
                    "hw_cycles": hw_cyc,
                    "sw_cycles": sw_cyc,
                    "speedup": speedup_txt,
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
                    "seq": seq, "claim": entry["claim_soh"], "wit": entry["wit_soh"], "anom": anom
                })
                if len(self.history) > 40:
                    self.history.pop(0)
                self.logs.insert(0, entry)
                if len(self.logs) > 12:
                    self.logs.pop()


def make_handler(state: DemoState, html_path: str):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format, *args):
            return

        def _send_json(self, obj, code=200):
            data = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path in ("/", "/index.html"):
                with open(html_path, "rb") as f:
                    body = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif self.path == "/api/state":
                with state.lock:
                    payload = {"latest": state.latest, "history": list(state.history), "logs": list(state.logs)}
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
                act = body.get("action")
                if act == "pause":
                    state.toggle_running(False)
                elif act == "play":
                    state.toggle_running(True)
                elif act == "reset":
                    state.reset_stream()
                self._send_json({"ok": True})
            else:
                self.send_error(404)

    return Handler


def main():
    parser = argparse.ArgumentParser(description="BMS Witness v2.0 Live Dashboard")
    parser.add_argument("--port", default="COM4")
    parser.add_argument("--csv", default="nasa_b0005.csv")
    parser.add_argument("--sim", action="store_true", help="Run offline Int8 TinyML+Crypto simulation")
    args = parser.parse_args()

    here = os.path.dirname(os.path.abspath(__file__))
    csv_path = args.csv if os.path.isabs(args.csv) else os.path.join(here, args.csv)
    rtl_dir = os.path.join(here, "rtl")
    html_path = os.path.join(here, "index_v2.html")

    state = DemoState(csv_path, rtl_dir, args.port, args.sim)
    threading.Thread(target=state.step_loop, daemon=True).start()

    server = ThreadingHTTPServer(("127.0.0.1", 8000), make_handler(state, html_path))
    print(f"BMS Witness v2.0 Dashboard [{'SIM' if args.sim else args.port}] at http://localhost:8000")
    server.serve_forever()


if __name__ == "__main__":
    main()
