"""v2.0 Automated Vitis 2026.2 CLI build script.
Run via:
  cmd /c "call C:\AMDDesignTools\2026.2\Vitis\settings64.bat && C:\AMDDesignTools\2026.2\Vitis\bin\vitis.bat -s C:\dev\bms-witness-v2\build_sw_v2.py"
Or double-click / run build_sw_v2.bat.
"""

import os
import shutil
import stat
import urllib.request
import zipfile
import vitis

BUILD_DIR = "C:/bms_build_v2"
SRC_DIR   = f"{BUILD_DIR}/sw_src"
WS_DIR    = f"{BUILD_DIR}/vitis_ws"
XSA_PATH  = f"{BUILD_DIR}/arty_bms_v2.xsa"

UECC_ZIP_URL  = "https://github.com/kmackay/micro-ecc/archive/refs/heads/master.zip"
UECC_ZIP_PATH = "C:/bms_build/micro-ecc.zip"

os.makedirs(SRC_DIR, exist_ok=True)

if not os.path.exists(os.path.join(SRC_DIR, "verify_tables.inc")):
    # Reuse cached micro-ecc.zip from C:/bms_build if present
    if not os.path.exists(UECC_ZIP_PATH):
        UECC_ZIP_PATH = f"{BUILD_DIR}/micro-ecc.zip"
        urllib.request.urlretrieve(UECC_ZIP_URL, UECC_ZIP_PATH)
    with zipfile.ZipFile(UECC_ZIP_PATH, "r") as zf:
        for member in zf.namelist():
            fname = os.path.basename(member)
            if fname.endswith((".h", ".c", ".inc")) and member.count("/") == 1:
                with zf.open(member) as src_f, open(os.path.join(SRC_DIR, fname), "wb") as dst_f:
                    dst_f.write(src_f.read())

SKIP_UECC = {"main.c", "main_v2.c", "witness.h", "witness.c", "signer.h", "signer.c", "tinyml_sw.h", "tinyml_sw.c", "tinyml_weights.h"}
UECC_FILES = [f for f in os.listdir(SRC_DIR) if f.endswith((".h", ".c", ".inc")) and f not in SKIP_UECC]

def _force_remove_readonly(func, path, exc_info):
    os.chmod(path, stat.S_IWRITE)
    func(path)

if os.path.exists(WS_DIR):
    shutil.rmtree(WS_DIR, onexc=_force_remove_readonly)
os.makedirs(WS_DIR, exist_ok=True)

client = vitis.create_client()
client.set_workspace(path=WS_DIR)

print("Creating Vitis v2.0 platform component...")
plat = client.create_platform_component(name="arty_bms_v2_plat", hw_design=XSA_PATH)
plat.add_domain(name="standalone_microblaze_0", cpu="microblaze_0", os="standalone")
plat.build()

xpfm = os.path.join(WS_DIR, "arty_bms_v2_plat", "export", "arty_bms_v2_plat", "arty_bms_v2_plat.xpfm")

print("Creating Vitis v2.0 application component...")
app = client.create_app_component(
    name="bms_witness_v2_app",
    platform=xpfm,
    domain="standalone_microblaze_0",
    template="empty_application",
)

import_list = [
    "main_v2.c",
    "signer.h",
    "signer.c",
    "tinyml_sw.h",
    "tinyml_sw.c",
    "tinyml_weights.h",
] + UECC_FILES

app.import_files(from_loc=SRC_DIR, files=import_list, dest_dir_in_cmp="src")

print("Building MicroBlaze v2.0 ELF...")
app.build()
vitis.dispose()

elf_path = os.path.join(WS_DIR, "bms_witness_v2_app", "build", "bms_witness_v2_app.elf")
if os.path.exists(elf_path):
    print(f"SUCCESS: {elf_path} built!")
else:
    raise SystemExit("ERROR: bms_witness_v2_app.elf was not generated.")
