#!/usr/bin/env bash
# Build & run the Naada DSP MAC smoke under Icarus Verilog.
# Exits non-zero if any build step fails or the testbench does not report
# "[TB] PASS" (a FAIL/TIMEOUT verdict, an X/FATAL message or no verdict at all
# all fail the script — vvp itself exits 0 after $finish).
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

die() { echo "ERROR: $*" >&2; exit 1; }

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_smoke.S -o programs/build/naada_smoke.elf \
  || die "compiling programs/naada_smoke.S"
"$OBJCOPY" -O binary -j .text programs/build/naada_smoke.elf programs/build/naada_smoke.bin \
  || die "objcopy of naada_smoke.elf"
python shared/sw/bin2hex.py programs/build/naada_smoke.bin programs/build/naada_smoke.hex \
  || die "bin2hex of naada_smoke.bin"

echo "Building Naada SoC (distinct naada_core + in-pipeline DSP ISA)..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_naada \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada.sv > sim/tb_naada.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada.build.log)"

echo "Running Naada DSP smoke..."
log=sim/tb_naada.run.log
"$VVP" sim/tb_naada +IMEM="$(pwd)/programs/build/naada_smoke.hex" 2>&1 | tee "$log"
vrc=${PIPESTATUS[0]}
[ "$vrc" -eq 0 ] || die "vvp exited $vrc"
grep -qE '^\[TB\] PASS' "$log" || die "testbench printed no PASS verdict (see $log)"
grep -qE '\[TB\] (FAIL|TIMEOUT)|FATAL|\$fatal|MISMATCH' "$log" \
  && die "testbench reported a failing verdict (see $log)"
exit 0
