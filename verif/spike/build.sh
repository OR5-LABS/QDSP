#!/usr/bin/env bash
# build.sh <spike source> <spike build> <work dir> <repo root> "<verilator options, e.g. -GBTB_BITS=3>" ["<C++ defines>"]
set -euo pipefail
S=$1 B=$2 W=$3 R=$(realpath "$4") V=${5:-} D=${6:-}; H=$(cd "$(dirname "$0")" && pwd); . "$R/rtl/files.sh"; mkdir -p "$W"
INC="-iquote $H -iquote $B -iquote $S -iquote $S/riscv -iquote $S/softfloat -iquote $S/fesvr -iquote $S/disasm"
verilator --cc --exe --build -j "${J:-1}" -O3 --noassert -DRISCV_FORMAL --top dut -Wno-fatal -Wno-lint -CFLAGS "-std=c++20 -O2 -w -fno-access-control $INC $D" \
  -LDFLAGS "$B/libriscv.a $B/libdisasm.a $B/libsoftfloat.a $B/libfesvr.a -ldl -lpthread" --Mdir "$W" -o sim $V -I$G -I$R/rtl \
  $QDSP_RTL "$H/dut.sv" "$H/cosim.cpp" > "$W.log" 2>&1 || { grep -m12 -E 'rror|undefined' "$W.log"; exit 1; }
