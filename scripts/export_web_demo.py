"""Export rtl/*.mem quantized Int8 weights and nasa_b0005.csv to web_demo/sim_data.json."""

from __future__ import annotations

import csv
import json
from pathlib import Path


def load_mem_signed(path: Path, bits: int) -> list[int]:
    vals: list[int] = []
    mask = 1 << (bits - 1)
    mod = 1 << bits
    for line in path.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if not s:
            continue
        v = int(s, 16)
        if v & mask:
            v -= mod
        vals.append(v)
    return vals


def reshape(vals: list[int], rows: int, cols: int) -> list[list[int]]:
    assert len(vals) == rows * cols, f"Expected {rows * cols}, got {len(vals)}"
    return [vals[r * cols : (r + 1) * cols] for r in range(rows)]


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    rtl_dir = root / "rtl"
    out_dir = root / "web_demo"
    out_dir.mkdir(parents=True, exist_ok=True)

    weights = {
        "W1": reshape(load_mem_signed(rtl_dir / "weights_l1.mem", 8), 16, 6),
        "B1": load_mem_signed(rtl_dir / "biases_l1.mem", 32),
        "W2": reshape(load_mem_signed(rtl_dir / "weights_l2.mem", 8), 8, 16),
        "B2": load_mem_signed(rtl_dir / "biases_l2.mem", 32),
        "W3": reshape(load_mem_signed(rtl_dir / "weights_l3.mem", 8), 2, 8),
        "B3": load_mem_signed(rtl_dir / "biases_l3.mem", 32),
    }

    samples = []
    with (root / "nasa_b0005.csv").open("r", newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            samples.append(
                {
                    "seq": int(row["seq"]),
                    "mV": int(row["mV"]),
                    "mA": int(row["mA"]),
                    "dC": int(row["dC"]),
                    "true_soh10": int(row["true_soh10"]),
                    "pack_id": int(row["pack_id"]),
                }
            )

    out_path = out_dir / "sim_data.json"
    out_path.write_text(json.dumps({"weights": weights, "samples": samples}), encoding="utf-8")
    print(f"Wrote {out_path} ({len(samples)} samples)")


if __name__ == "__main__":
    main()
