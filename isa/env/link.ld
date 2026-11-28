/* link.ld — QDSP compliance link script (OR5 Labs original, MIT).
   Everything lands contiguously from 0x8000_0000 into qdsp_isa_soc's single unified
   RAM, because the official riscv-tests keep their code and their data in one
   writable image and QDSP resets its PC to 0x8000_0000. */
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text) *(.text.*) }
  .rodata    : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(8);
  .data      : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss       : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  . = ALIGN(8);
  _end = .;
}
