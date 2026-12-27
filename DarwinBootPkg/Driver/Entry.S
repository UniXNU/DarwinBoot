// SPDX-License-Identifier: BSD-2-Clause-Patent
#include <AsmMacroLib.h>

ASM_FUNC(DarwinCurrentEl)
  mrs x0, CurrentEL
  ret

// x0=PA, x1=size: write back and drop the data cache lines of a mapped range.
ASM_FUNC(DarwinFlush)
  cbz x1, 2f
  add x1, x0, x1
  mrs x2, ctr_el0
  ubfx x2, x2, #16, #4
  mov x3, #4
  lsl x2, x3, x2
  sub x3, x2, #1
  bic x0, x0, x3
1:
  dc civac, x0
  add x0, x0, x2
  cmp x0, x1
  b.lo 1b
  dsb sy
2:
  ret

// x0=boot_args PA, x1=entry PA, x2=owned PA, x3=owned size, x4=frame buffer
// PA (0 for none), x5=its size in bytes. Supports both EL1 and EL2 entry
// (dropping EL2 to EL1h with a clean non-trapping hypervisor configuration).
ASM_FUNC(DarwinEnter)
.Ldarwin_enter_start:
  msr daifset, #15
  mrs x6, ctr_el0
  ubfx x6, x6, #16, #4
  mov x7, #4
  lsl x6, x7, x6
  sub x7, x6, #1
  // Paint and flush a 24x24 green square (BGRA 0xFF00FF00) in the bottom-right
  // corner (slot 0 of 3: x=width-120, y=height-48; 12px gap, 24px edge margin)
  // before cache maintenance, MMU shutdown and the branch to the kernel.
  cbz x4, 2f
  ldr x9, [x0, #0x38]
  cbz x9, 2f
  ldr x10, [x0, #0x40]
  ldr x11, [x0, #0x48]
  subs x10, x10, #120
  b.lo 2f
  subs x11, x11, #48
  b.lo 2f
  madd x11, x11, x9, x4
  add x11, x11, x10, lsl #2
  mov w12, #0xFF00
  movk w12, #0xFF00, lsl #16
  mov x10, #24
3:
  mov x13, #96
4:
  subs x13, x13, #4
  str w12, [x11, x13]
  b.ne 4b
  dsb sy
  bic x14, x11, x7
  add x15, x11, #96
5:
  dc civac, x14
  add x14, x14, x6
  cmp x14, x15
  b.lo 5b
  add x11, x11, x9
  subs x10, x10, #1
  b.ne 3b
  dsb sy
2:
  add x5, x2, x3
  bic x4, x2, x7
  dsb sy
1:
  dc civac, x4
  add x4, x4, x6
  cmp x4, x5
  b.lo 1b
  dsb sy
  ic iallu
  dsb sy
  isb
  // Ensure DarwinEnter's own instructions reach PoC before disabling caches/MMU.
  adr x8, .Ldarwin_enter_start
  adr x9, .Ldarwin_enter_end
  bic x8, x8, x7
6:
  dc cvac, x8
  add x8, x8, x6
  cmp x8, x9
  b.lo 6b
  dsb sy

  // If entered at EL2 (for example after an EL2 bounce driver), configure a
  // clean non-trapping EL2 state and drop to EL1h before branching to XNU.
  mrs x9, CurrentEL
  cmp x9, #8
  b.ne 30f

  // Disable EL2 MMU and caches (preserving SCTLR_EL2 RES1 bits).
  movz x9, #0x0830
  movk x9, #0x30c5, lsl #16
  msr sctlr_el2, x9
  tlbi alle2
  dsb sy
  isb

  // Preserve resident EL2 exception vectors parked in TPIDR_EL2 if supplied.
  mrs x9, tpidr_el2
  cbz x9, 10f
  msr vbar_el2, x9
10:

  mrs x9, midr_el1
  msr vpidr_el2, x9
  mrs x9, mpidr_el1
  msr vmpidr_el2, x9

  // HCR_EL2: RW=1 (AArch64 EL1); enable APK|API when Pointer Authentication
  // is advertised in ID_AA64ISAR1_EL1 (APA/API/GPA/GPI fields).
  mov x9, #(1 << 31)
  mrs x10, id_aa64isar1_el1
  movz x11, #0x0ff0
  movk x11, #0xff00, lsl #16
  tst x10, x11
  b.eq 15f
  movk x9, #0x0300, lsl #32
15:
  msr hcr_el2, x9

  msr vttbr_el2, xzr
  msr vtcr_el2, xzr
  msr hstr_el2, xzr

  mrs x9, pmcr_el0
  ubfx x9, x9, #11, #5
  msr mdcr_el2, x9

  msr cnthp_ctl_el2, xzr
  mov x9, #3
  msr cnthctl_el2, x9
  msr cntvoff_el2, xzr

  movz x9, #0x33ff
  msr cptr_el2, x9

  // Enable GICv3 system register interface at EL1 when supported.
  mrs x9, id_aa64pfr0_el1
  ubfx x9, x9, #24, #4
  cbz x9, 20f
  mrs x9, s3_4_c12_c9_5
  orr x9, x9, #0xf
  msr s3_4_c12_c9_5, x9
  isb
  msr s3_4_c12_c11_0, xzr
20:

  mov x9, #(3 << 20)
  msr cpacr_el1, x9
  movz x9, #0x0800
  movk x9, #0x30d0, lsl #16
  msr sctlr_el1, x9
  msr tcr_el1, xzr
  msr ttbr0_el1, xzr
  msr ttbr1_el1, xzr
  tlbi vmalle1
  ic iallu
  dsb sy
  isb

  mov x9, sp
  msr sp_el1, x9
  msr elr_el2, x1
  mov x9, #0x3c5
  msr spsr_el2, x9
  isb
  eret

30:
  mrs x4, sctlr_el1
  bic x4, x4, #1
  bic x4, x4, #4
  bic x4, x4, #0x1000
  msr sctlr_el1, x4
  isb
  tlbi vmalle1
  dsb sy
  isb
  br x1
.Ldarwin_enter_end:
