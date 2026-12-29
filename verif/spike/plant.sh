#!/usr/bin/env bash
# plant.sh <spike source> <spike build> <work dir> <parallel jobs> [seeds] [instructions]: every planted bug of plant.py, one at a time.
# FOUND = the comparison stops with a difference. Number 0 is the unchanged core and must pass.
set -uo pipefail
S=$1 B=$2 W=$3 P=$4 N=${5:-200} I=${6:-5000}; H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); rm -rf "$W/src"; mkdir -p "$W/src"; W=$(realpath "$W")
cp -r "$R"/{rtl,shared,verif} "$W/src/"; python3 "$H/plant.py" "$W/src" || exit 1; J=${J:-$P} bash "$W/src/verif/spike/build.sh" "$S" "$B" "$W/b" "$W/src" || exit 1
one() { o=$("$W/b/sim" 1 "$N" "$I" +BUG=$1 2>&1 | head -1); n=$(python3 "$H/plant.py" | awk -v n="$1" '$1 == n'); case "$o" in DIFF*) echo "FOUND  ${n:-0 unchanged}  (${o#DIFFERENCE })";; OK*) echo "MISSED ${n:-0 unchanged core}";; *) echo "ERROR  $n $o";; esac; }
export -f one; export W H N I; n=$(python3 "$H/plant.py" | wc -l); seq 0 "$n" | xargs -P "$P" -I{} bash -c 'one {}' | tee "$W/plant.txt"; echo "found $(grep -c ^FOUND "$W/plant.txt") of $n"
