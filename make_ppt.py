"""
Generates BMS_Witness_Presentation.pptx matching the exact 11-slide visual design
of Dynamic_Scheduler_Canva_v2.pptx, populated with verified BMS Witness hardware,
firmware, dataset, and EU Regulation 2023/1542 / Battery Pass v1.1 content.
"""

import os
from PIL import Image, ImageDraw, ImageFont
from pptx import Presentation
from pptx.util import Inches

WORKSPACE = r"c:\Users\Muthu\OneDrive\Desktop\My Projects\bms witness\AG"
TEMPLATE_PPTX = (
    r"C:\Users\Muthu\.gemini\antigravity\brain\6cc3ffd5-f282-490f-95b1-76a612e414e4"
    r"\.user_uploaded\media_1797577996072_da73ce15.pptx"
)
ARCH_IMG = os.path.join(WORKSPACE, "arch_5layer.png")
OUT_PPTX = os.path.join(WORKSPACE, "BMS_Witness_Presentation.pptx")

FOOTER_TEXT = "BMS Witness · Hardware-Gated Battery Passport Integrity · v1.0"


def load_font(size: int, bold: bool = False, mono: bool = False):
    if mono:
        candidates = [r"C:\Windows\Fonts\consolab.ttf" if bold else r"C:\Windows\Fonts\consola.ttf"]
    elif bold:
        candidates = [r"C:\Windows\Fonts\segoeuib.ttf", r"C:\Windows\Fonts\arialbd.ttf"]
    else:
        candidates = [r"C:\Windows\Fonts\segoeui.ttf", r"C:\Windows\Fonts\arial.ttf"]
    for path in candidates:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def draw_5layer_diagram(out_path: str):
    """Render crisp 2862x1610 (14.31" x 8.05" @ 200 DPI) 5-layer diagram for Slide 4."""
    W, H = 2862, 1610
    BG = (242, 242, 242)
    NAVY = (7, 0, 36)
    BLUE = (21, 94, 239)
    WHITE = (255, 255, 255)
    BORDER = (208, 213, 221)
    MUTED = (71, 84, 103)
    SOFT_BLUE = (239, 244, 255)
    GREEN = (6, 118, 71)
    RED = (180, 35, 24)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_badge = load_font(26, bold=True)
    f_title = load_font(34, bold=True)
    f_box_t = load_font(28, bold=True)
    f_box_b = load_font(24, bold=False)
    f_mono = load_font(22, bold=True, mono=True)
    f_arrow = load_font(22, bold=True)

    layers = [
        {
            "num": "L1",
            "name": "PHYSICAL & SENSOR INPUT",
            "sub": "NASA B0005 Telemetry + Board I/O",
            "boxes": [
                ("Battery Pack Stream", "V (mV), I (mA), T (°C), seq, pack_id\nnasa_b0005.csv · 200 samples", False),
                ("Untrusted BMS Claim", "Claimed SoH (0.1% units)\nSubject to Firmware Lie / Replay", False),
                ("Hardware Tamper I/O", "SW0 (A8): Force Lie · BTN0 (D9): Swap\nCLK100MHZ (E3) · ck_rst (C2)", False),
            ],
        },
        {
            "num": "L2",
            "name": "ARTY A7-35T FPGA SOC",
            "sub": "xc7a35ticsg324-1L · Vivado 2026.2",
            "boxes": [
                ("MicroBlaze Soft CPU", "100 MHz via clk_wiz_1 MMCM\n1,461 LUTs (7.02%) · 1,224 FFs (2.94%)", False),
                ("128 KB Local BRAM", "32 / 50 RAMB36E1 (64.00%)\nZero malloc · Isolated Witness Memory", False),
                ("AXI4-Lite Peripherals", "UARTLite 0x4060_0000 (115200 8N1)\nGPIO_IN 0x4000_0000 · LED 0x4001_0000", False),
            ],
        },
        {
            "num": "L3",
            "name": "PHYSICS WITNESS GATE",
            "sub": "witness.c · Fixed-Point C99",
            "boxes": [
                ("Dual-Physics Estimator", "70% Ohmic R_int = |dV / dI| (48->96 mOhm)\n+ 30% Coulomb Counting (int32_t)", False),
                ("Anti-Tamper State Lock", "Monotonic seq > last_seq (blocks Replay)\nImmutable pack_id (blocks Pack Swap)", False),
                ("Plausibility Verdict", "|claim - physics| <= 30 (+/-3.0%)\nApprove = 1 (OK) or 0 (REJECT)", True),
            ],
        },
        {
            "num": "L4",
            "name": "CRYPTOGRAPHIC SIGNER",
            "sub": "signer.c · micro-ecc + SHA-256",
            "boxes": [
                ("Canonical Digest", "SHA-256 over '<seq>,<claim>,<wit>,<pack>'\nStandalone C99 · 32-byte digest", False),
                ("Non-Bypassable Gate", "approve == 1 -> Sign & Green LED0\napprove == 0 -> Zero 64B sig & Red LED0", True),
                ("RFC 6979 ECDSA P-256", "uECC_secp256r1() deterministic sign\nNo TRNG needed · 64-byte (r||s) output", False),
            ],
        },
        {
            "num": "L5",
            "name": "VERIFIER & PASSPORT UI",
            "sub": "dashboard.py + index.html · COM4",
            "boxes": [
                ("Host Serial Bridge", "Streams CSV & receives signed frames\nCOM4 @ 115200 baud in real time", False),
                ("Python Cryptography", "ECDSA P-256 pubkey verification\nencode_dss_signature() check", False),
                ("EU Battery Passport", "Art. 14, 77 & 78(g) compliance view\nLive chart + audit log @ localhost:8000", False),
            ],
        },
    ]

    margin_x = 40
    top_y = 20
    row_h = 258
    gap_y = 64

    for i, layer in enumerate(layers):
        y = top_y + i * (row_h + gap_y)

        # Outer layer container
        draw.rounded_rectangle(
            [margin_x, y, W - margin_x, y + row_h],
            radius=22,
            fill=WHITE,
            outline=BORDER,
            width=3,
        )

        # Left dark navy badge column
        badge_w = 510
        draw.rounded_rectangle(
            [margin_x + 14, y + 14, margin_x + badge_w, y + row_h - 14],
            radius=16,
            fill=NAVY,
        )
        # Layer pill
        draw.rounded_rectangle(
            [margin_x + 34, y + 32, margin_x + 108, y + 76],
            radius=10,
            fill=BLUE,
        )
        draw.text((margin_x + 53, y + 38), layer["num"], font=f_badge, fill=WHITE)
        draw.text((margin_x + 34, y + 96), layer["name"], font=f_title, fill=WHITE)
        draw.text((margin_x + 34, y + 150), layer["sub"], font=f_box_b, fill=(190, 200, 225))

        # Three inner sub-cards
        cards_x0 = margin_x + badge_w + 22
        avail_w = (W - margin_x - 18) - cards_x0
        card_gap = 20
        card_w = (avail_w - 2 * card_gap) // 3

        for j, (bt, bb, highlight) in enumerate(layer["boxes"]):
            cx0 = cards_x0 + j * (card_w + card_gap)
            cy0 = y + 20
            cx1 = cx0 + card_w
            cy1 = y + row_h - 20
            fill_c = SOFT_BLUE if highlight else (249, 250, 251)
            outline_c = BLUE if highlight else BORDER
            draw.rounded_rectangle(
                [cx0, cy0, cx1, cy1],
                radius=14,
                fill=fill_c,
                outline=outline_c,
                width=3 if highlight else 2,
            )
            draw.text((cx0 + 22, cy0 + 20), bt, font=f_box_t, fill=NAVY)
            lines = bb.split("\n")
            for li, line in enumerate(lines):
                color = GREEN if "Approve = 1" in line else (RED if "Zero 64B" in line else MUTED)
                draw.text((cx0 + 22, cy0 + 70 + li * 38), line, font=f_box_b, fill=color)

        # Downward connector arrow to next layer
        if i < len(layers) - 1:
            ay0 = y + row_h + 4
            ay1 = y + row_h + gap_y - 6
            mid_x = W // 2
            draw.line([(mid_x, ay0), (mid_x, ay1 - 12)], fill=BLUE, width=5)
            draw.polygon(
                [(mid_x - 14, ay1 - 16), (mid_x + 14, ay1 - 16), (mid_x, ay1)],
                fill=BLUE,
            )
            arrow_labels = [
                "UART Telemetry & GPIO Hardware Inputs",
                "AXI4-Lite MMIO -> Witness Physics Engine",
                "Gated Decision (approve == 1 / 0)",
                "Signed 64B ECDSA P-256 Frame over UART",
            ]
            draw.text((mid_x + 24, ay0 + 12), arrow_labels[i], font=f_arrow, fill=BLUE)

    img.save(out_path, "PNG")


