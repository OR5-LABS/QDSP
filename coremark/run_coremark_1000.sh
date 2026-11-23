#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
echo "Building CoreMark for simulation (1000 iterations)..."
./src/build_coremark.sh 1000
echo "Running CoreMark on Naada simulation..."
LOG=src/coremark_sim.log
../sim/tb_naada +IMEM=src/coremark.hex +MAXCYC=5000000000 | tee "$LOG"
if grep -aqE '\[TB\] (FAIL|TIMEOUT)|Errors detected' "$LOG" \
   || ! grep -aqE '^\[TB\] PASS$' "$LOG" \
   || ! grep -aq 'Correct operation validated' "$LOG"; then
  echo "CoreMark: FAIL"; exit 1
fi
echo "CoreMark: PASS"
