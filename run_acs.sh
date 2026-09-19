#!/usr/bin/env bash
# run_acs.sh — build & run the Viterbi ACS directed test on the Naada core.
# Reuses tb_naada (watches tohost: 1=PASS, 2=FAIL). Compiles naada_core with the
# custom-1 ACS instruction and runs programs/naada_acs.S.
# Exits non-zero if any build step fails or the testbench does not report
# "[TB] PASS" (vvp itself exits 0 after $finish, so the verdict is checked).
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

die() { echo "ERROR: $*" >&2; exit 1; }

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_acs.S -o programs/build/naada_acs.elf \
  || die "compiling programs/naada_acs.S"
"$OBJCOPY" -O binary -j .text programs/build/naada_acs.elf programs/build/naada_acs.bin \
  || die "objcopy of naada_acs.elf"
python shared/sw/bin2hex.py programs/build/naada_acs.bin programs/build/naada_acs.hex \
  || die "bin2hex of naada_acs.bin"

echo "Building Naada SoC for ACS directed test..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_naada \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada.sv > sim/tb_naada_acs.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada_acs.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada_acs.build.log)"

echo "Running Naada ACS directed test..."
log=sim/tb_naada_acs.run.log
"$VVP" sim/tb_naada +IMEM="$(pwd)/programs/build/naada_acs.hex" 2>&1 | tee "$log"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc"
grep -qE '^\[TB\] PASS' "$log" || die "testbench printed no PASS verdict (see $log)"
grep -qE '\[TB\] (FAIL|TIMEOUT)|FATAL|\$fatal|MISMATCH' "$log" \
  && die "testbench reported a failing verdict (see $log)"
exit 0
