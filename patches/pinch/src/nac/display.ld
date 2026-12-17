ENTRY(touch_down)
SECTIONS {
  .text.cp508 0x9c85c : {
    KEEP(*(.text.touch_*))
    KEEP(*(.text.pointer_*))
    *(.text*) *(.rodata*)
  }
  .bss.cp508 0xb8140 (NOLOAD) : { *(.bss*) }
  /DISCARD/ : { *(.ARM.exidx*) *(.ARM.extab*) *(.comment) *(.note*) }
}
