#!/usr/bin/env bash
# ==============================================================================
# tests/run_coverage.sh — Aggregated RTL Line Coverage for QDSP (Verilator)
# ==============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

COVDIR="sim/cov"
mkdir -p "$COVDIR/dats"
rm -f "$COVDIR"/dats/*.dat

G="shared/three_sipp_esr/rtl"
R="rtl"

CELLS=(
  "$G/three_sipp_esr_pkg.sv"
  "$G/three_sipp_esr_alu.sv"
  "$G/three_sipp_esr_regfile.sv"
  "$G/three_sipp_esr_muldiv.sv"
  "$G/three_sipp_esr_immgen.sv"
  "$G/three_sipp_esr_rvc.sv"
  "$R/qdsp_core.sv"
  "$R/qdsp_soc.sv"
)

VFLAGS="-Wno-fatal -Wno-lint -Wno-UNOPTFLAT -Wno-TIMESCALEMOD --binary --coverage-line -I$G -I$R -Iisa -j 0"

echo "[COV-BUILD] Compiling coverage simulators..."
verilator $VFLAGS "${CELLS[@]}" tb/tb_qdsp.sv \
  --top-module tb_qdsp -Mdir "$COVDIR/obj_soc" -o "../tb_soc" > /dev/null

verilator $VFLAGS "${CELLS[@]}" isa/qdsp_isa_soc.sv isa/tb_qdsp_isa.sv \
  --top-module tb_qdsp_isa -Mdir "$COVDIR/obj_isa" -o "../tb_isa" > /dev/null

verilator $VFLAGS -DRISCV_DEBUG "${CELLS[@]}" tb/tb_qdsp_debug.sv \
  --top-module tb_qdsp_debug -Mdir "$COVDIR/obj_debug" -o "../tb_debug" > /dev/null 2>&1 || true

verilator $VFLAGS "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" tb/tb_three_sipp_esr_alu.sv \
  --top-module tb_three_sipp_esr_alu -Mdir "$COVDIR/obj_alu" -o "../tb_alu" > /dev/null

verilator $VFLAGS "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_rvc.sv" tb/tb_three_sipp_esr_rvc.sv \
  --top-module tb_three_sipp_esr_rvc -Mdir "$COVDIR/obj_rvc" -o "../tb_rvc" > /dev/null

# Compile software
TCP=$(command -v riscv-none-elf-gcc || command -v riscv32-unknown-elf-gcc || command -v riscv64-unknown-elf-gcc)
TCP_DIR=$(dirname "$TCP")
PREFIX=$(basename "$TCP" | sed 's/-gcc$//')
GCC="$TCP_DIR/$PREFIX-gcc"
OBJCOPY="$TCP_DIR/$PREFIX-objcopy"
PYTHON="$(command -v python3 || command -v python)"

mkdir -p programs/build

compile_asm() {
  local src="$1"
  local name="$2"
  local march="${3:-rv32im_zicsr}"
  "$GCC" -march="$march" -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax -T shared/sw/link.ld "$src" -o "programs/build/${name}.elf"
  "$OBJCOPY" -O binary -j .text "programs/build/${name}.elf" "programs/build/${name}.bin"
  "$PYTHON" shared/sw/bin2hex.py "programs/build/${name}.bin" "programs/build/${name}.hex" > /dev/null
}

echo "[COV-BUILD] Compiling test software..."
compile_asm programs/qdsp_smoke.S qdsp_smoke
compile_asm programs/qdsp_acs.S   qdsp_acs
compile_asm programs/qdsp_cov.S   qdsp_cov rv32imac_zicsr

echo "[COV-RUN] Running unit testbenches..."
./"$COVDIR"/tb_alu +verilator+coverage+file+"$COVDIR"/dats/alu.dat > /dev/null
./"$COVDIR"/tb_rvc +verilator+coverage+file+"$COVDIR"/dats/rvc_unit.dat > /dev/null
if [ -x ./"$COVDIR"/tb_debug ]; then
  ./"$COVDIR"/tb_debug +verilator+coverage+file+"$COVDIR"/dats/debug.dat > /dev/null 2>&1 || true
fi

echo "[COV-RUN] Running SoC programs..."
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/qdsp_smoke.hex" +verilator+coverage+file+"$COVDIR"/dats/smoke.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/qdsp_acs.hex" +verilator+coverage+file+"$COVDIR"/dats/acs.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/qdsp_cov.hex" +verilator+coverage+file+"$COVDIR"/dats/cov.dat > /dev/null 2>&1 || true

echo "[COV-RUN] Running Berkeley ISA test suites..."
for hex in build/isa/*.hex; do
  [ -f "$hex" ] || continue
  tname=$(basename "$hex" .hex)
  ./"$COVDIR"/tb_isa +HEX="$hex" +verilator+coverage+file+"$COVDIR/dats/isa_${tname}.dat" > /dev/null 2>&1 || true
done

echo "[COV-REPORT] Generating annotated coverage report..."
rm -rf "$COVDIR/ann_all"
mkdir -p "$COVDIR/ann_all"
verilator_coverage --annotate "$COVDIR/ann_all" --annotate-min 1 --annotate-all "$COVDIR"/dats/*.dat > /dev/null

python3 - << 'PY'
import os, glob, re

files = glob.glob("sim/cov/ann_all/*")
mod_stats = {}
core_hit = 0
core_total = 0

cov_re = re.compile(r"^(\s*\d+|%[0-9a-fA-F]+)\s")

for f in sorted(files):
    bn = os.path.basename(f)
    if not (bn.endswith(".sv") or bn.endswith(".v")): continue
    if bn.startswith("tb_") or "assert" in bn or "ram" in bn: continue
    hit = 0
    total = 0
    with open(f, "r", errors="ignore") as fp:
        for line in fp:
            if "verilator_coverage:" in line: continue
            m = cov_re.match(line)
            if m:
                token = m.group(1).strip()
                total += 1
                if not token.startswith("%"):
                    hit += 1
    if total > 0:
        mod_stats[bn] = (hit, total, (hit/total)*100)
        core_hit += hit
        core_total += total

print(f"\n=================================================================")
print(f"       QDSP AGGREGATE RTL LINE COVERAGE: {core_hit/core_total*100:.2f}% ({core_hit}/{core_total})")
print(f"=================================================================\n")
for m, (h, t, p) in sorted(mod_stats.items(), key=lambda x: x[1][2], reverse=True):
    print(f"{m:32s}: {h:4d} / {t:4d} ({p:6.2f}%)")
print("-" * 55)
PY
