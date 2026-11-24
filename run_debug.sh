#!/usr/bin/env bash
# run_debug.sh — build & run the Naada RISC-V Debug-Module testbench under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
mkdir -p sim

die() { echo "ERROR: $*" >&2; exit 1; }

echo "Building Naada debug testbench (-DRISCV_DEBUG)..."
ivl_build sim/tb_naada_debug -DRISCV_DEBUG -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/naada_core.sv tb/tb_naada_debug.sv

echo "== Naada debug: healthy build =="
hlog=sim/tb_naada_debug.run.log
"$VVP" -n sim/tb_naada_debug 2>&1 | tee "$hlog"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc on the healthy run"

echo ""
echo "== Naada debug: NEGATIVE CONTROL (+NEGCTL=1, skip x5 debug write) =="
nlog=sim/tb_naada_debug.negctl.log
set +e
"$VVP" -n sim/tb_naada_debug +NEGCTL=1 2>&1 | tee "$nlog"
vrc=${PIPESTATUS[0]}
set -e

echo ""
echo "== Naada debug: no bus activity while halted (AMO / misaligned store) =="
ivl_build sim/tb_naada_debug_mem -DRISCV_DEBUG -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/naada_core.sv tb/tb_naada_debug_mem.sv
mlog=sim/tb_naada_debug_mem.run.log
"$VVP" -n sim/tb_naada_debug_mem 2>&1 | tee "$mlog"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc on the bus-quiet run"

# ---- verdicts ------------------------------------------------------------
grep -qE '^DEBUG: PASS' "$hlog" || die "healthy run printed no PASS verdict (see $hlog)"
grep -qE '^DEBUG: FAIL|TIMEOUT|FATAL|\$fatal' "$hlog" \
  && die "healthy run reported a failing verdict (see $hlog)"

grep -qE '^DEBUG: FAIL \([0-9]+ errors\)' "$nlog" \
  || die "negative control did not fail as designed (see $nlog)"
grep -qE '^\[DBG\] FAIL DRAM\[0\] == debug-written x5' "$nlog" \
  || die "negative control failed for the wrong reason (see $nlog)"

grep -qE '^DEBUGMEM: PASS' "$mlog" || die "bus-quiet run printed no PASS verdict (see $mlog)"
grep -qE '^DEBUGMEM: FAIL|TIMEOUT|FATAL|\$fatal' "$mlog" \
  && die "bus-quiet run reported a failing verdict (see $mlog)"
exit 0
