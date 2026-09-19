#!/usr/bin/env bash
# run_rvfi.sh — build & run the Naada RVFI self-checking testbench under Icarus.
# Compiles naada_core with -DRISCV_FORMAL so its RVFI retirement port exists,
# then runs the real naada_smoke program and asserts the RVFI invariants.
# Exits non-zero if any build step fails or the checker does not report
# "RVFI: PASS" (vvp itself exits 0 after $finish, so the verdict is checked).
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

die() { echo "ERROR: $*" >&2; exit 1; }

# (re)build the smoke program. rv32im (no C) so the RVFI check-(d) insn compare
# against the IMEM image is an exact 32-bit match at every retired PC.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_smoke.S -o programs/build/naada_smoke.elf \
  || die "compiling programs/naada_smoke.S"
"$OBJCOPY" -O binary -j .text programs/build/naada_smoke.elf programs/build/naada_smoke.bin \
  || die "objcopy of naada_smoke.elf"
python shared/sw/bin2hex.py programs/build/naada_smoke.bin programs/build/naada_smoke.hex \
  || die "bin2hex of naada_smoke.bin"

echo "Building Naada RVFI testbench (-DRISCV_FORMAL)..."
"$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_naada_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada_rvfi.sv > sim/tb_naada_rvfi.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada_rvfi.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada_rvfi.build.log)"

echo "Running Naada RVFI checker..."
log=sim/tb_naada_rvfi.run.log
"$VVP" sim/tb_naada_rvfi +IMEM="$(pwd)/programs/build/naada_smoke.hex" 2>&1 | tee "$log"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc"
grep -qE '^RVFI: PASS' "$log" || die "RVFI checker printed no PASS verdict (see $log)"
grep -qE 'RVFI: FAIL|\[RVFI\] FAIL|TIMEOUT|FATAL|\$fatal' "$log" \
  && die "RVFI checker reported a failing verdict (see $log)"
exit 0
