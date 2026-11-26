#!/usr/bin/env bash
# run_acs.sh — build & run the Viterbi ACS directed test on the QDSP core under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || command -v riscv64-unknown-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/qdsp_acs.S -o programs/build/qdsp_acs.elf
"$OBJCOPY" -O binary -j .text programs/build/qdsp_acs.elf programs/build/qdsp_acs.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/qdsp_acs.bin programs/build/qdsp_acs.hex

echo "Building QDSP SoC for ACS directed test..."
ivl_build sim/tb_qdsp -g2012 -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/qdsp_core.sv rtl/qdsp_soc.sv tb/tb_qdsp.sv

echo "Running QDSP ACS directed test..."
run_check '^\[TB\] PASS$' '\[TB\] (FAIL|TIMEOUT)|FATAL' \
  "$VVP" -n sim/tb_qdsp +IMEM="$(pwd)/programs/build/qdsp_acs.hex"
