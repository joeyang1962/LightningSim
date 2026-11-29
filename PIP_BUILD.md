# Building and installing LightningSim with pip

This document describes how to build LightningSim's native artifacts and install
it as a regular Python package with `pip`, without conda. It is the pip-based
alternative to the conda recipe in `recipe/`.

A `pip install` of this package bundles four native components, all produced by
`backend/build_native.sh`:

1. **LLVM fork** — `opt`, the custom `LLVMHLSLiteSim.so` pass, `clang`,
   `llvm-link`, `llvm-extract`. The `--hlslitesim` flow lives only in this fork.
2. **SystemC 2.3.1a** — `libsystemc.a`.
3. **Runtime library + Jinja templates** — `liblightningsimrt.a`,
   `fifo.ll.jinja`, `m_axi.ll.jinja`.
4. **Web frontend** — the Vite/Solid UI served by `lightningsim --gui`.

At runtime, `backend/lightningsim/runner.py` locates these under
`<package>/share/lightningsim/` (see `_data_root()`), so they must be built into
that directory before `pip install`.

## Prerequisites (build machine)

- **Linux x86-64** (tested under WSL Ubuntu 22.04).
- **CMake ≥ 3**, **Ninja**, a **C++ compiler** (for LLVM/SystemC).
- **Rust toolchain** (`setuptools-rust` builds the `lightningsim._core` extension).
- **Python ≥ 3.10** with `venv`.
- **Node.js ≥ 18** for the frontend. Vite 3 uses top-level `await` and the
  `node:` import prefix, so Node 16 or older fails with
  `SyntaxError: Unexpected reserved word` / `Cannot find module 'node:path'`.
- `curl`, `make`, `tar`.
- **To run** (not to build): AMD/Xilinx **Vitis HLS** with its environment set
  up (`XILINX_HLS` etc.). The build does not need Vitis; running a simulation does.

### Installing Node 18 without root

If the system Node is too old and you cannot use `sudo`, install Node 18 into
your home directory and put it first on `PATH` for the build only:

```bash
NODE_VER=v18.20.5
cd ~/.local
curl -fsSL "https://nodejs.org/dist/${NODE_VER}/node-${NODE_VER}-linux-x64.tar.xz" \
  | tar -xJf -
ln -sfn ~/.local/node-${NODE_VER}-linux-x64 ~/.local/node18
export PATH="$HOME/.local/node18/bin:$PATH"   # for this build session only
node --version   # v18.x
```

This leaves the system Node untouched.

## Build steps

```bash
# 1. Create and activate a virtualenv
python3 -m venv ~/ls-pip-venv
source ~/ls-pip-venv/bin/activate

# 2. Build the native artifacts into backend/lightningsim/share/lightningsim/
cd backend
export PATH="$HOME/.local/node18/bin:$PATH"   # if Node 18 is local (see above)
JOBS=4 ./build_native.sh

# 3. Install the package (builds the Rust extension, bundles the artifacts)
pip install .

# 4. Verify
lightningsim --help
```

`build_native.sh` is incremental and skips steps whose output already exists:
re-running after an interruption resumes rather than restarting. The LLVM step
(1/4) is by far the slowest.

### Choosing JOBS (avoid out-of-memory kills)

`build_native.sh` defaults `JOBS` to `nproc`. LLVM/clang compilation units can
each use up to ~2 GB of RAM. On a machine with limited memory (e.g. an 11 GiB
WSL VM), `nproc` parallelism will trigger the Linux OOM killer, which shows up
as `c++: fatal error: Killed signal terminated program cc1plus`. Cap it:

```bash
JOBS=4 ./build_native.sh     # ~2 GB/job; safe under ~11 GiB RAM
```

If an interrupted build left a **0-byte object file**, a later link fails with
`undefined reference` errors. Delete the empty object and re-run; Ninja will
recompile just that file:

```bash
find llvm-project/llvm/build -name '*.o' -size 0 -delete
```

## Proving the web UI works

- **Level 1 — assets built and bundled.** After the build, confirm:
  ```bash
  ls backend/lightningsim/share/lightningsim/public/   # index.html + assets/
  ```
  and that the installed package has them under
  `.../site-packages/lightningsim/share/lightningsim/public/`.

- **Level 2 — the package serves the UI over HTTP.** `--gui` needs a Vitis HLS
  solution directory as its argument, but the web server binds before it needs
  synthesis data:
  ```bash
  lightningsim --gui --skip-wait-for-synthesis /path/to/solution1 &
  sleep 3
  curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/   # 200
  curl -s http://127.0.0.1:8080/ | head                            # index.html
  ```
  HTTP 200 + the served `index.html` proves the pip-installed package serves the
  built UI.

- **Level 3 — a real simulation renders in the browser.** This requires a
  synthesized Vitis HLS project and a configured Vitis environment. It validates
  the simulator end to end, separate from packaging, and is not covered here.

## What is and isn't committed

The generated `backend/lightningsim/share/` tree (~186 MB) is **git-ignored**
and must not be committed. The repository ships source plus `build_native.sh`;
binaries belong in a wheel (CI artifact or GitHub Release), not in git.
