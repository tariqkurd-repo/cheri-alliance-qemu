/* SPDX-License-Identifier: BSD-2-Clause
 *
 * Without the xypicasso property: YCOLR, YCOLW, YFENCE.RVK and the Xctbc
 * CSRs are illegal, medeleg bits 26/27 are not writable, and the COL bits
 * are reserved (a capability with them set fails the integrity checks).
 * Run with "-cpu rv64" (expected exit code 0) and, as a negative check,
 * with "-cpu rv64,xypicasso=on" (expected to fail with test id 1).
 */
#include "xypicasso.h"

.option norvc
.section .text
.globl _start
_start:
    la   t0, trap_handler
    csrw CSR_MTVEC, t0
    li   s6, 0
    li   s10, 99
    la   s2, buf
    csrrs s0, CSR_DDC, x0
    YMODESWY

    /* 1: the new instructions are illegal */
    li   s10, 1
    ARM
    YCOLR a3, s0
    li   t6, 2                     /* illegal instruction */
    bne  s7, t6, fail
    ARM
    YCOLW a3, s0, t0
    li   t6, 2
    bne  s7, t6, fail
    ARM
    YFENCE_RVK x0
    li   t6, 2
    bne  s7, t6, fail

    /* 2: the CSRs do not exist */
    li   s10, 2
    ARM
    csrr t1, CSR_MCTBC
    li   t6, 2
    bne  s7, t6, fail
    ARM
    csrr t1, CSR_SCTBC
    li   t6, 2
    bne  s7, t6, fail

    /* 3: medeleg bits 26/27 are read-only zero */
    li   s10, 3
    li   t0, (1 << 26) | (1 << 27)
    csrs CSR_MEDELEG, t0
    csrr t1, CSR_MEDELEG
    and  t1, t1, t0
    bnez t1, fail

    /* 4: COL bits are reserved: YBLD of such a capability gives tag 0 */
    li   s10, 4
    YADDRW a5, s0, s2
    li   t0, 64
    YBNDSW a5, a5, t0
    YHIR t0, a5
    li   t1, 1 << 28               /* lowest COL bit */
    or   t0, t0, t1
    PACKY t2, s2, t0
    YBLD a3, s0, t2
    YTAGR t1, a3
    EXPECT_EQ t1, 0
    YBLD a3, s0, a5                /* control: without the bit it is valid */
    YTAGR t1, a3
    EXPECT_EQ t1, 1

    YMODESWI
    TEST_PASS
fail:
    YMODESWI
    TEST_FAIL_S10

RECORD_TRAP_HANDLER

.section .bss
.balign 64
buf:
    .space 64
