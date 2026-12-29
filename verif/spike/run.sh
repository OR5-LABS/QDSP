#!/usr/bin/env bash
# run.sh <spike source> <spike build> <work dir> <first seed> <seeds> <instructions per seed>
# QDSP against Spike (linked as a library) and the DSP model with random programs: with the full
# target buffer and with a very small one, whose entries collide. One seed in four runs without interrupts.
set -uo pipefail
S=$(realpath "$1") B=$(realpath "$2") W=$(mkdir -p "$3" && realpath "$3") a=$4 n=$5 N=$6; H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); export OBJCACHE=
bash "$H/build.sh" "$S" "$B" "$W/full" "$R" "" && { echo "== full"; "$W/full/sim" $a $n $N; }
bash "$H/build.sh" "$S" "$B" "$W/small" "$R" "-GBTB_BITS=3 -GBTB_TAG=2" && { echo "== small"; "$W/small/sim" $a $n $N; }
