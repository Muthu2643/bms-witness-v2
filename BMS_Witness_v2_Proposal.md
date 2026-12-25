# Technical Architecture Proposal (v2.0) — For Mentor Review & Approval

**Project Title:** Hardware-Accelerated Zero-Trust BMS Diagnostics, Fault Trip & Battery Passport Witness IP on Artix-7 FPGA  
**Target Platform:** Digilent Arty A7-35T (`xc7a35ticsg324-1L`)  
**Toolchain:** AMD Vivado 2026.2 · Vitis Unified 2026.2 · Python (PyTorch/NumPy + `pyserial` + `cryptography`)  
**Status:** v2.0 Re-Architecture Draft (Pending Mentor Verification to Begin Implementation)  
**Date:** 20 December 2026  

---

## 1. Honest Review of v1.0 & Reason for Re-Architecture

In **v1.0**, the system successfully implemented the end-to-end Battery Passport signing flow (`witness.c` + `signer.c` + `micro-ecc` ECDSA P-256 + `COM4` live dashboard), met timing (`WNS = +1.694 ns`, `WHS = +0.032 ns`), and passed `6/6` C unit tests.

However, from a core **ECE / FPGA architecture** standpoint, v1.0 had a critical weakness:
- **Sequential Soft-CPU Execution:** Both the physics check (`witness.c`) and hashing (`SHA-256`) ran as sequential C code on the `microblaze_0` soft processor.
- **Underutilized FPGA Fabric:** Per the routed v1.0 Vivado reports (`design_1_wrapper_utilization_placed.rpt`), the design used only **1,461 / 20,800 Slice LUTs (7.02%)**, **1,224 / 41,600 FFs (2.94%)**, **3 / 90 DSP48E1 slices (3.33%)**, and **0% of the on-chip XADC**—meaning the FPGA was effectively acting like a soft microcontroller rather than exploiting hardware parallelism or hardware-enforced security.

**Objective of v2.0:** Re-architect the project as a **genuine FPGA Hardware IP Prototype** (modeling an ASIC/SoC BMS security & TinyML co-processor) where **Verilog RTL executes parallel neural-physics inference, sub-microsecond fault tripping, non-bypassable security gating, and hardware SHA-256 concurrently**, and MicroBlaze is reduced strictly to a thin UART/ECDSA control bridge.

---

## 2. Structured Problem Statement: Why a BMS MCU Alone Is Insufficient

### 2.1 Five Structural Limitations of Conventional BMS MCUs

| ID | Problem in Conventional BMS MCU | Technical Root Cause | Why "Redesigning the Single BMS MCU" Fails |
| :--- | :--- | :--- | :--- |
| **P1** | **Conflict-of-Trust & OTA Mutability** *(EU Reg. 2023/1542 Art. 14 & 78(g))* | The main BMS MCU hosts CAN/UDS stacks, balancing logic, charger handshakes, and OTA bootloaders in mutable flash. | Letting the same BMS MCU certify its own State of Health (SoH) allows a patched/compromised firmware update to self-sign forged values (e.g., claiming `95%` SoH on a `72%` pack). |
| **P2** | **Sequential Execution & Interrupt Jitter** | CPU executes ADC reads, Coulomb counting, diagnostics, and comms sequentially inside RTOS loops. | During sudden over-current or internal short-circuit events, interrupt latency delays hardware trip response to milliseconds. |
| **P3** | **Low-Frequency Sampling Blindness** | Conventional BMS control loops sample V, I, T at `10–100 Hz` (`10–100 ms`). | Misses fast switching transients, high-frequency impedance shifts ($\Delta V / \Delta I$), early lithium plating, and incipient internal short-circuit (ISC) signatures. |
| **P4** | **Software-Bypassable Security Checks** | Plausibility thresholds and sequence checks live in C instructions (`if (approve)`). | Even TrustZone on the same MCU shares the clock, reset, power rail, and untrusted sensor-ingest path if data passes through the main MCU first. |
| **P5** | **CPU Bottleneck for On-Edge ML & Hashing** | Neural-network Multiply-Accumulate (MAC) operations and `SHA-256` rounds execute sequentially on an MCU ALU. | Forces OEMs to choose between blind external secure elements (`ATECC608B`) with zero physics awareness or skipping on-edge ML diagnostics entirely. |