def set_shape_text(shape, text: str):
    """Replace text of a shape while preserving the first run's font styling."""
    tf = shape.text_frame
    if not tf.paragraphs:
        return
    p0 = tf.paragraphs[0]
    r0 = p0.runs[0] if p0.runs else None
    font_props = {}
    if r0 is not None:
        f = r0.font
        font_props = {
            "name": f.name,
            "size": f.size,
            "bold": f.bold,
            "italic": f.italic,
            "color_rgb": f.color.rgb if f.color and f.color.type == 1 else None,
        }
    align = p0.alignment

    # Clear extra paragraphs
    for p in list(tf.paragraphs)[1:]:
        p._p.getparent().remove(p._p)

    lines = text.split("\n")
    for idx, line in enumerate(lines):
        p = tf.paragraphs[0] if idx == 0 else tf.add_paragraph()
        p.alignment = align
        p.text = ""
        run = p.add_run()
        run.text = line
        if font_props.get("name"):
            run.font.name = font_props["name"]
        if font_props.get("size"):
            run.font.size = font_props["size"]
        if font_props.get("bold") is not None:
            run.font.bold = font_props["bold"]
        if font_props.get("italic") is not None:
            run.font.italic = font_props["italic"]
        if font_props.get("color_rgb") is not None:
            run.font.color.rgb = font_props["color_rgb"]


