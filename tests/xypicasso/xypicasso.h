/* SPDX-License-Identifier: BSD-2-Clause
 *
 * Shared definitions for the bare-metal Xypicasso (PICASSO colours) tests.
 * Builds on tests/rvy/testmacros.h.
 */
#include "testmacros.h"

/* RVY 0.9.10 moved ddc (tests/rvy still uses the 0.9.9 number). */
#undef CSR_DDC
#define CSR_DDC     0x03f

#define CSR_MTVAL   0x343
#define CSR_MEDELEG 0x302
#define CSR_MCTBC   0x7ea
#define CSR_SCTBC   0x5ea
#define CSR_VSCTBC  0x6ea

#define CAUSE_LOAD_ACCESS   5
#define CAUSE_LOAD_COLOUR   26
#define CAUSE_STORE_COLOUR  27

/* Colour table: Xctbc.address[18:0] is read-only zero, so 512KB aligned. */
#define CTAB_BASE   0x80080000
#define CTAB_LEN    64          /* enables for colours 0..511 */

/* Xypicasso: YCOLR rd, cs1 (funct7=1111010, rs2 field=01000) */
.macro YCOLR rd, cs1
    .insn r RVY_OPC, 0, 0x7a, \rd, \cs1, x8
.endm
/* Xypicasso: YCOLW cd, cs1, rs2 (funct7=0111011) */
.macro YCOLW cd, cs1, rs2
    .insn r RVY_OPC, 0, 0x3b, \cd, \cs1, \rs2
.endm
/* Zyfencervk: YFENCE.RVK rs1 (funct7=0, rd=rs2=0) */
.macro YFENCE_RVK rs1
    .insn r RVY_OPC, 0, 0x00, x0, \rs1, x0
.endm
.macro YHIR rd, cs1
    .insn r RVY_OPC, 0, 0x7a, \rd, \cs1, x7
.endm

/*
 * The trap handler records mcause in s7 and mtval in s8, counts traps in s6
 * and skips the faulting (4-byte) instruction.
 */
.macro RECORD_TRAP_HANDLER
    .balign 4
trap_handler:
    csrr s7, CSR_MCAUSE
    csrr s8, CSR_MTVAL
    addi s6, s6, 1
    csrr t6, CSR_MEPC
    addi t6, t6, 4
    csrw CSR_MEPC, t6
    mret
.endm

/* Arm the trap recorder before an instruction. */
.macro ARM
    li   s7, -1
    li   s8, -1
.endm
/* The armed instruction must not have trapped. */
.macro EXPECT_NO_TRAP
    li   t6, -1
    bne  s7, t6, fail
.endm
/* The armed instruction must have trapped with this cause and tval. */
.macro EXPECT_TRAP cause, tval
    li   t6, \cause
    bne  s7, t6, fail
    li   t6, \tval
    bne  s8, t6, fail
.endm
/* Compare a register against an immediate. */
.macro EXPECT_EQ reg, val
    li   t6, \val
    bne  \reg, t6, fail
.endm