### 2.2 Why an FPGA Co-Processor Prototype Instead of a Second Cheap MCU?

If a secondary witness only ran sequential C over UART, a second low-cost MCU would suffice. In **v2.0**, the FPGA performs four tasks that a second software MCU cannot execute deterministically on the same clock edge:
1. **True Hardware Concurrency:** Sub-microsecond fault trip (`10–20 ns`), parallel `DSP48E1` neural inference, and `SHA-256` hashing run in separate RTL hardware pipelines simultaneously with zero RTOS/interrupt jitter.
2. **Parallel `DSP48E1` MAC Array:** Hidden-layer TinyML neurons compute concurrently in hardware rather than sequentially in CPU loops, enabling a direct, measurable **RTL-vs-CPU cycle speedup** on the exact same silicon.
3. **Non-Bypassable Flip-Flop State Lock:** Monotonic sequence counters (`seq`), `pack_id` lock, and the signing-enable wire (`hw_allow`) live in dedicated FPGA flip-flops and combinational comparators—software cannot jump over or overwrite them.
4. **On-Chip High-Speed Analog Ingestion (`XADC`):** Direct `1 MSPS` dual 12-bit analog capture inside the FPGA fabric alongside digital pack telemetry.

*(Production Framing: In a real EV battery pack, an Artix-7 development board is not shipped inside the enclosure; the FPGA serves as the **pre-silicon R&D prototyping platform** to validate and size the custom Verilog RTL IP block before ASIC/SoC integration.)*

---

## 3. Proposed v2.0 FPGA Architecture

### 3.1 System Block Diagram

```text
  [Physical Analog (XADC 1 MSPS)] ──┐
  [Telemetry Stream (V, I, T, ...)] ─┴─► [1. hw_safety_trip.v (RTL)] ──────► 10-20 ns Trip Pin / Red LED0
                                                │ (Zero CPU latency)
                                                ▼
                                         [2. tinyml_dsp_accel.v (RTL)]
                                                │ Quantized Int8 MLP (6 -> 16 -> 8 -> 2)
                                                │ Weights in BRAM · Parallel MACs in DSP48E1
                                                │ Outputs: ml_soh_10, anomaly_score
                                                ▼
                                         [3. hw_witness_gate.v (RTL)]
                                                │ Hardware Flip-Flop & Comparator Checks:
                                                │  • seq > hw_last_seq   (blocks Replay/Rollback)
                                                │  • pack_id == hw_pack  (blocks Pack Swap)
                                                │  • |claim - ml_soh| <= tol & anomaly == 0
                                                │  • physical SW0 == 0
                                                ▼
                                         [4. sha256_rtl_core.v (RTL)]
                                                │ 64-round hardware SHA-256 over canonical record
                                                │ Physically gated by hw_allow == 1
                                                ▼
                                         [5. axi_bms_witness_ip.v <-> MicroBlaze (Thin Bridge)]
                                                │ Reads HW_ALLOW, HW_DIGEST[255:0], HW_CYCLES
                                                │ Executes ECDSA P-256 ONLY if HW_ALLOW == 1
                                                └─► UART COM4 (115200) -> Live Dashboard & Audit Log
```

### 3.2 Module-by-Module Hardware & Software Specification

