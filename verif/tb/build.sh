#!/usr/bin/env bash
# build.sh <repo root> <out dir on an executable file system> [extra verilator args, e.g. -GIRQ_EN=0]
set -euo pipefail
R=$(realpath "$1"); O=$2; shift 2; H=$(cd "$(dirname "$0")" && pwd); . "$R/rtl/files.sh"; mkdir -p "$O"
verilator --cc --exe --build -j "${J:-1}" -O3 --assert -DRISCV_FORMAL -CFLAGS -O2 --top vtop -Wno-fatal -Wno-lint "$@" \
  -I$G -I$R/rtl --Mdir "$O/obj" -o vtop $QDSP_RTL $H/vtop.sv $H/vtop.cpp > "$O/build.log" 2>&1 || { grep -m12 rror "$O/build.log"; exit 1; }
