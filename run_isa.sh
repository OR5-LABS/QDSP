#!/usr/bin/env bash
# run_isa.sh — build & run the OFFICIAL riscv-tests ISA suites on the real
# naada_core, in Icarus Verilog.
#
#   ./run_isa.sh                  # rv32ui rv32um rv32mi (the ISA Naada claims)
#   ./run_isa.sh rv32ui           # one suite
#   ./run_isa.sh rv32ua rv32uc    # the A/C suites the RTL also implements
#
# Sources: third_party/riscv-tests (upstream, unmodified, BSD 3-clause).
# Environment: isa/env/riscv_test.h + isa/env/link.ld (Naada's own bare-metal
# replacement for upstream env/p, which needs CSRs and a trap handler Naada does
# not implement). Each test links at 0x8000_0000 into the unified RAM of
# isa/naada_isa_soc.sv and reports its verdict by storing to tohost.
#
# Prints one line per test (PASS / FAIL / SKIP), a total, and exits non-zero if
# any test fails or fails to build.
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
CMP=third_party/riscv-tests
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
MARCH=rv32im_zicsr_zifencei     # _zicsr/_zifencei only so the sources assemble
MARCH_AC=rv32imac_zicsr_zifencei  # rv32ua/rv32uc need the A and C extensions
DIRS="${*:-rv32ui rv32um rv32mi}"
BUILD=build/isa
mkdir -p sim "$BUILD"

die() { echo "ERROR: $*" >&2; exit 1; }

# ---- tests that cannot run on Naada, with the reason for each ---------------
# Naada implements no CSRs (no Zicsr) and takes no traps: there is no mtvec, so
# the mtvec_handler every rv32mi test relies on can never be entered. The four
# misaligned tests additionally expect an address-misaligned exception, but
# Naada completes misaligned accesses in hardware as two aligned beats.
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
"$IVL" -g2012 -I "$G" -I rtl -I isa -o sim/tb_naada_isa \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/naada_core.sv isa/naada_isa_soc.sv isa/tb_naada_isa.sv \
  > sim/tb_naada_isa.build.log 2>&1
irc=$?
grep -viE "sorry|warning" sim/tb_naada_isa.build.log || true
[ "$irc" -eq 0 ] || die "iverilog failed (see sim/tb_naada_isa.build.log)"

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
    python shared/sw/bin2hex.py "$BUILD/$t.bin" "$BUILD/$t.hex" > /dev/null \
      || die "bin2hex of $t.bin"
    res=$("$VVP" sim/tb_naada_isa +HEX="$(pwd)/$BUILD/$t.hex" 2>&1 | grep -a '^RESULT:')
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