1. **Module 1 — On-Edge TinyML Training & Int8 Quantization (`train_tinyml.py`)**
   - **Dataset:** NASA PCoE Battery Aging Dataset (`B0005`, `B0006`, `B0007`, `B0018`) augmented with labeled fault injections (Firmware SoH Lie, Sensor Drift/Spoofing, Incipient Internal Short / Thermal Spike).
   - **Model:** Fixed-point / Int8 **Multi-Layer Perceptron (`6 → 16 → 8 → 2`)**.
     - *6 Inputs:* `V`, `I`, `T`, `dV/dt`, `dT/dt`, `R_int = |dV/dI|`.
     - *2 Outputs:* `ML_SoH` (nonlinear health estimate) + `Anomaly_Score` (thermal/short-circuit fault probability).
   - **Output:** Verified `.mem` weight/bias initialization files loaded directly into FPGA Block RAM (`BRAM`) for Verilog synthesis, plus golden fixed-point test vectors.

2. **Module 2 — Parallel `DSP48E1` TinyML Accelerator (`tinyml_dsp_accel.v`)**
   - Pure Verilog RTL MAC array using Artix-7 **`DSP48E1`** slices, `BRAM` weight ROM, and hardware **ReLU + fixed-point rescaling**.
   - Computes layer neurons in parallel in deterministic clock cycles with a dedicated **start/done handshake** and **hardware cycle counter**.

3. **Module 3 — Real-Time Safety Trip & XADC Monitor (`xadc_afe_ingest.v` + `hw_safety_trip.v`)**
   - Integrates the Artix-7 **XADC IP** (`1 MSPS`, monitoring external analog pin voltage + on-chip die temperature) alongside incoming telemetry.
   - Evaluates hard over-voltage, over-temperature, and `anomaly_score > threshold` trips in **1–2 clock cycles (`10–20 ns` @ `100 MHz`)** directly in hardware registers.

4. **Module 4 — Non-Bypassable Hardware Witness Gate & `SHA-256` Core (`hw_witness_gate.v` + `sha256_rtl_core.v`)**
   - **`hw_witness_gate.v`:** Holds `hw_last_seq` and `hw_pack_id` in write-protected flip-flops (reset only by `ck_rst`), performs `|claim_soh - ml_soh| <= SOH_TOLERANCE` in RTL, reads physical `SW0` (`A8`), and generates the single-wire `hw_allow` signal and `RGB LED0` status.
   - **`sha256_rtl_core.v`:** Hardware 64-round `SHA-256` compression engine computing the digest of `<seq, claim_soh, ml_soh, anomaly, pack_id>`. **If `hw_allow == 0`, the SHA-256 output is forced to zero in hardware.**

5. **Module 5 — AXI4-Lite Wrapper, Thin MicroBlaze Bridge & Live Dashboard**
   - **`axi_bms_witness_ip.v`:** Exposes memory-mapped registers to `microblaze_0` (write telemetry, trigger RTL start, read `ML_SoH`, `Anomaly_Score`, `hw_allow`, `SHA-256` digest, and **`hw_cycles`**).
   - **Benchmark Hook in `main.c`:** Runs the **identical Int8 MLP + SHA-256** once in C on MicroBlaze (measuring `sw_cycles`) and once in FPGA RTL (reading `hw_cycles`), reporting the **exact measured hardware speedup** alongside ECDSA P-256 attestation over `COM4`.

---

## 4. FPGA Resource & Efficiency Plan (`xc7a35ticsg324-1L`)

In FPGA design, peak efficiency means maximizing **parallel operations per clock cycle and per Watt** across dedicated silicon blocks (`DSP48E1`, `XADC`, `BRAM`, LUTs) while keeping utilization below routing-congestion thresholds (`< 60%` LUTs) so `100 MHz` timing closure stays clean.

