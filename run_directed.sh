#!/usr/bin/env bash
# run_directed.sh — directed tests (sw/directed/*.S), one program per bug found by the
# architecture tests, random co-simulation or review. Each stores 1 to tohost on success.
set -euo pipefail
cd "$(dirname "$0")"
PFX=""
for p in "${RISCV_TC:+$RISCV_TC/}riscv-none-elf-" riscv-none-elf- riscv64-unknown-elf- riscv32-unknown-elf-; do
  if command -v "${p}gcc" > /dev/null 2>&1; then PFX=$p; break; fi
done
[ -n "$PFX" ] || { echo "no RISC-V GCC found (set RISCV_TC)"; exit 1; }
R=.; . rtl/files.sh; mkdir -p sim programs/build
V="${VERILATOR:-verilator --binary --timing -j ${JOBS:-2} -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN}"
CORE=$QDSP_RTL
$V -I$G -Irtl --top-module tb_qdsp --Mdir sim/v_directed -o ../tb_directed $CORE rtl/qdsp_soc.sv tb/tb_qdsp.sv > sim/build_directed.log 2>&1 \
  || { tail -20 sim/build_directed.log; echo "directed: build FAILED"; exit 1; }
$V -DRISCV_DEBUG -I$G -Irtl --top-module tb_qdsp_halt --Mdir sim/v_halt -o ../tb_halt $CORE tb/tb_qdsp_halt.sv > sim/build_halt.log 2>&1 \
  || { tail -20 sim/build_halt.log; echo "halt: build FAILED"; exit 1; }
bad=0
for f in sw/directed/*.S; do
  t=$(basename "$f" .S); b=programs/build/dir_$t
  "${PFX}gcc" -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static -fno-pic -Wl,--no-relax -Isw/directed -T sw/directed/link.ld "$f" -o $b.elf
  "${PFX}objcopy" -O binary -j .text $b.elf $b.bin
  python3 sw/bin2hex.py $b.bin $b.hex > /dev/null
  if [[ $t = *halt* ]]; then   # halts and resumes at random moments, debug build
    ./sim/tb_halt +IMEM="$PWD/$b.hex" > sim/dir_$t.log 2>&1 || true; ok='^HALT: PASS'
    if [ $t = dsp_irq_halt ]; then   # and without halts
      ./sim/tb_directed +IMEM="$PWD/$b.hex" +MAXCYC=200000 | grep '^\[TB\] PASS$' > /dev/null || ok='^not passed without halts'
    fi
  else
    ./sim/tb_directed +IMEM="$PWD/$b.hex" +MAXCYC=100000 > sim/dir_$t.log 2>&1 || true; ok='^\[TB\] PASS$'
  fi
  if grep -q "$ok" sim/dir_$t.log; then echo "directed $t: PASS"; else echo "directed $t: FAIL"; bad=1; fi
done
exit $bad
