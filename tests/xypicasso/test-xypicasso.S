/* SPDX-License-Identifier: BSD-2-Clause
 *
 * Smoke test for Xypicasso (PICASSO colours) and Zyfencervk in QEMU.
 * Run with -cpu rv64,xypicasso=on.  Everything runs in M-mode.
 *
 * Registers: s0 = root capability, s1 = colour table capability,
 * s2 = buf address, s3 = coloured_code address, a5 = uncoloured buf capability, a7 = buf capability
 * with colour 9.  s6/s7/s8 = trap count/mcause/mtval (see xypicasso.h).
 * s10 = current test id, reported as the exit code on failure.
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
    la   s3, coloured_code
    csrrs s0, CSR_DDC, x0          /* s0 = root (infinite) capability */
    YMODESWY                       /* capability mode from now on */

    /* 1: COLBITS probe on the root capability: rs2=-1 -> col=0x3fffff */
    li   s10, 1
    li   t0, -1
    YCOLW a2, s0, t0
    YCOLR a3, a2
    EXPECT_EQ a3, 0x3fffff
    YTAGR a3, a2
    EXPECT_EQ a3, 1

    /* 2: YCOLW on an already coloured capability -> untagged */
    li   s10, 2
    li   t0, 5
    YCOLW a4, a2, t0
    YTAGR a3, a4
    EXPECT_EQ a3, 0

    /* buf capability: a5 = [buf, buf+64), uncoloured */
    YADDRW a5, s0, s2
    li   t0, 64
    YBNDSW a5, a5, t0
    YTAGR a3, a5
    li   s10, 3
    EXPECT_EQ a3, 1

    /* 4: rs2[63:22] != 0 on a non-root capability -> untagged */
    li   s10, 4
    li   t0, 0x400009
    YCOLW a4, a5, t0
    YTAGR a3, a4
    EXPECT_EQ a3, 0

    /* 5: YCOLW on a sealed capability -> untagged */
    li   s10, 5
    YSENTRY a4, s0
    li   t0, 9
    YCOLW a4, a4, t0
    YTAGR a3, a4
    EXPECT_EQ a3, 0

    /* 6: YCOLW on an untagged capability: stays untagged, COL written */
    li   s10, 6
    li   t0, 9
    YCOLW a4, x0, t0
    YTAGR a3, a4
    EXPECT_EQ a3, 0
    YCOLR a3, a4
    EXPECT_EQ a3, 9

    /* 7: valid YCOLW and YCOLR; a7 = buf capability with colour 9 */
    li   s10, 7
    li   t0, 9
    YCOLW a7, a5, t0
    YTAGR a3, a7
    EXPECT_EQ a3, 1
    YCOLR a3, a7
    EXPECT_EQ a3, 9
    YCOLR a3, a5
    EXPECT_EQ a3, 0

    /* 8: COL propagates through YADDI, YBNDSWI, YPERMC, YMV */
    li   s10, 8
    YADDI a4, a7, 8
    YCOLR a3, a4
    EXPECT_EQ a3, 9
    YBNDSWI a4, a4, 8
    YCOLR a3, a4
    EXPECT_EQ a3, 9
    YTAGR a3, a4
    EXPECT_EQ a3, 1
    li   t0, 0
    YPERMC a4, a4, t0
    YCOLR a3, a4
    EXPECT_EQ a3, 9
    YMV  a4, a7
    YCOLR a3, a4
    EXPECT_EQ a3, 9

    /* 9: colour table: s1 = [CTAB_BASE, +64), mctbc = s1, colour 9 on */
    li   s10, 9
    li   t0, CTAB_BASE
    YADDRW s1, s0, t0
    li   t0, CTAB_LEN
    YBNDSW s1, s1, t0
    sd   x0, 0(s1)                 /* all colours 0..511 disabled */
    sd   x0, 8(s1)
    li   t0, 0x02                  /* colour 9: byte 1, bit 1 */
    sb   t0, 1(s1)
    csrw CSR_MCTBC, s1
    YFENCE_RVK x0
    csrr t1, CSR_MCTBC             /* reads back the capability */
    YEQ  a3, t1, s1
    EXPECT_EQ a3, 1
    csrr t1, CSR_SCTBC             /* sctbc is a view of mctbc */
    YEQ  a3, t1, s1
    EXPECT_EQ a3, 1

    /* 10: address[18:0] of mctbc is read-only zero */
    li   s10, 10
    YADDI t1, s1, 0x40
    csrw CSR_MCTBC, t1
    csrr t1, CSR_MCTBC
    YEQ  a3, t1, s1
    EXPECT_EQ a3, 1

    /* 11: enabled colour: load, store, AMO, LR/SC and CBO.ZERO succeed */
    li   s10, 11
    ARM
    ld   t1, 0(a7)
    sd   t1, 8(a7)
    amoadd.d t1, t1, (a7)
    lr.d t1, (a7)
    sc.d t1, t1, (a7)
    CBO_ZERO a7
    EXPECT_NO_TRAP
    YFENCE_RVK a7

    /* a4 = buf capability with colour 10 (byte 1, bit 2: disabled) */
    li   t0, 10
    YCOLW a4, a5, t0

    /* 12: disabled colour: load -> 26, tval = colour enable byte address */
    li   s10, 12
    ARM
    ld   t1, 0(a4)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    /* 13: store -> 27 */
    li   s10, 13
    ARM
    sd   t1, 0(a4)
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1
    /* 14: AMO -> 27 */
    li   s10, 14
    ARM
    amoadd.d t1, t1, (a4)
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1
    /*
     * 15: LR -> 26.  SC should be 27, but this QEMU authorises the integer
     * SC with the *load* check (gen_sc() uses
     * get_capmode_dependent_load_addr(), so even its CHERI faults are load
     * faults), so the colour fault is reported as 26 too.  Pre-existing
     * bug, deliberately not changed (see docs/xypicasso-qemu.md).
     */
    li   s10, 15
    ARM
    lr.d t1, (a4)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    ARM
    sc.d t1, t1, (a4)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    /* (SC.Y without a matching reservation does no checks at all.) */
    /* 16: CBO.ZERO and CBO.CLEAN -> 27 */
    li   s10, 16
    ARM
    CBO_ZERO a4
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1
    ARM
    CBO_CLEAN a4
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1
    /* 17: capability load/store (LY/SY) -> 26/27 */
    li   s10, 17
    ARM
    LY   t1, 0(a4)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    ARM
    SY   a5, 0(a4)
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1

    /* 18: CHERI checks come first: out-of-bounds coloured load -> 33 */
    li   s10, 18
    ARM
    ld   t1, 64(a4)
    li   t6, 33
    bne  s7, t6, fail

    /* 19: colour enable outside mctbc bounds (colour 1000 -> byte 125) */
    li   s10, 19
    li   t0, 1000
    YCOLW a6, a5, t0
    ARM
    ld   t1, 0(a6)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 125
    ARM
    sd   t1, 0(a6)
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 125

    /* 20: colour enables can be set by any store; colour 10 now on */
    li   s10, 20
    li   t0, 0x06
    sb   t0, 1(s1)
    YFENCE_RVK s1
    ARM
    ld   t1, 0(a4)
    EXPECT_NO_TRAP
    li   t0, 0x02
    sb   t0, 1(s1)                 /* colour 10 off again */
    YFENCE_RVK x0

    /* 21: YSS compares COL */
    li   s10, 21
    YSS  a3, a5, a7                /* same bounds, different colour */
    EXPECT_EQ a3, 0
    YSS  a3, a7, a7
    EXPECT_EQ a3, 1
    YSS  a3, s0, a5                /* root is a superset of buf */
    EXPECT_EQ a3, 1

    /* 22: YEQ compares COL */
    li   s10, 22
    YEQ  a3, a5, a7
    EXPECT_EQ a3, 0

    /* 23: YBLD: rd.col from rs2, untagged unless rs1.col == rs2.col */
    li   s10, 23
    YHIR t0, a7                    /* metadata of a7 (colour 9) */
    PACKY t2, s2, t0               /* untagged copy of a7 */
    YBLD a3, a7, t2
    YTAGR t1, a3
    EXPECT_EQ t1, 1
    YCOLR t1, a3
    EXPECT_EQ t1, 9
    YBLD a3, s0, t2                /* root has colour 0 */
    YTAGR t1, a3
    EXPECT_EQ t1, 0
    /* 24: YHIW (PACKY) propagates COL from rs2 */
    li   s10, 24
    YCOLR t1, t2
    EXPECT_EQ t1, 9

    /* 25: JALR propagates COL into PCC, AUIPC propagates it from PCC */
    li   s10, 25
    auipc t0, 0                    /* capability-mode code capability */
    YADDRW t0, t0, s3
    li   t1, 3
    YCOLW t0, t0, t1
    jalr ra, 0(t0)
    EXPECT_EQ a3, 3

    /* 26: coloured DDC in integer pointer mode */
    li   s10, 26
    csrw CSR_DDC, a7               /* DDC = colour 9 (enabled) */
    YMODESWI
    ARM
    ld   t1, 0(s2)
    sd   t1, 8(s2)
    EXPECT_NO_TRAP
    YMODESWY
    csrw CSR_DDC, a4               /* DDC = colour 10 (disabled) */
    YMODESWI
    ARM
    ld   t1, 0(s2)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    ARM
    sd   t1, 0(s2)
    EXPECT_TRAP CAUSE_STORE_COLOUR, CTAB_BASE + 1
    YMODESWY
    csrw CSR_DDC, s0               /* DDC = root again */

    /* 27: medeleg bits 26 and 27 are writable */
    li   s10, 27
    li   t0, (1 << 26) | (1 << 27)
    csrs CSR_MEDELEG, t0
    csrr t1, CSR_MEDELEG
    and  t1, t1, t0
    bne  t1, t0, fail
    csrc CSR_MEDELEG, t0

    /* 28: untagged mctbc: load -> 26, store -> 27, tval = 0 + col/8 */
    li   s10, 28
    csrw CSR_MCTBC, x0
    ARM
    ld   t1, 0(a7)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, 1
    ARM
    sd   t1, 0(a7)
    EXPECT_TRAP CAUSE_STORE_COLOUR, 1
    /* Uncoloured accesses are not checked at all. */
    ARM
    ld   t1, 0(a5)
    EXPECT_NO_TRAP

    /* 29: mctbc without read permission -> 26 */
    li   s10, 29
    li   t0, (1 << 18)             /* clear R (permission bit 18) */
    YPERMC t1, s1, t0
    csrw CSR_MCTBC, t1
    ARM
    ld   t1, 0(a7)
    EXPECT_TRAP CAUSE_LOAD_COLOUR, CTAB_BASE + 1
    csrw CSR_MCTBC, s1

    /*
     * 30: an access fault on the colour table read is a *load* access
     * fault (5) even for a store, with tval = colour enable byte address.
     * A locked PMP entry with no permissions covers the colour table (and
     * applies to M-mode).  This must be the last test.
     */
    li   s10, 30
    li   t0, (CTAB_BASE >> 2) | ((4096 >> 3) - 1)   /* NAPOT 4KB */
    csrw CSR_PMPADDR0, t0
    li   t0, 0x98                  /* L=1, A=NAPOT, R=W=X=0 */
    csrw CSR_PMPCFG0, t0
    ARM
    sd   t1, 0(a7)
    EXPECT_TRAP CAUSE_LOAD_ACCESS, CTAB_BASE + 1
    ARM
    ld   t1, 0(a7)
    EXPECT_TRAP CAUSE_LOAD_ACCESS, CTAB_BASE + 1
    ARM
    ld   t1, 0(a5)                 /* uncoloured: no table read */
    EXPECT_NO_TRAP

    YMODESWI
    TEST_PASS
fail:
    YMODESWY
    csrw CSR_DDC, s0               /* in case DDC was coloured */
    csrw CSR_PMPCFG0, x0
    YMODESWI
    TEST_FAIL_S10

/* Called with a coloured PCC: returns PCC.col (via AUIPC) in a3. */
.balign 4
coloured_code:
    auipc t1, 0
    YCOLR a3, t1
    jalr x0, 0(ra)

RECORD_TRAP_HANDLER

.section .bss
.balign 64
buf:
    .space 64
