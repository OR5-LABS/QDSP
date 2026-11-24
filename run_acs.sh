#!/usr/bin/env bash
# run_acs.sh — build & run the Viterbi ACS directed test on the Naada core under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || command -v riscv64-unknown-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/naada_acs.S -o programs/build/naada_acs.elf
"$OBJCOPY" -O binary -j .text programs/build/naada_acs.elf programs/build/naada_acs.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/naada_acs.bin programs/build/naada_acs.hex

echo "Building Naada SoC for ACS directed test..."
ivl_build sim/tb_naada -g2012 -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/naada_core.sv rtl/naada_soc.sv tb/tb_naada.sv

echo "Running Naada ACS directed test..."
run_check '^\[TB\] PASS$' '\[TB\] (FAIL|TIMEOUT)|FATAL' \
  "$VVP" -n sim/tb_naada +IMEM="$(pwd)/programs/build/naada_acs.hex"
