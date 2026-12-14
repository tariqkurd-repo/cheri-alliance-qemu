/* SPDX-License-Identifier: BSD-2-Clause
 *
 * Xypicasso: HLV and HLVX are colour checked against vsctbc, and HLVX is
 * authorised by a capability (rs1 in capability mode, DDC in integer mode).
 * Run with -cpu rv64,h=true,xypicasso=on.  Runs in M-mode with
 * hstatus.SPVP=1, so HLV/HLVX access memory as VS-mode with bare vsatp and
 * hgatp (GPA = PA); a PMP entry gives S/U access to everything.
 *
 * Registers: s0 = root capability, s1 = colour table capability,
 * a7 = buf capability with colour 9.  s6/s7/s8 = trap count/mcause/mtval.
 * s10 = current test id, reported as the exit code on failure.
 */
#include "xypicasso.h"

#define CSR_HSTATUS 0x600
#define HSTATUS_SPVP (1 << 8)

/* HLV.HU rd, (rs1) and HLVX.HU rd, (rs1) */
.macro HLV_HU rd, rs1
    .insn r 0x73, 4, 0x32, \rd, \rs1, x1
.endm
.macro HLVX_HU rd, rs1
    .insn r 0x73, 4, 0x32, \rd, \rs1, x3
.endm
.macro HLVX_WU rd, rs1
    .insn r 0x73, 4, 0x34, \rd, \rs1, x3
.endm

.option norvc
.section .text
.globl _start
_start:
    la   t0, trap_handler
    csrw CSR_MTVEC, t0
    li   s6, 0
    li   s10, 99
    /* PMP: S/U may access everything (HLV/HLVX run at VS privilege) */
    li   t0, -1
    csrw CSR_PMPADDR0, t0
    li   t0, 0x1f                  /* NAPOT, RWX */
    csrw CSR_PMPCFG0, t0
    li   t0, HSTATUS_SPVP
    csrs CSR_HSTATUS, t0
    la   s2, buf
    li   t0, 0x12345678
    sw   t0, 0(s2)
    csrrs s0, CSR_DDC, x0          /* s0 = root (infinite) capability */
    YMODESWY

    /* colour table s1 = [CTAB_BASE, +64), colour 9 enabled, in vsctbc only */
    li   s10, 1
    li   t0, CTAB_BASE
    YADDRW s1, s0, t0
    li   t0, CTAB_LEN
    YBNDSW s1, s1, t0
    sd   x0, 0(s1)
    sd   x0, 8(s1)
    li   t0, 0x02                  /* colour 9: byte 1, bit 1 */
    sb   t0, 1(s1)
    csrw CSR_VSCTBC, s1
    csrw CSR_MCTBC, x0             /* mctbc invalid: only vsctbc may be used */
    YFENCE_RVK x0

    /* a7 = [buf, buf+64) with colour 9 */
    YADDRW a7, s0, s2
    li   t0, 64
    YBNDSW a7, a7, t0
    li   t0, 9
    YCOLW a7, a7, t0

    /* 2: enabled colour: HLV.HU and HLVX.HU/WU succeed */
    li   s10, 2
    ARM
    HLV_HU a3, a7
    EXPECT_NO_TRAP
    EXPECT_EQ a3, 0x5678
    ARM
    HLVX_HU a3, a7
    EXPECT_NO_TRAP
    EXPECT_EQ a3, 0x5678
    ARM
    HLVX_WU a3, a7
    EXPECT_NO_TRAP
    EXPECT_EQ a3, 0x12345678

    /* 3: disabled colour: HLV and HLVX -> 26, tval = colour enable byte */
    li   s10, 3
    sb   x0, 1(s1)
    YFENCE_RVK s1
    ARM
    HLV_HU a3, a7
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    ARM
    HLVX_HU a3, a7
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    ARM
    HLVX_WU a3, a7
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1

    /* 4: HLVX is authorised by rs1: an untagged capability faults */
    li   s10, 4
    YCOLW a4, x0, x0               /* untagged, uncoloured */
    ARM
    HLVX_HU a3, a4
    li   t6, -1
    beq  s7, t6, fail              /* must trap */
    li   t6, CAUSE_LOAD_COLOUR
    beq  s7, t6, fail              /* but not with a colour fault */

    /* 5: integer mode: HLVX through a DDC with colour 9 (disabled) -> 26 */
    li   s10, 5
    li   t0, 9
    YCOLW t1, s0, t0
    csrw CSR_DDC, t1               /* written in capability mode */
    YMODESWI
    ARM
    HLVX_HU a3, s2
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    li   t0, 0x02                  /* enable colour 9: now succeeds */
    YMODESWY
    sb   t0, 1(s1)
    YFENCE_RVK s1
    YMODESWI
    ARM
    HLVX_HU a3, s2
    EXPECT_NO_TRAP
    EXPECT_EQ a3, 0x5678
    YMODESWY
    csrw CSR_DDC, s0
    YMODESWI
    TEST_PASS
fail:
    YMODESWY
    csrw CSR_DDC, s0
    YMODESWI
    TEST_FAIL_S10

RECORD_TRAP_HANDLER

.section .bss
.balign 64
buf:
    .space 64
