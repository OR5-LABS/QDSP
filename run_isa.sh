#!/usr/bin/env bash
# run_isa.sh — build & run the OFFICIAL riscv-tests ISA suites on the real
# naada_core, in Verilator.
set -euo pipefail
cd "$(dirname "$0")"
source tests/sim_check.sh
G=shared/three_sipp_esr/rtl
CMP=third_party/riscv-tests
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || command -v riscv64-unknown-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
MARCH=rv32im_zicsr_zifencei     # _zicsr/_zifencei only so the sources assemble
MARCH_AC=rv32imac_zicsr_zifencei  # rv32ua/rv32uc need the A and C extensions
DIRS="${*:-rv32ui rv32um rv32mi}"
BUILD=build/isa
mkdir -p sim "$BUILD"

die() { echo "ERROR: $*" >&2; exit 1; }

skip_reason() {
  case "$1" in
    breakpoint)       echo "needs the debug trigger CSRs (tselect/tdata1) and a breakpoint exception" ;;
    csr)              echo "needs the machine/supervisor CSR file and mret" ;;
    illegal)          echo "needs an illegal-instruction trap to mtvec" ;;
    instret_overflow) echo "needs the minstret counter CSR" ;;
    lh-misaligned|lw-misaligned|sh-misaligned|sw-misaligned)
                      echo "expects a misaligned-access exception; Naada completes misaligned accesses in hardware" ;;
    ma_addr)          echo "expects misaligned load/store address exceptions; Naada completes them in hardware" ;;
    ma_fetch)         echo "needs a misaligned-fetch exception and mtvec" ;;
    mcsr)             echo "needs the machine CSRs (mstatus/misa/mvendorid/...)" ;;
    pmpaddr)          echo "needs the PMP CSRs" ;;
    sbreak)           echo "needs an EBREAK exception to mtvec" ;;
    scall)            echo "needs an ECALL exception to mtvec" ;;
    shamt)            echo "expects an illegal-instruction trap for shamt[5]" ;;
    zicntr)           echo "needs the Zicntr counter CSRs (cycle/time/instret)" ;;
    *)                echo "" ;;
  esac
}

echo "Building Naada ISA-test SoC (unified RAM @0x8000_0000)..."
ivl_build sim/tb_naada_isa -I "$G" -I rtl -I isa \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/naada_core.sv isa/naada_isa_soc.sv isa/tb_naada_isa.sv

pass=0; fail=0; skip=0; failed=""
for d in $DIRS; do
  [ -d "$CMP/isa/$d" ] || die "no such suite: $CMP/isa/$d"
  for src in "$CMP/isa/$d"/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    why=$(skip_reason "$t")
    if [ -n "$why" ]; then
      printf "  %-20s SKIP  (%s)\n" "$d/$t" "$why"; skip=$((skip+1)); continue
    fi
    case "$d" in rv32ua|rv32uc) march=$MARCH_AC ;; *) march=$MARCH ;; esac
    if ! "$GCC" -march=$march -mabi=ilp32 -nostdlib -nostartfiles -static -fno-pic \
         -Wl,--no-relax -I isa/env -I "$CMP/isa/macros/scalar" -T isa/env/link.ld \
         "$src" -o "$BUILD/$t.elf" > "$BUILD/$t.cc.log" 2>&1; then
      printf "  %-20s BUILD-ERROR (see %s)\n" "$d/$t" "$BUILD/$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t(build)"; continue
    fi
    "$OBJCOPY" -O binary "$BUILD/$t.elf" "$BUILD/$t.bin" || die "objcopy of $t.elf"
    "$PYTHON" shared/sw/bin2hex.py "$BUILD/$t.bin" "$BUILD/$t.hex" > /dev/null \
      || die "bin2hex of $t.bin"
    res=$("$VVP" -n sim/tb_naada_isa +HEX="$(pwd)/$BUILD/$t.hex" 2>&1 | grep -a '^RESULT:')
    if [ "${res#RESULT: PASS}" != "$res" ]; then
      printf "  %-20s PASS%s\n" "$d/$t" "${res#RESULT: PASS}"; pass=$((pass+1))
    else
      printf "  %-20s %s\n" "$d/$t" "${res:-no RESULT line}"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done

echo "==== riscv-tests on Naada: $pass passed, $fail failed, $skip skipped (of $((pass+fail+skip))) ===="
[ -n "$failed" ] && echo "FAILED:$failed"
[ "$fail" -eq 0 ] || exit 1
[ "$pass" -gt 0 ] || die "no tests ran"
exit 0
