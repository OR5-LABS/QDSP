#!/usr/bin/env bash
# run_dsp.sh - DSP kernels (FIR, biquad, FFT, dot product, matrix, correlation, limiter, Viterbi) in plain C
# and with the DSP instructions on the board SoC in simulation; every result is compared with the reference.
set -euo pipefail
cd "$(dirname "$0")"; source tests/sim_check.sh; mkdir -p sim build
export RISCV_PREFIX="${GCC%gcc}"; A=fpga/arty_bench
bash $A/sw/build.sh dsp -o "$PWD/build/dsp.mem"
SIM_DIR="$PWD/sim/arty" run_check '^DSP: PASS' 'WRONG|DSP: FAIL|TIMEOUT' bash $A/sim.sh build/dsp.mem