| Resource / Metric | Available (`xc7a35t`) | v1.0 Measured Baseline *(from Vivado `.rpt`)* | v2.0 Target Allocation *(To Be Verified Post-Route)* | Architectural Change |
| :--- | :---: | :---: | :---: | :--- |
| **Slice LUTs** | `20,800` | `1,461` (`7.02%`) | ~`4,500 – 7,500` (`22% – 36%`) | Adds RTL `SHA-256`, `Witness Gate`, `XADC`, & AXI IP |
| **Slice Registers (FFs)** | `41,600` | `1,224` (`2.94%`) | ~`3,000 – 5,500` (`7% – 13%`) | Pipelined `SHA-256` + flip-flop `seq`/`pack_id` locks |
| **DSP48E1 Slices** | `90` | **`3` (`3.33%`)** | **~`16 – 32` (`18% – 36%`)** | **Parallel TinyML MAC array** (`0` -> active AI engine) |
| **Block RAM (`RAMB36`)** | `50` | `32` (`64.00%`) | `33 – 36` (`66% – 72%`) | `128 KB` MicroBlaze + Int8 TinyML weight/bias ROM |
| **XADC Analog Block** | `1` | **`0` (`0%`)** | **`1` (`100%`)** | Live `1 MSPS` analog voltage & die-temperature input |
| **Clock Timing (`100 MHz`)** | `10.000 ns` | `WNS = +1.694 ns`, `WHS = +0.032 ns` | Target `WNS > 0 ns` | Zero timing violations |
| **Total On-Chip Power** | — | `0.190 W` (`25.9 °C`) | Measured post-route in Vivado | Reported in `power_routed.rpt` |

---

## 5. Verification Plan & Acceptance Criteria (Falsifiable Deliverables)

Once approved, v2.0 will only be considered complete when all four independent verification stages pass:

1. **ML Verification (Python):** Int8 quantized `6 → 16 → 8 → 2` MLP matches floating-point SoH accuracy within `< 1.0%` RMSE on held-out NASA PCoE cycles and detects injected ISC/thermal/spoofing faults.
2. **RTL Behavioral Verification (Simulation):** Self-checking Verilog testbenches verify:
   - `sha256_rtl_core.v` against official NIST `SHA-256` test vectors.
   - `tinyml_dsp_accel.v` matches Python Int8 outputs bit-for-bit.
   - `hw_witness_gate.v` & `hw_safety_trip.v` assert fault trip within `≤ 2` clock cycles and block Rollback, Replay, Pack Swap, SoH Lie, and Anomaly faults even if dummy software tries to force an approval.
3. **Synthesis & Implementation Proof (Vivado 2026.2):** Full bitstream generation on `xc7a35ticsg324-1L` with `WNS > 0 ns`, active `DSP48E1` and `XADC` utilization, and routed power report.
4. **Live Silicon Benchmark (`COM4` + Hardware):** Side-by-side measurement on the Arty A7-35T comparing **MicroBlaze C cycles vs. FPGA RTL cycles** for TinyML + SHA-256, plus live blocking of all attack & thermal-fault scenarios in the web dashboard.

---

## 6. Mentor Verification & Sign-Off Checklist

Please confirm the following design decisions before implementation begins:
- [ ] **Architecture Approval:** Shifting physics diagnostics (`TinyML`), fault trip, monotonic security gate, and `SHA-256` into custom Verilog RTL (`v2.0`) while keeping MicroBlaze solely as the UART + ECDSA P-256 bridge.
- [ ] **ML Scope Approval:** Quantized Int8 MLP (`6 → 16 → 8 → 2`) in `DSP48E1` slices for simultaneous **Nonlinear SoH + Early Fault/Anomaly Detection**.
- [ ] **Sensor Scope Approval:** Dual input—live on-chip **Arty A7 XADC** (`1 MSPS` analog/temperature) + repeatable **NASA PCoE** fault-injection telemetry stream over `COM4`.
- [ ] **Benchmark Target Approval:** Quantify FPGA efficiency using **Vivado RTL utilization (`DSP48E1`/LUT/BRAM/XADC)**, **deterministic fault-trip latency (ns)**, and **measured RTL-vs-MicroBlaze C cycle speedup**.
