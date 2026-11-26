#!/usr/bin/env bash
# run_rvfi.sh — build & run the QDSP RVFI self-checking testbench under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || command -v riscv64-unknown-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/qdsp_smoke.S -o programs/build/qdsp_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/qdsp_smoke.elf programs/build/qdsp_smoke.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/qdsp_smoke.bin programs/build/qdsp_smoke.hex

echo "Building QDSP RVFI testbench (-DRISCV_FORMAL)..."
ivl_build sim/tb_qdsp_rvfi -DRISCV_FORMAL -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/qdsp_core.sv rtl/qdsp_soc.sv tb/tb_qdsp_rvfi.sv

echo "Running QDSP RVFI checker..."
run_check '^RVFI: PASS$' 'RVFI: FAIL|\[RVFI\] FAIL|TIMEOUT|FATAL' \
  "$VVP" -n sim/tb_qdsp_rvfi +IMEM="$(pwd)/programs/build/qdsp_smoke.hex"
