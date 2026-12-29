#!/usr/bin/env bash
#
# build_native.sh - compile the native artifacts LightningSim needs at runtime
# and place them INSIDE the Python package so a pip install/wheel can bundle them.
#
# This is the pip-only replacement for the native portion of recipe/build.sh.
# Instead of installing into a conda $PREFIX, everything lands under
#   backend/lightningsim/share/lightningsim/{llvm,systemc,templates,public}
# which is exactly where runner.py:_data_root() looks (DATA_ROOT) when there is
# no conda prefix.
#
# Prerequisites on the BUILD machine:
#   cmake>=3, ninja, a C++ compiler, rust toolchain, nodejs>=18, make, curl.
#
# Usage:  (from backend/)   ./build_native.sh
# Override parallelism with: JOBS=8 ./build_native.sh

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"      # backend/
REPO_ROOT="$(cd "$HERE/.." && pwd)"                        # repo root
DATA_ROOT="$HERE/lightningsim/share/lightningsim"          # == runtime DATA_ROOT
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

echo ">>> Building native artifacts into: $DATA_ROOT"
mkdir -p "$DATA_ROOT"

# ---------------------------------------------------------------------------
# 1. LLVM fork (provides opt + custom LLVMHLSLiteSim.so, llvm-link, llvm-extract,
#    clang). This is the non-optional piece: --hlslitesim lives only in the fork.
# ---------------------------------------------------------------------------
LLVM_OUT="$DATA_ROOT/llvm"
if [ -x "$LLVM_OUT/bin/opt" ] && [ -f "$LLVM_OUT/lib/LLVMHLSLiteSim.so" ]; then
    echo ">>> [1/4] LLVM fork already built, skipping."
else
    echo ">>> [1/4] Building LLVM fork (this is the slow step)..."
    mkdir -p "$LLVM_OUT"
    cmake -S "$REPO_ROOT/llvm-project/llvm" -B "$REPO_ROOT/llvm-project/llvm/build" \
        -G Ninja \
        -DCMAKE_INSTALL_PREFIX="$LLVM_OUT" \
        -DLLVM_EXTERNAL_CLANG_SOURCE_DIR="$REPO_ROOT/llvm-project/clang" \
        -DLLVM_TARGETS_TO_BUILD=X86 \
        -DLLVM_ENABLE_PROJECTS=clang \
        -DLLVM_INSTALL_TOOLCHAIN_ONLY=ON \
        -DLLVM_TOOLCHAIN_TOOLS='llvm-link;llvm-extract;opt' \
        -DLLVM_BUILD_LLVM_DYLIB=ON \
        -DLLVM_LINK_LLVM_DYLIB=ON \
        -DLLVM_ENABLE_LIBXML2=OFF \
        -DCMAKE_BUILD_TYPE=Release
    cmake --build "$REPO_ROOT/llvm-project/llvm/build" -j "$JOBS"
    cmake --install "$REPO_ROOT/llvm-project/llvm/build" --strip
fi

# ---------------------------------------------------------------------------
# 2. SystemC 2.3.1a
# ---------------------------------------------------------------------------
SYSTEMC_OUT="$DATA_ROOT/systemc"
if [ -f "$SYSTEMC_OUT/lib-linux64/libsystemc.a" ]; then
    echo ">>> [2/4] SystemC already built, skipping."
else
    echo ">>> [2/4] Building SystemC 2.3.1a..."
    mkdir -p "$SYSTEMC_OUT"
    SYSTEMC_SRC="$(mktemp -d)"
    # Download to a file and verify it is really gzip before extracting. The old
    # Accellera URL began returning an HTML page instead of the tarball, which
    # made `tar -xzf -` fail with "not in gzip format". The GitHub release
    # mirror is reliable and extracts to the same systemc-2.3.1a/ directory.
    SYSTEMC_TGZ="$SYSTEMC_SRC/systemc.tar.gz"
    curl -fL --retry 3 -o "$SYSTEMC_TGZ" \
        'https://github.com/accellera-official/systemc/archive/refs/tags/2.3.1a.tar.gz'
    file "$SYSTEMC_TGZ" | grep -q gzip || {
        echo "ERROR: SystemC download is not gzip:"; head -c 300 "$SYSTEMC_TGZ"; exit 1; }
    tar -xzf "$SYSTEMC_TGZ" -C "$SYSTEMC_SRC"
    ( cd "$SYSTEMC_SRC/systemc-2.3.1a" \
        && ./configure --prefix="$SYSTEMC_OUT" \
        && make -j "$JOBS" \
        && make install )
    rm -rf "$SYSTEMC_SRC"
fi

# ---------------------------------------------------------------------------
# 3. Runtime bitcode + jinja templates (root Makefile -> liblightningsimrt.bc)
# ---------------------------------------------------------------------------
echo ">>> [3/4] Building runtime templates/bitcode..."
mkdir -p "$DATA_ROOT/templates"
# The root Makefile's `?=` defaults point at a bare `clang-15`/`llvm-link` which
# are not on PATH; point them at the LLVM fork built in step 1, and pass the full
# CXXFLAGS the Makefile expects (notably -std=c++17).
# The object targets (fifo.o, m_axi.o, trace.o) build via make's implicit
# %.o:%.cpp rule, which uses $(CXX). The CXXFLAGS include the clang-only flag
# -Xclang -no-opaque-pointers, so $(CXX) must be the LLVM fork's clang, not g++.
make -C "$REPO_ROOT" DESTDIR="$DATA_ROOT/templates" \
    CXX="$LLVM_OUT/bin/clang++" \
    CLANGXX="$LLVM_OUT/bin/clang" \
    LLVM_LINK="$LLVM_OUT/bin/llvm-link" \
    CXXFLAGS="-g -O3 -fPIE -Wall -Wextra -std=c++17 -Xclang -no-opaque-pointers -fno-exceptions -fno-rtti"

# ---------------------------------------------------------------------------
# 4. Frontend (web UI served by the backend)
# ---------------------------------------------------------------------------
# The public repo ships a real frontend/ (package.json + lockfile), so build it.
# If a fork lacks it, this is skipped and public/ is left empty (CLI still works).
if [ -d "$REPO_ROOT/frontend" ] && [ -f "$REPO_ROOT/frontend/package.json" ]; then
    echo ">>> [4/4] Building frontend..."
    mkdir -p "$DATA_ROOT/public"
    npm ci --prefix="$REPO_ROOT/frontend"
    npm run --prefix="$REPO_ROOT/frontend" build -- \
        --outDir="$DATA_ROOT/public" --emptyOutDir
else
    echo ">>> [4/4] No frontend/ source in this repo; skipping web UI build."
    mkdir -p "$DATA_ROOT/public"
fi

echo ">>> Done. Native artifacts are in $DATA_ROOT"
echo ">>> You can now run:  pip install ."
