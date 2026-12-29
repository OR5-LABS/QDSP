#!/usr/bin/env bash
# run.sh <work dir> <first seed> <programs>: the old DSP instructions on the first QDSP (commit 1b519b0 of this repository) and on this one
set -euo pipefail
W=$(mkdir -p "$1" && realpath "$1"); H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); O=$W/old; . "$R/rtl/files.sh"; mkdir -p "$O"
[ -f "$O/rtl/qdsp_core.sv" ] || git -C "$R" archive 1b519b0 rtl shared/three_sipp_esr | tar x -C "$O"
L=$O/shared/three_sipp_esr/rtl; F="-O3 --noassert -Wno-fatal -Wno-lint -CFLAGS -O2"
verilator --cc --build -j 1 $F --prefix Vold --top qdsp_core --Mdir "$W/vo" -I$L $L/three_sipp_esr_{pkg,alu,regfile,muldiv,immgen,rvc}.sv "$O/rtl/qdsp_core.sv" > "$W/vo.log" 2>&1 || { grep -m9 rror "$W/vo.log"; exit 1; }
verilator --cc --exe --build -j 1 $F --prefix Vnew --top new_top --Mdir "$W/vn" -o cmp -CFLAGS "-I$W/vo" -LDFLAGS "$W/vo/libVold.a" -I$G $QDSP_RTL "$H/new_top.sv" "$H/cmp.cpp" > "$W/vn.log" 2>&1 || { grep -m9 -E 'rror|undefined' "$W/vn.log"; exit 1; }
"$W/vn/cmp" "$2" "$3"
