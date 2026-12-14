/* SPDX-License-Identifier: BSD-2-Clause
 *
 * SC.W / SC.D are stores: their CHERI checks are store checks and their
 * faults are store/AMO faults (cause 34), not load faults (cause 33).
 * Everything runs in M-mode, capability mode. Exit code 0 = pass, otherwise
 * the failing test id.
 */
#include "testmacros.h"

#undef CSR_DDC
#define CSR_DDC   0x03f   /* 0.9.10 number; tests/rvy still has the 0.9.9 one */
#define CSR_MTVAL 0x343
#define CHERI_LD_FAULT 33
#define CHERI_ST_FAULT 34

/* Trap handler: record mcause in s7, skip the faulting instruction. */
.macro RECORD_TRAP_HANDLER
    .balign 4
trap_handler:
    csrr s7, CSR_MCAUSE
    csrr t6, CSR_MEPC
    addi t6, t6, 4
    csrw CSR_MEPC, t6
    mret
.endm

.option norvc
.section .text
.globl _start
_start:
    la   t0, trap_handler
    csrw CSR_MTVEC, t0
    li   s10, 99
    la   s2, buf
    csrrs s0, CSR_DDC, x0          /* s0 = root capability */
    YMODESWY                       /* capability mode */

    /* a5 = [buf, buf+64), all permissions */
    YADDRW a5, s0, s2
    li   t0, 64
    YBNDSW a5, a5, t0

    /* 1: LR/SC with full permissions succeeds */
    li   s10, 1
    li   s7, -1
    lr.d t1, (a5)
    li   t2, 0x55
    sc.d t3, t2, (a5)
    li   t6, -1
    bne  s7, t6, fail
    bnez t3, fail

    /* a6 = a5 without store permission (W is architectural permission bit 1) */
    li   t0, ~(1 << 1)
    YPERMC a6, a5, t0

    /* 2: SC.D without store permission -> CHERI store/AMO fault (34) */
    li   s10, 2
    li   s7, -1
    lr.d t1, (a5)
    sc.d t3, t2, (a6)
    li   t6, CHERI_ST_FAULT
    bne  s7, t6, fail

    /* 3: SC.W without store permission -> 34 */
    li   s10, 3
    li   s7, -1
    lr.w t1, (a5)
    sc.w t3, t2, (a6)
    li   t6, CHERI_ST_FAULT
    bne  s7, t6, fail

    /* (SC needing no load permission can't be tested here: removing R also
     * removes W, as write-only permissions are not representable in RVY.) */

    YMODESWI                       /* integer mode: the exit macros use integer addresses */
    TEST_PASS
fail:
    YMODESWI
    TEST_FAIL_S10

RECORD_TRAP_HANDLER

.section .data
.balign 64
buf:
    .zero 64
