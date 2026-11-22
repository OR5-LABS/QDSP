# Benchmark Reports — Naada

Detailed results from running CoreMark 1.0 and Dhrystone 2.1 on the **Naada** DSP-class RV32IM processor core with in-pipeline saturating MAC and SIMD instructions. Measurements are taken in cycle-accurate Verilator simulation at a 50 MHz equivalent clock.

---

## Benchmark Summary

| Benchmark | Score | Metric | Target Frequency | Equivalent Score |
| :--- | :---: | :---: | :---: | :---: |
| **CoreMark 1.0** | **2.45** | CoreMark / MHz | 50 MHz | **122.50 CoreMark** |
| **Dhrystone 2.1** | **0.98** | DMIPS / MHz | 50 MHz | **48.89 DMIPS** |

---

## Reproducing the Results

Build the Verilator simulator and run the benchmarks:

```bash
make          # or ./build.sh
make bench    # runs both coremark and dhrystone
```

Or invoke each suite individually:

```bash
make coremark    # or: cd coremark && ./run_coremark.sh 10
make dhrystone   # or: cd dhrystone && ./run_dhrystone.sh 1000
```

---

## CoreMark 1.0

CoreMark exercises list processing, matrix manipulation, state-machine transitions, and CRC validation.

| Metric | Measurement (50 MHz eq.) |
| :--- | :---: |
| Iterations | 10 |
| Total Clock Cycles | 4,068,081 |
| Total Execution Time | 81.36 ms (@ 50 MHz) |
| Cycles per Iteration | 406,808 |
| Iterations / sec | 122.9 |
| **CoreMark / MHz** | **2.45** |
| **Total CoreMark** | **122.50** |
| Correct Operation Validation | **PASS** (seedcrc: `0xe9f5`, final: `0xfcaf`) |

### Console Output Log

```text
2K performance run parameters for coremark.
CoreMark Size    : 666
Total ticks      : 4068081
Total cycles     : 4068081
Cycles/Iteration : 406808
CoreMark/MHz     : 2.45
Total time (secs): 0
Iterations       : 10
Compiler version : GCC
Compiler flags   : -O2 -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -fno-pic -Wl,--no-relax -fno-builtin
Memory location  : DRAM
seedcrc          : 0xe9f5
[0]crclist       : 0xe714
[0]crcmatrix     : 0x1fd7
[0]crcstate      : 0x8e3a
[0]crcfinal      : 0xfcaf
Correct operation validated. See README.md for run and reporting rules.
[TB] tohost = 0x00000001 at cycle 4102358
[TB] PASS
```

---

## Dhrystone 2.1

Dhrystone 2.1 measures integer processing performance, testing string manipulation, pointer indirection, and arithmetic pipelines.

| Metric | Measurement (50 MHz eq.) |
| :--- | :---: |
| Runs | 1,000 |
| Total Execution Cycles | 582,021 |
| Microseconds per Run | 11.64 µs (@ 50 MHz) |
| Dhrystones / sec | 85,907 |
| **DMIPS** | **48.894** |
| **DMIPS / MHz** | **0.9778 (0.98)** |

### Console Output Log

```text
Dhrystone Benchmark, Version 2.1 (Language: C)
Program compiled without 'register' attribute
Execution starts, 1000 runs through Dhrystone
Execution ends

Final values of the variables used in the benchmark:

Int_Glob:            5
Bool_Glob:           1
Ch_1_Glob:           A
Ch_2_Glob:           B
Arr_1_Glob[8]:       7
Arr_2_Glob[8][7]:    1010
Ptr_Glob->Discr:     0
        ->Int_Comp:  17
Next_Ptr_Glob->Discr: 0
        ->Int_Comp:  18
Int_1_Loc:           7
Int_2_Loc:           39
Int_3_Loc:           9
Enum_Loc:            1
Str_1_Loc:           DHRYSTONE PROGRAM, 1'ST STRING
Str_2_Loc:           DHRYSTONE PROGRAM, 2'ND STRING

Microseconds for one run through Dhrystone:  11
Dhrystones per Second:                       85907
DMIPS:                                       48.894
DMIPS/MHz:                                   0.977
[TB] tohost = 0x00000001 at cycle 602254
[TB] PASS
```
