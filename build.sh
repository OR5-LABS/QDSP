#!/usr/bin/env bash
# Build & run the QDSP DSP MAC smoke under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || command -v riscv64-unknown-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

# ./build.sh [arch|arch-sim] builds the architecture-test simulator (and, for
# "arch", runs the RISC-V Architecture Test suite); no argument runs the DSP smoke.
if [[ "${1:-}" == "arch" || "${1:-}" == "arch-sim" ]]; then
  echo "Building QDSP architecture-test simulator (Verilator)..."
  ivl_build sim/tb_qdsp_arch -I "$G" -I rtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
    "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/qdsp_core.sv tb/tb_qdsp_arch.sv
  if [[ "$1" == "arch" ]]; then
    echo "Running RISC-V Architecture Test suite..."
    "$PYTHON" arch-test/run_arch_test.py
    exit $?
  fi
  exit 0
fi

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/qdsp_smoke.S -o programs/build/qdsp_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/qdsp_smoke.elf programs/build/qdsp_smoke.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/qdsp_smoke.bin programs/build/qdsp_smoke.hex

echo "Building QDSP SoC (distinct qdsp_core + in-pipeline DSP ISA)..."
ivl_build sim/tb_qdsp -g2012 -I "$G" -I rtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/qdsp_core.sv rtl/qdsp_soc.sv tb/tb_qdsp.sv

echo "Running QDSP DSP smoke..."
run_check '^\[TB\] PASS$' '\[TB\] (FAIL|TIMEOUT)|FATAL' \
  "$VVP" -n sim/tb_qdsp +IMEM="$(pwd)/programs/build/qdsp_smoke.hex"
