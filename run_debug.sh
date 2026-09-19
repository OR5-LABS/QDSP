#!/usr/bin/env bash
# run_debug.sh — build & run the Naada RISC-V Debug-Module testbench under
# Icarus. Compiles naada_core with -DRISCV_DEBUG so its direct DMI-style
# abstract-command port set exists, then drives a real halt / abstract GPR
# read+write / resume flow and asserts the outcome, plus a negative control.
#
#   ./run_debug.sh            # healthy build -> DEBUG: PASS
#   ./run_debug.sh negctl     # negative control -> DEBUG: FAIL (as expected)
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
mkdir -p sim

echo "Building Naada debug testbench (-DRISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_naada_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv tb/tb_naada_debug.sv \
  2>&1 | grep -viE "sorry|warning" || true

echo "== Naada debug: healthy build =="
"$VVP" sim/tb_naada_debug

echo ""
echo "== Naada debug: NEGATIVE CONTROL (+NEGCTL=1, skip x5 debug write) =="
"$VVP" sim/tb_naada_debug +NEGCTL=1
