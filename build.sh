#!/usr/bin/env bash
# Build & run the Naada DSP MAC smoke under Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_smoke.S -o programs/build/naada_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/naada_smoke.elf programs/build/naada_smoke.bin
python shared/sw/bin2hex.py programs/build/naada_smoke.bin programs/build/naada_smoke.hex

echo "Building Naada SoC (distinct naada_core + in-pipeline DSP ISA)..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_naada \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada.sv 2>&1 | grep -viE "sorry|warning" || true

echo "Running Naada DSP smoke..."
"$VVP" sim/tb_naada +IMEM="$(pwd)/programs/build/naada_smoke.hex"
