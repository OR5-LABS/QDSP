#!/usr/bin/env bash
# run_dsp.sh - DSP kernels (FIR, biquad, FFT, dot product, matrix, correlation, limiter, Viterbi) in plain C
# and with the DSP instructions on the board SoC in simulation; every result is compared with the reference.
set -euo pipefail
cd "$(dirname "$0")"; source tests/sim_check.sh; mkdir -p sim build
export RISCV_PREFIX="${GCC%gcc}"; A=fpga/arty_bench
bash $A/sw/build.sh dsp -o "$PWD/build/dsp.mem"
SIM_DIR="$PWD/sim/arty"; export SIM_DIR
run_check '^DSP: PASS' 'WRONG|DSP: FAIL|TIMEOUT' bash $A/sim.sh build/dsp.mem | tee sim/dsp.log
# speed: 128 passes of a loop of two instructions; a loop that is not predicted costs three cycles more per pass
n=$(awk '/^dot product/ {print $7}' sim/dsp.log); [ "${n:-9999}" -le 300 ] && echo "hardware loop: PASS ($n cycles)" || { echo "hardware loop: FAIL ($n cycles)"; exit 1; }