def set_cell_text(cell, text: str):
    """Replace text of a table cell while preserving its first run styling."""
    tf = cell.text_frame
    if not tf.paragraphs:
        return
    p0 = tf.paragraphs[0]
    r0 = p0.runs[0] if p0.runs else None
    font_props = {}
    if r0 is not None:
        f = r0.font
        font_props = {
            "name": f.name,
            "size": f.size,
            "bold": f.bold,
            "color_rgb": f.color.rgb if f.color and f.color.type == 1 else None,
        }
    align = p0.alignment
    for p in list(tf.paragraphs)[1:]:
        p._p.getparent().remove(p._p)
    p0.text = ""
    p0.alignment = align
    run = p0.add_run()
    run.text = text
    if font_props.get("name"):
        run.font.name = font_props["name"]
    if font_props.get("size"):
        run.font.size = font_props["size"]
    if font_props.get("bold") is not None:
        run.font.bold = font_props["bold"]
    if font_props.get("color_rgb") is not None:
        run.font.color.rgb = font_props["color_rgb"]


def main():
    draw_5layer_diagram(ARCH_IMG)
    prs = Presentation(TEMPLATE_PPTX)

    # ---------------- SLIDE 1: COVER ----------------
    s1 = prs.slides[0].shapes
    set_shape_text(s1[6], "DIGILENT ARTY A7-35T · XC7A35TICSG324-1L")
    set_shape_text(s1[7], "BMS WITNESS: HARDWARE-GATED BATTERY PASSPORT INTEGRITY")
    set_shape_text(s1[8], "Version 1.0")
    set_shape_text(
        s1[9],
        "Physics-checked ECDSA P-256 attestation for EU Regulation 2023/1542 Battery Passports, "
        "enforced by a 100 MHz MicroBlaze witness on Artix-7 FPGA silicon.",
    )
    set_shape_text(s1[10], "7.02%")
    set_shape_text(s1[11], "1,461 LUTs · 92.98% fabric free")
    set_shape_text(s1[12], "6 / 6")
    set_shape_text(s1[13], "SIL & live attack tests passed")
    set_shape_text(s1[14], "0.190 W")
    set_shape_text(s1[15], "total on-chip power @ 100 MHz")
    set_shape_text(s1[16], "100%")
    set_shape_text(s1[17], "timing met · WNS +1.694 ns")

    # ---------------- SLIDE 2: PROBLEM STATEMENT ----------------
    s2 = prs.slides[1].shapes
    set_shape_text(s2[0], "Battery Passports fail if compromised BMS firmware can sign lies")
    set_shape_text(
        s2[1],
        "EU Regulation 2023/1542 mandates authenticated State of Health (SoH) data—but a crypto chip alone signs whatever firmware feeds it.",
    )
    set_shape_text(s2[3], "2027")
    set_shape_text(s2[4], "EU Battery Passport deadline")
    set_shape_text(s2[5], "Art. 14 & 78(g) require integrity")
    set_shape_text(
        s2[6],
        "From 18 Feb 2027, EV, LMT & >2 kWh industrial packs need authenticated SoH.",
    )
    set_shape_text(s2[8], "BLIND")
    set_shape_text(s2[9], "signing in standard Secure Elements")
    set_shape_text(s2[10], "SEs cannot verify battery physics")
    set_shape_text(
        s2[11],
        "A standalone crypto IC signs a forged 95% SoH claim just as validly as 72%.",
    )
    set_shape_text(s2[13], "4 TYPES")
    set_shape_text(s2[14], "of runtime passport spoofing")
    set_shape_text(s2[15], "Lies, replays, rollbacks & swaps")
    set_shape_text(
        s2[16],
        "Malicious updates inflate SoH, replay old frames, roll back seq, or swap packs.",
    )
    set_shape_text(s2[17], FOOTER_TEXT)

    # ---------------- SLIDE 3: SOLUTION OVERVIEW ----------------
    s3 = prs.slides[2].shapes
    set_shape_text(s3[0], "BMS Witness gates every signature behind independent physics")
    set_shape_text(s3[2], "4 / 4")
    set_shape_text(
        s3[3],
        "tamper vectors blocked before ECDSA P-256 signing: Firmware Lie, Replay, Rollback & Pack Swap",
    )
    set_shape_text(s3[5], "Dual-physics SoH estimator (witness.c)")
    set_shape_text(
        s3[6],
        "70% Ohmic R_int = |dV/dI| + 30% Coulomb counting in deterministic fixed-point C99.",
    )
    set_shape_text(s3[8], "Non-bypassable +/-3.0% signing gate")
    set_shape_text(
        s3[9],
        "Enforces SOH_TOLERANCE_10 = 30, monotonic seq, and pack_id lock inside 128 KB BRAM.",
    )
    set_shape_text(s3[11], "RFC 6979 ECDSA P-256 attestation (signer.c)")
    set_shape_text(
        s3[12],
        "Only approved frames get a 64-byte P-256 signature; rejected frames zero sig & flash Red LED0.",
    )
    set_shape_text(s3[13], FOOTER_TEXT)

    # ---------------- SLIDE 4: 5-LAYER ARCHITECTURE ----------------
    s4 = prs.slides[3].shapes
    set_shape_text(s4[4], "5-Layer System Architecture & Data Flow")
    set_shape_text(s4[5], "MicroBlaze · 100 MHz")
    set_shape_text(
        s4[6],
        "32-bit soft CPU in 128 KB LMB BRAM with clk_wiz_1 MMCM and MDM debug.",
    )
    set_shape_text(s4[7], "AXI4-Lite · MMIO")
    set_shape_text(
        s4[8],
        "UARTLite at 0x4060_0000 (115200), GPIO_IN at 0x4000_0000, LED at 0x4001_0000.",
    )
    set_shape_text(s4[9], "Witness + ECDSA P-256")
    set_shape_text(
        s4[10],
        "witness.c gates signer.c (SHA-256 + uECC_sign_deterministic) with zero malloc.",
    )
    set_shape_text(s4[11], FOOTER_TEXT)

    # Replace Slide 4 middle FREEFORM (index 3) with arch_5layer.png
    old_diag = s4[3]
    left, top, width, height = old_diag.left, old_diag.top, old_diag.width, old_diag.height
    old_diag._element.getparent().remove(old_diag._element)
    prs.slides[3].shapes.add_picture(ARCH_IMG, left, top, width, height)

    # ---------------- SLIDE 5: 4 DETERMINISTIC STEPS ----------------
    s5 = prs.slides[4].shapes
    set_shape_text(s5[0], "FOUR DETERMINISTIC STEPS FROM TELEMETRY TO PASSPORT")
    set_shape_text(s5[2], "Step 1")
    set_shape_text(s5[3], "Stream & claim")
    set_shape_text(
        s5[4],
        "Host streams {seq, V, I, T, claim_soh, pack_id} over COM4 (115200 baud) to MicroBlaze.",
    )
    set_shape_text(s5[7], "Step 2")
    set_shape_text(s5[8], "Physics & history")
    set_shape_text(
        s5[9],
        "witness.c computes R_int + Coulomb SoH and checks monotonic seq & pack_id lock.",
    )
    set_shape_text(s5[12], "Step 3")
    set_shape_text(s5[13], "Gate & LED status")
    set_shape_text(
        s5[14],
        "If |claim - physics| <= 3.0% and SW0=0, approve=1 (Green LED0); else block (Red LED0).",
    )
    set_shape_text(s5[17], "Step 4")
    set_shape_text(s5[18], "Sign & verify")
    set_shape_text(
        s5[19],
        "signer.c computes SHA-256 + RFC 6979 ECDSA P-256; Python dashboard verifies & logs.",
    )
    set_shape_text(
        s5[20],
        "Zero-trust boundary: no physical plausibility, no valid cryptographic signature.",
    )
    set_shape_text(s5[21], FOOTER_TEXT)

    # ---------------- SLIDE 6: NOVELTY TABLE ----------------
    s6 = prs.slides[5].shapes
    set_shape_text(s6[0], "NOVELTY AGAINST EXISTING INDUSTRY APPROACHES")
    set_shape_text(s6[2], FOOTER_TEXT)
    tbl6 = s6[1].table
    rows6 = [
        ["Approach", "Limitation in Industry", "BMS Witness Solution"],
        [
            "Plain Secure Elements (e.g., ATECC608B)",
            "Blindly signs any digest sent by MCU; fooled by hacked BMS firmware.",
            "Couples physics plausibility check inside the same hardware trust boundary.",
        ],
        [
            "Software-Only BMS Plausibility",
            "Runs on the same untrusted OS/flash; attackers patch checks alongside SoH.",
            "Runs isolated in FPGA BRAM with physical SW0/BTN0 & RGB LED0 status.",
        ],
        [
            "Cloud-Only Post-Hoc Audits",
            "Detects fraud only after resale or warranty claim; no edge signing gate.",
            "Blocks forged records in real time at the pack edge before signing.",
        ],
        [
            "Static Coulomb Counting Alone",
            "Drifts over cycles and misses sudden internal-resistance (R_int) aging.",
            "Fuses 70% ohmic dV/dI (48->96 mOhm) + 30% Coulomb counting.",
        ],
    ]
    for r_idx, row_vals in enumerate(rows6):
        for c_idx, val in enumerate(row_vals):
            set_cell_text(tbl6.cell(r_idx, c_idx), val)

    # ---------------- SLIDE 7: 4 INDUSTRIAL ENVIRONMENTS ----------------
    s7 = prs.slides[6].shapes
    set_shape_text(s7[0], "Built for four regulated battery environments")
    set_shape_text(s7[2], "EV PASSENGER PACKS")
    set_shape_text(s7[3], "OEMs & Tier-1 BMS")
    set_shape_text(s7[4], "ART. 77")
    set_shape_text(s7[5], "EU 2023/1542")
    set_shape_text(s7[6], "Authenticated SoH & SOCE for residual-value resale.")

    set_shape_text(s7[8], "LMT & 2-WHEELERS")
    set_shape_text(s7[9], "E-Bikes & Scooters")
    set_shape_text(s7[10], "+/-3.0%")
    set_shape_text(s7[11], "witness gate")
    set_shape_text(s7[12], "Stops odometer-style SoH rollback & pack-swap fraud.")

    set_shape_text(s7[14], "STATIONARY BESS")
    set_shape_text(s7[15], "Industrial > 2 kWh")
    set_shape_text(s7[16], "0.190 W")
    set_shape_text(s7[17], "on-chip power")
    set_shape_text(s7[18], "Ultra-low-power witness for grid & telecom storage.")

    set_shape_text(s7[20], "SECOND-LIFE & AUDIT")
    set_shape_text(s7[21], "Recyclers & Insurers")
    set_shape_text(s7[22], "P-256")
    set_shape_text(s7[23], "ECDSA proof")
    set_shape_text(s7[24], "Verifiable Annex VII & XIII metrics for repurposing.")
    set_shape_text(s7[25], FOOTER_TEXT)

    # ---------------- SLIDE 8: TARGET INDUSTRIES & PITCH USE CASES ----------------
    s8 = prs.slides[7].shapes
    set_shape_text(s8[0], "TARGET INDUSTRIES & PITCH USE CASES")
    set_shape_text(
        s8[1],
        "Where hardware-gated SoH attestation solves EU Battery Passport compliance and warranty fraud",
    )
    set_shape_text(s8[3], "01 · AUTOMOTIVE & TIER-1 BMS")
    set_shape_text(s8[4], "Pitch: EV OEMs · TI · Motherson")
    set_shape_text(
        s8[5],
        "Adds a 7.02% LUT independent witness alongside the main BMS MCU—preventing inflated SoH claims during used-EV valuation and warranty audits.",
    )
    set_shape_text(s8[7], "02 · SILICON & ROOT OF TRUST")
    set_shape_text(s8[8], "Pitch: AMD · Microchip · Silicon Labs")
    set_shape_text(
        s8[9],
        "Turns a standard 128 KB BRAM soft-core or secure MCU into a physics-aware Battery Passport co-processor using zero dynamic memory.",
    )
    set_shape_text(s8[11], "03 · FLEET, LMT & SWAPPABLE PACKS")
    set_shape_text(s8[12], "Pitch: E-Mobility & Swapping Operators")
    set_shape_text(
        s8[13],
        "Monotonic sequence counters and immutable pack_id binding immediately flag swapped cells, replayed logs, and cloned passport telemetry.",
    )
    set_shape_text(s8[15], "04 · SECOND-LIFE & COMPLIANCE PLATFORMS")
    set_shape_text(s8[16], "Pitch: Battery Pass Consortium · Recyclers")
    set_shape_text(
        s8[17],
        "Delivers RFC 6979 ECDSA P-256 signed records aligned with EU 2023/1542 Annex VII & DIN DKE Spec 99100 for trustworthy repurposing.",
    )
    set_shape_text(s8[18], FOOTER_TEXT)

    # ---------------- SLIDE 9: RESEARCH LITERATURE & REGULATIONS ----------------
    s9 = prs.slides[8].shapes
    set_shape_text(s9[0], "RESEARCH LITERATURE, REGULATIONS & GAPS SOLVED")
    set_shape_text(
        s9[1],
        "Grounded in EU Battery Regulation 2023/1542, Battery Pass v1.1 & embedded cryptography — verified on Artix-7 silicon",
    )
    set_shape_text(s9[3], "01 · REGULATION (EU) 2023/1542 · ART. 14, 77 & 78(g)")
    set_shape_text(s9[4], "Legal Mandate for Authenticated SoH & Integrity")
    set_shape_text(
        s9[5],
        "Art. 78(g) mandates 'data authentication, reliability and integrity'. BMS Witness enforces physics + P-256 signing so integrity holds at the edge.",
    )
    set_shape_text(s9[7], "02 · BATTERY PASS CONTENT GUIDANCE v1.1 (DEC 2023)")
    set_shape_text(s9[8], "~80 Mandatory Attributes & DIN DKE Spec 99100")
    set_shape_text(
        s9[9],
        "Defines ~40 dynamic performance/durability attributes (SoH, R_int, cycles). Our witness tracks R_int + Coulomb SoH before passport signing.",
    )
    set_shape_text(s9[11], "03 · HARDWARE ROOT-OF-TRUST & SIGNED METERING")
    set_shape_text(s9[12], "Solving the 'Blind Signing' Oracle Vulnerability")
    set_shape_text(
        s9[13],
        "Standard secure elements sign arbitrary MCU inputs. Isolating witness.c + signer.c in MicroBlaze BRAM closes the firmware-lie gap.",
    )
    set_shape_text(s9[15], "04 · NASA PCoE B0005 & RFC 6979 DETERMINISTIC ECDSA")
    set_shape_text(s9[16], "TRNG-Free P-256 Signing on Constrained Soft Cores")
    set_shape_text(
        s9[17],
        "Validated on 200 pulsed Li-ion aging steps (100% -> 72% SoH) using uECC_sign_deterministic() + SHA-256 in bare-metal C99.",
    )
    set_shape_text(s9[18], FOOTER_TEXT)

    # ---------------- SLIDE 10: VERIFICATION & SILICON METRICS ----------------
    s10 = prs.slides[9].shapes
    set_shape_text(s10[0], "Verified in SIL, synthesis and on Artix-7 silicon")
    set_shape_text(s10[2], "6 / 6")
    set_shape_text(s10[3], "self-checking C99 witness unit tests passed (gcc -std=c99)")
    set_shape_text(s10[5], "100%")
    set_shape_text(s10[6], "timing met at 100 MHz in Vivado 2026.2 (WNS +1.694 ns)")
    set_shape_text(s10[8], "7.02%")
    set_shape_text(s10[9], "Slice LUTs used on xc7a35ticsg324-1L (0.190 W total power)")

    tbl10 = s10[10].table
    rows10 = [
        ["Verification Stage", "Tool / Environment", "Measured Result"],
        [
            "SIL Physics & Attack Suite",
            "test_witness.c · MinGW gcc -std=c99",
            "6/6 PASS (Honest, FW Lie, Replay, Rollback, Pack Swap, SW0)",
        ],
        [
            "FPGA Place, Route & Power",
            "Vivado 2026.2 · Arty A7-35T",
            "1,461 LUTs (7.02%), 1,224 FFs (2.94%), 32 BRAM (64%), 3 DSPs, 0.190 W",
        ],
        [
            "Bare-Metal Firmware & Live Demo",
            "Vitis 2026.2 + COM4 Dashboard",
            "RFC 6979 ECDSA P-256 verified live; 4 attacks blocked on silicon",
        ],
    ]
    for r_idx, row_vals in enumerate(rows10):
        for c_idx, val in enumerate(row_vals):
            set_cell_text(tbl10.cell(r_idx, c_idx), val)

    set_shape_text(
        s10[11],
        "Timing: WNS = +1.694 ns, WHS = +0.032 ns | Power: 0.128 W dynamic + 0.063 W static (25.9 °C junction).",
    )
    set_shape_text(s10[12], FOOTER_TEXT)

    # ---------------- SLIDE 11: LIVE ON SILICON ----------------
    s11 = prs.slides[10].shapes
    set_shape_text(s11[0], "LIVE ON ARTY A7-35T, READY TO RUN")
    set_shape_text(
        s11[2],
        "Live COM4 at 115200 baud in the Battery Passport Dashboard (localhost:8000), streaming NASA B0005 telemetry",
    )
    set_shape_text(
        s11[4],
        "Interactive attack demos: Honest BMS, Firmware Lie (95%), Replay, Rollback, Pack Swap + physical SW0/BTN0 & RGB LED0",
    )
    set_shape_text(s11[6], "Open hardware demo and engineering Q&A")
    set_shape_text(s11[7], FOOTER_TEXT)

    prs.save(OUT_PPTX)
    print("Saved:", OUT_PPTX)


if __name__ == "__main__":
    main()
