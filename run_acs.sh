#!/usr/bin/env bash
# run_acs.sh — build & run the Viterbi ACS directed test on the Naada core.
# Reuses tb_naada (watches tohost: 1=PASS, 2=FAIL). Compiles naada_core with the
# custom-1 ACS instruction and runs programs/naada_acs.S.
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_acs.S -o programs/build/naada_acs.elf
"$OBJCOPY" -O binary -j .text programs/build/naada_acs.elf programs/build/naada_acs.bin
python shared/sw/bin2hex.py programs/build/naada_acs.bin programs/build/naada_acs.hex

echo "Building Naada SoC for ACS directed test..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_naada \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada.sv 2>&1 | grep -viE "sorry|warning" || true

echo "Running Naada ACS directed test..."
"$VVP" sim/tb_naada +IMEM="$(pwd)/programs/build/naada_acs.hex"
