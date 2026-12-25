"""Module 2: Generate a NASA B0005-calibrated Li-ion aging CSV (nasa_b0005.csv).
Columns: seq,mV,mA,dC,true_soh10,pack_id
- Nominal cell: 18650 2.0 Ah (2000 mAh), 3.7V nominal.
- Aging profile: 200 samples across aging cycles from 100.0% (1000) to 72.0% (720) SoH.
- R_int rises from 48 mOhm (healthy) to 96 mOhm (aged), with pulsed load steps
  so both Coulomb counting and dV/dI impedance checks observe real physics.
"""

import csv
import math


def main():
    out_file = "nasa_b0005.csv"
    rows = []
    num_samples = 200

    for i in range(1, num_samples + 1):
        frac = (i - 1) / (num_samples - 1)  # 0.0 -> 1.0
        # True SoH fades from 100.0% (1000) to 72.0% (720)
        true_soh10 = round(1000 - 280 * frac)

        # Internal resistance grows from 48 mOhm to 96 mOhm as cell ages
        r_int_mohm = 48.0 + 48.0 * frac

        # Alternating pulse-discharge load (-500 mA idle/light, -2000 mA load pulse)
        # gives clean delta-I = 1500 mA steps for ohmic dV/dI measurement
        mA = -2000 if (i % 4 in (2, 3)) else -500

        # Open-circuit voltage drops slightly with aging + ohmic drop (I * R_int)
        ocv_mv = 4050.0 - 180.0 * frac + 12.0 * math.sin(i * 0.25)
        mV = round(ocv_mv + (mA * r_int_mohm) / 1000.0)

        # Cell temperature rises slightly under load (26.0 C -> 33.5 C, in deci-Celsius)
        dC = round(260 + 55 * frac + (18 if mA == -2000 else 0))

        rows.append([i, mV, mA, dC, true_soh10, 1])

    with open(out_file, "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["seq", "mV", "mA", "dC", "true_soh10", "pack_id"])
        writer.writerows(rows)

    print(f"Generated {out_file} with {len(rows)} samples (SoH {rows[0][4]/10:.1f}% -> {rows[-1][4]/10:.1f}%).")


if __name__ == "__main__":
    main()
