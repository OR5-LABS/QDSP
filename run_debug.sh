#!/usr/bin/env bash
# run_debug.sh — build & run the Naada RISC-V Debug-Module testbench under
# Icarus. Compiles naada_core with -DRISCV_DEBUG so its direct DMI-style
# abstract-command port set exists, then drives a real halt / abstract GPR
# read+write / resume flow and asserts the outcome, plus a negative control.
#
#   ./run_debug.sh            # healthy build -> DEBUG: PASS
#   ./run_debug.sh negctl     # negative control -> DEBUG: FAIL (as expected)
#
# A third run (tb_naada_debug_mem) checks that the core drives no data-memory
# access at all while it is parked in debug mode.
#
# The script exits non-zero unless ALL THREE runs behave as designed: the
# healthy run must report "DEBUG: PASS", the negative control must report
# "DEBUG: FAIL" (a negative control that passes means the check is not
# load-bearing, and is a script failure too), and the bus-quiet run must report
# "DEBUGMEM: PASS".
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
mkdir -p sim

die() { echo "ERROR: $*" >&2; exit 1; }

echo "Building Naada debug testbench (-DRISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_naada_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv tb/tb_naada_debug.sv > sim/tb_naada_debug.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada_debug.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada_debug.build.log)"

echo "== Naada debug: healthy build =="
hlog=sim/tb_naada_debug.run.log
"$VVP" sim/tb_naada_debug 2>&1 | tee "$hlog"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc on the healthy run"

echo ""
echo "== Naada debug: NEGATIVE CONTROL (+NEGCTL=1, skip x5 debug write) =="
nlog=sim/tb_naada_debug.negctl.log
"$VVP" sim/tb_naada_debug +NEGCTL=1 2>&1 | tee "$nlog"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc on the negative-control run"

echo ""
echo "== Naada debug: no bus activity while halted (AMO / misaligned store) =="
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_naada_debug_mem \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv tb/tb_naada_debug_mem.sv > sim/tb_naada_debug_mem.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada_debug_mem.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada_debug_mem.build.log)"
mlog=sim/tb_naada_debug_mem.run.log
"$VVP" sim/tb_naada_debug_mem 2>&1 | tee "$mlog"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc on the bus-quiet run"

# ---- verdicts ------------------------------------------------------------
# healthy: must PASS outright.
grep -qE '^DEBUG: PASS' "$hlog" || die "healthy run printed no PASS verdict (see $hlog)"
grep -qE '^DEBUG: FAIL|TIMEOUT|FATAL|\$fatal' "$hlog" \
  && die "healthy run reported a failing verdict (see $hlog)"
# negative control: must fail, and for the intended reason (the DRAM check),
# not by timing out or dying early.
grep -qE '^DEBUG: FAIL \([0-9]+ errors\)' "$nlog" \
  || die "negative control did not fail as designed (see $nlog)"
grep -qE '^\[DBG\] FAIL DRAM\[0\] == debug-written x5' "$nlog" \
  || die "negative control failed for the wrong reason (see $nlog)"
# bus-quiet: must PASS outright.
grep -qE '^DEBUGMEM: PASS' "$mlog" || die "bus-quiet run printed no PASS verdict (see $mlog)"
grep -qE '^DEBUGMEM: FAIL|TIMEOUT|FATAL|\$fatal' "$mlog" \
  && die "bus-quiet run reported a failing verdict (see $mlog)"
exit 0
