/* isa/env/link.ld — link an official riscv-test contiguously at 0x8000_0000,
   code and data together, into the single unified RAM of isa/naada_isa_soc.sv.
   The ISA-test SoC resets naada_core's PC to the same 0x8000_0000 base. */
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
