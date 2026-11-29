#!/usr/bin/env python3
"""
deconda_patch.py - make the public LightningSim backend resolve its native
artifacts relative to the installed package instead of the hardcoded conda
build-time prefix (/opt/anaconda1anaconda2anaconda3). Idempotent: safe to run
more than once.

Run from the repo root of a LightningSim checkout:
    python3 deconda_patch.py
"""
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent
PKG = REPO / "backend" / "lightningsim"
runner = PKG / "runner.py"
main = PKG / "main.py"

for f in (runner, main):
    if not f.is_file():
        sys.exit(f"ERROR: {f} not found. Run this from the repo root of a "
                 f"LightningSim checkout (expects backend/lightningsim/).")

# ---- runner.py: replace the hardcoded CONDA_PREFIX block with _data_root() ----
r = runner.read_text()

OLD_RUNNER = '''CONDA_PREFIX = Path(r"""/opt/anaconda1anaconda2anaconda3""")
LLVM_ROOT = CONDA_PREFIX / "share/lightningsim/llvm"
SYSTEMC_ROOT = CONDA_PREFIX / "share/lightningsim/systemc"
TEMPLATE_DIR = CONDA_PREFIX / "share/lightningsim/templates"
CONDA_LD_LIBRARY_PATH = CONDA_PREFIX / "lib"'''

NEW_RUNNER = '''def _data_root() -> Path:
    """Locate the bundled native artifacts (LLVM fork, SystemC, templates, web UI).

    Resolution order:
      1. ``$LIGHTNINGSIM_DATA_ROOT`` if set (explicit override).
      2. ``<package>/share/lightningsim`` -- where the pip wheel bundles them,
         alongside the installed ``lightningsim`` package.
      3. ``$CONDA_PREFIX/share/lightningsim`` -- backwards compatibility with
         the legacy conda layout.

    This replaces the old hardcoded ``/opt/anaconda1anaconda2anaconda3`` prefix,
    which was a conda-build placeholder and is meaningless for a pip install.
    """
    override = environ.get("LIGHTNINGSIM_DATA_ROOT")
    if override:
        return Path(override)
    packaged = Path(__file__).resolve().parent / "share" / "lightningsim"
    if packaged.is_dir():
        return packaged
    conda_prefix = environ.get("CONDA_PREFIX")
    if conda_prefix:
        legacy = Path(conda_prefix) / "share" / "lightningsim"
        if legacy.is_dir():
            return legacy
    # Fall back to the packaged location even if it doesn't exist yet, so error
    # messages point at the sensible place rather than a conda placeholder.
    return packaged


DATA_ROOT = _data_root()
LLVM_ROOT = DATA_ROOT / "llvm"
SYSTEMC_ROOT = DATA_ROOT / "systemc"
TEMPLATE_DIR = DATA_ROOT / "templates"'''

if OLD_RUNNER in r:
    r = r.replace(OLD_RUNNER, NEW_RUNNER)
    runner.write_text(r)
    print("patched runner.py: CONDA_PREFIX -> _data_root()/DATA_ROOT")
elif "def _data_root()" in r:
    print("runner.py already patched, skipping")
else:
    sys.exit("ERROR: runner.py does not match expected content; not patching. "
             "The upstream file may have changed; patch manually.")

# ---- main.py: static web dir + shebang ----
m = main.read_text()
changed = False

# shebang
if m.startswith("#!/opt/anaconda1anaconda2anaconda3/bin/python3"):
    m = m.replace("#!/opt/anaconda1anaconda2anaconda3/bin/python3",
                  "#!/usr/bin/env python3", 1)
    changed = True

# import DATA_ROOT alongside the existing runner import
OLD_IMPORT = "from .runner import CompletedProcess, Runner, RunnerStep, Step"
NEW_IMPORT = "from .runner import DATA_ROOT, CompletedProcess, Runner, RunnerStep, Step"
if OLD_IMPORT in m:
    m = m.replace(OLD_IMPORT, NEW_IMPORT, 1)
    changed = True

# static files dir
OLD_STATIC = '"/": "/opt/anaconda1anaconda2anaconda3/share/lightningsim/public/",'
NEW_STATIC = '"/": f"{DATA_ROOT / \'public\'}/",'
if OLD_STATIC in m:
    m = m.replace(OLD_STATIC, NEW_STATIC, 1)
    changed = True

if changed:
    main.write_text(m)
    print("patched main.py: shebang + DATA_ROOT import + static web dir")
else:
    if "/opt/anaconda" not in m:
        print("main.py already patched, skipping")
    else:
        sys.exit("ERROR: main.py did not match expected content; patch manually.")

print("OK: de-conda patch complete.")
