# sim_check.sh -- helpers sourced by the build/run scripts for Verilator simulation.

if [ -n "${RISCV_TC:-}" ]; then
  if [ -d "${RISCV_TC}/bin" ]; then
    export RISCV_TC="${RISCV_TC}/bin"
  fi
  export PATH="${RISCV_TC}:${PATH}"
fi
PFX="${RISCV_TC:+$RISCV_TC/}"

if [ -z "${GCC:-}" ]; then
  for tuple in riscv-none-elf riscv32-unknown-elf riscv64-unknown-elf riscv-elf riscv64-elf; do
    if command -v "${PFX}${tuple}-gcc" &>/dev/null; then
      export GCC="${PFX}${tuple}-gcc"
      export OBJCOPY="${OBJCOPY:-${PFX}${tuple}-objcopy}"
      break
    fi
  done
fi
export GCC="${GCC:-${PFX}riscv64-unknown-elf-gcc}"
export OBJCOPY="${OBJCOPY:-${PFX}riscv64-unknown-elf-objcopy}"
export PYTHON="${PYTHON:-python3}"

mkdir -p sim
cat << 'EOF' > sim/sim_runner.sh
#!/usr/bin/env bash
if [ "$1" = "-n" ]; then shift; fi
exe="$1"; shift
case "$exe" in
  /*|./*) exec "$exe" "$@" ;;
  *) exec "./$exe" "$@" ;;
esac
EOF
chmod +x sim/sim_runner.sh
export VVP="$(pwd)/sim/sim_runner.sh"

ivl_build() {
  local out="$1"; shift
  local args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -g2012) shift ;;
      -I)
        args+=("-I$2")
        shift 2
        ;;
      -I*)
        args+=("$1")
        shift
        ;;
      *)
        args+=("$1")
        shift
        ;;
    esac
  done
  local top
  top=$(basename "$out")
  mkdir -p sim
  verilator --binary -j 0 \
    -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    "${args[@]}" \
    --top-module "$top" --prefix "V${top}" -o "../$out"
  if [ ! -x "$out" ]; then
    echo "ERROR: Verilator failed to build $out"
    exit 1
  fi
}

run_check() {
  local pass_re="$1" fail_re="$2"; shift 2
  local log rc=0
  log=$("$@" 2>&1) || rc=$?
  printf '%s\n' "$log"
  sim_verdict "$pass_re" "$fail_re" "$rc" "$log"
}

sim_verdict() {
  if [ "$3" -ne 0 ]; then
    echo "ERROR: simulator exited with status $3"; exit 1
  fi
  if printf '%s\n' "$4" | grep -qaE "$2"; then
    echo "ERROR: testbench reported a failure"; exit 1
  fi
  if ! printf '%s\n' "$4" | grep -qaE "$1"; then
    echo "ERROR: testbench gave no PASS verdict"; exit 1
  fi
}
