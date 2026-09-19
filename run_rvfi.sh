#!/usr/bin/env bash
# run_rvfi.sh — build & run the Naada RVFI self-checking testbench under Icarus.
# Compiles naada_core with -DRISCV_FORMAL so its RVFI retirement port exists,
# then runs the real naada_smoke program and asserts the RVFI invariants.
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# (re)build the smoke program. rv32im (no C) so the RVFI check-(d) insn compare
# against the IMEM image is an exact 32-bit match at every retired PC.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_smoke.S -o programs/build/naada_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/naada_smoke.elf programs/build/naada_smoke.bin
python shared/sw/bin2hex.py programs/build/naada_smoke.bin programs/build/naada_smoke.hex

echo "Building Naada RVFI testbench (-DRISCV_FORMAL)..."
"$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_naada_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada_rvfi.sv \
  2>&1 | grep -viE "sorry|warning" || true

echo "Running Naada RVFI checker..."
"$VVP" sim/tb_naada_rvfi +IMEM="$(pwd)/programs/build/naada_smoke.hex"
