# Xypicasso and Zyfencervk in the RVY QEMU

This QEMU implements Codasip's Xypicasso extension (PICASSO colour-based
use-after-free protection) and Zyfencervk (`YFENCE.RVK`) for RV64Y
(`qemu-system-riscv64y`).

Specifications:

* Xypicasso: `docs/modules/architecture_profiles/partials/assembly_subprofile_cheri.adoc`
  and `partials/insns/ycolrw.adoc` in the Codasip `cap` repository.
  The encodings are in `scripts/src/opcodes/riscv_opcodes/extensions/unratified/rv_xypicasso`.
* Zyfencervk: `src/cheri/zyfencervk.adoc` and `src/cheri/insns/fence_rvk.adoc`
  on the `revocation_fence` branch of riscv-cheri.

## Enabling it

Xypicasso is a CPU property and is **off by default**:

```
qemu-system-riscv64y -cpu rv64,xypicasso=on ...
```

With the property off, the behaviour is the same as before. Only the
disassembler output differs: it names `ycolr`, `ycolw`, `yfence.rvk` and the
`mctbc`, `sctbc` and `vsctbc` CSR numbers even though they are illegal. This
was checked by diffing `-d instr,int` traces of several bare-metal programs
between the old and new binaries.

The property is accepted only by the RV64 build. On `riscv32y` it is a
realize error, because the RV32Y format has too few reserved bits for COL.
Zyfencervk does not have its own property: `xypicasso=on` enables both,
because Xypicasso requires Zyfencervk.

The `mcfgctrl.EN_REVOKE` field from the profile is not modelled. The CPU
property plays its role, so the extension is either present and enabled or
absent. Xyfresco (`EN_REVOKE=10`) is not implemented.

## COL field

`COLBITS = 22`. COL is made of capability metadata bits {[59:53],[42:28]},
concatenated in that order:

* COL[21:15] = metadata[59:53] (`RESERVED1` in `cheri_compressed_cap_128r.h`)
* COL[14:0] = metadata[42:28] (`RESERVED0`)

The register and memory formats agree on these bits, because the 128r null
XOR mask has no bits there. `cap_get_col()` and `cap_set_col()` are in
`target/cheri-common/cheri_utils.h`.

Without Xypicasso, these bits are reserved. A capability with any of them
set fails `cap_check_integrity()`, as before. With Xypicasso,
`cap_has_reserved_bits_set()` (which now takes `env`) ignores the COL bits.
The LEVEL bit is still treated as reserved when Zylg is off. The shared
compressed-capability library was not changed.

## Instructions

| Instruction | Encoding (custom-3, funct3=000) | Notes |
|---|---|---|
| `ycolr rd, rs1` | funct7=1111010, rs2 field=01000 | `rd = rs1.col`, zero-extended. The tag is ignored. |
| `ycolw rd, rs1, rs2` | funct7=0111011 | See below. |
| `yfence.rvk rs1` | funct7=0000000, rs2=0, rd=0 | Architectural no-op. |

These encodings did not collide with anything already decoded: funct7
0000000 and 0111011, and funct5 01000 under funct7 1111010, were unused.
Other values of rd or rs2 for funct7=0000000 are reserved, and stay illegal.
All three instructions decode only with `xypicasso=on`; otherwise they are
illegal instructions.

YCOLW copies rs1 to rd. rd is untagged, with no exception, if any of these
holds:

* rs1 is sealed.
* rs1 fails the integrity checks (malformed bounds, reserved bits, or an
  invalid permission encoding).
* rs1.col is not 0.
* rs2[63:22] is not 0 and rs1 is not the root-rw capability.

Otherwise `rd.col = rs2[21:0]`.

YFENCE.RVK is a no-op because QEMU has no colour cache. Every colour check
reads the colour table directly, in program order, so the explicit stores
are always visible to it. SFENCE.VMA and HFENCE.* therefore need no extra
behaviour either.

## CSRs

| CSR | Number | |
|---|---|---|
| `mctbc` | 0x7ea | Machine Colour Table Base Capability |
| `sctbc` | 0x5ea | A view of `mctbc`, or of `vsctbc` when V=1. Requires S-mode. |
| `vsctbc` | 0x6ea | Requires H. Accessible from M and HS only. |

* They are capability CSRs in the `csr_cap_ops` table. `mctbc` and `vsctbc`
  have their own state; `sctbc` has none, and `get_cap_csr()` maps it to
  `mctbc`, or to `vsctbc` when V=1. The stidc-style swap on V changes is not
  used.
* They are new CLEN registers: reads always return the full capability, in
  both modes. Writes behave like `ddc`: CSRRW writes the full capability in
  capability mode, and otherwise only the address is changed (via
  `cap_scaddr`).
* `Xctbc.address[18:0]` is read-only zero (WARL). A write with any of these
  bits set clears them, using `cap_scaddr`, which keeps the usual
  representability and sealed checks.
* Reset value: null.
* Access needs ASR, as for any CSR numbered at privilege S or above.
* A `csr_ops[]` predicate entry gates existence: the CSRs exist only with
  xypicasso, plus S for `sctbc` and H for `vsctbc`. That entry also gives the
  debugger an integer view of the address.
* Without the property, the translator does not treat these CSR numbers as
  capability CSRs, so they trap exactly as unknown CSRs did before.
* Migration: `mctbc` and `vsctbc` are in a `cpu/xypicasso` vmstate
  subsection, which is only sent when the property is on.

## Colour checks

`riscv_xypicasso_colour_check()` is in `target/riscv/op_helper_cheri.c`. It
is called after all CHERI checks on the access have passed, and before any
standard check (alignment, translation, PMP). It applies when the
authorising capability has a non-zero COL.

1. Xctbc is selected by the effective V of the access:
   * V=1 when executing with V=1.
   * V=1 for HLV/HSV.
   * V=1 for M-mode accesses with MPRV=1, MPV=1 and MPP≠M.
   * Otherwise V=0.

   With V=1, `vsctbc` is used; otherwise `mctbc`.
2. Step 2 of the profile's fault table: cause 26 for loads and 27 otherwise,
   if any of these holds:
   * Xctbc is untagged, sealed or malformed.
   * Xctbc lacks the R permission.
   * The colour enable byte is outside Xctbc's bounds.
3. The colour table byte is read with the access's own mmu_idx, so it uses
   the same translation regime, MPRV and two-stage handling as the access.
   This read goes through `helper_ret_ldub_mmu()`, and any fault it raises is
   a *load* page, guest-page or access fault (13, 21 or 5) with
   `tval` = the colour enable byte address. This holds even when the access
   is a store, AMO or CBO.
4. If the enable bit is 0: cause 26 or 27.
5. Then the access's own normal checks run.

Addresses and reporting:

* Colour enable byte address = `Xctbc.address + col/8`. This is computed
  without forming `address*8 + col`, to avoid overflow.
* The enable is bit `col % 8` of that byte, counting from the LSB.
  **Judgement call:** the profile defines a *bit address* but does not say
  which bit of the byte is bit 0. LSB-first matches the usual RISC-V bit
  numbering and the AMOOR/AMOAND usage in the profile.
* `tval` is the colour enable byte address for every colour fault.
* For causes 26 and 27, `htval`/`mtval2` GVA is set when the access was V=1,
  because tval is then a guest virtual address.
* Causes 26 and 27 can be delegated in `medeleg` and `hedeleg` only when the
  property is on.

The implicit table read uses `helper_ret_ldub_mmu()`, not `cpu_ld*()`. It is
therefore not logged by `-d instr` / the CHERI instruction trace, and it is
not reported to TCG plugins as an explicit access.

### Where the check is applied

* **Loads, stores, AMOs and LR/SC authorised by a capability** (capability
  mode, LY/SY, LR.Y/SC.Y/AMOSWAP.Y, FP, and HLV/HSV in capability mode).
  These all go through `cap_check_common_reg()`, which calls the check under
  `TARGET_CHERI_RISCV_RVY` only. The check sits after the bounds check and
  before the alignment check. A load reports 26; a store or AMO (anything
  that needs W) reports 27.
* **Integer pointer mode with a coloured DDC.** The DDC path is normally
  inline TCG with no helper. A new TB flag, `TB_FLAG_CHERI_DDC_COLOURED`, is
  set only when the property is on and `ddc.col != 0`. When the flag is set,
  `_generate_special_checked_ptr()` emits a `ddc_colour_check` helper after
  the DDC bounds check. Uncoloured DDC therefore generates the same code as
  before.
* **CBO.CLEAN, CBO.FLUSH, CBO.INVAL and CBO.ZERO**, in their `*_cap`
  helpers, after the CHERI checks. They always report 27.
* **HLV/HSV.** The translator stores the HLV/HSV mmu_idx in
  `env->xyp_mmu_idx` around the access, so that the check uses `vsctbc` and
  the guest translation. `riscv_cpu_do_interrupt()` resets it, in case the
  access traps. This store is only emitted when the property is on.
* **Prefetch hints** (PREFETCH.I, PREFETCH.R, PREFETCH.W) are plain ORI
  hints in this QEMU and perform no access, so there is nothing to suppress.

### Not colour checked

* **HLVX.** It is implemented by a helper on an integer address, with no
  CHERI authorisation in this QEMU, so there is no authorising capability to
  take a colour from.
* **Instruction fetch.** The profile leaves PCC colour checks to the future.
* **Vector loads and stores** were not reviewed or tested. They are colour
  checked only if they go through `cap_check_common_reg()`.

## Colour propagation and compares

COL lives in the metadata word, so every instruction that copies or derives
metadata propagates it with no change. This covers:

* YADDI, YADD, YADDRW, YPERMC, YMV, YBNDSWI, YBNDSW, YBNDSRW, YSEALE and
  YMODEW (COL from rs1).
* YHIR (returns the metadata) and YHIW (COL from rs2).
* JALR (COL into PCC) and AUIPC (COL from PCC).

The smoke test checks YADDI, YBNDSWI, YPERMC, YMV, YHIW and JALR/AUIPC.
YEQ already compares the whole metadata, so it compares COL.

Explicit compares were added for the subset relation:

* YSS returns 0 if the colours differ.
* YBLD and YUNSEALS take COL from rs2 (as they already did) and clear the
  tag if `rs1.col != rs2.col`.
* The shared `cap_is_subset*()` helpers were not changed.

Without the property these compares change nothing: COL is reserved, and the
integrity checks already required it to be zero in both operands.

## Judgement calls and deviations

1. **YCOLW on an untagged rs1.** The spec's list of conditions for an
   invalid result does not include "untagged". So for an untagged,
   uncoloured, unsealed and well-formed rs1, COL is written and the result
   stays untagged. In every invalid-result case, COL is left unchanged.
2. **The root-rw capability for the COLBITS probe** is taken to be: tagged,
   unsealed, base 0, top 2^64, with exactly the permission set of the reset
   root capability (`set_max_perms_capability`). The mode (M bit), the
   address and COL are ignored. The capability metadata is not compared
   bit-for-bit, because the M bit differs between the reset `ddc` and PCC.
3. **Xctbc validity also includes integrity.** A malformed Xctbc (bad bounds,
   reserved bits or permission encoding) is treated as invalid and gives
   26/27, the same as an untagged one.
4. **The colour table read uses a byte access**, at the colour enable byte
   address. An access fault therefore reports that byte address, as the
   fault table requires.
5. **SC, a pre-existing QEMU bug, not changed.** The integer `sc.w`/`sc.d`
   are authorised with the *load* check: `gen_sc()` uses
   `get_capmode_dependent_load_addr()`. This means:
   * Their CHERI faults are load-classified (33, not 34).
   * Their colour faults are 26, not 27.

   Fixing it would change behaviour with the extension off, so it was left
   alone; the smoke test records the current behaviour. Also, SC.Y with no
   matching reservation performs no checks at all, so it never colour faults.
6. **Writes to capability CSRs in integer mode** write only the address,
   following the existing `ddc` behaviour. This QEMU's CSR helper cannot
   tell CSRRW apart from CSRRS/CSRRC in the write callback.
7. **Illegal accesses to the Xctbc CSRs with the property on** report
   `mtval` = 0, as for all other capability CSRs in this QEMU: the
   capability CSR helper does not save the instruction bits.
8. **`riscv,isa`** (device tree) is not extended with `xypicasso` or
   `zyfencervk`.
9. **Svyrg `ydc` PTE bit** (bit 54, set for stores of coloured
   capabilities) is not implemented.
10. **Xyquery / YCBO.\*** and **Xyfresco** are not implemented.

## Tests

`tests/xypicasso/run-xypicasso-tests.sh <qemu-system-riscv64y> [clang]`
builds and runs two bare-metal tests on the virt and spike machines. The
tests use the `.insn` macros from `tests/rvy/testmacros.h`. That submodule
still uses the 0.9.9 `ddc` CSR number, so `xypicasso.h` overrides it with
0x03f.

**`test-xypicasso.S`** (`-cpu rv64,xypicasso=on`) covers:

* YCOLW and YCOLR:
  * COLBITS probe on the root capability (0x3fffff).
  * YCOLW invalid results for coloured, sealed and high-rs2 inputs, and the
    untagged-input case.
  * YCOLR.
  * COL propagation.
* The Xctbc CSRs:
  * Read-back and the `sctbc` view.
  * The WARL `address[18:0]`.
* Colour checks:
  * Enabled-colour load, store, AMO, LR/SC and CBO.ZERO succeed.
  * A disabled colour gives 26 for a load and LR, and 27 for a store, AMO,
    CBO.ZERO, CBO.CLEAN and SY (LY gives 26). `mtval` is the enable byte
    address.
  * The CHERI bounds check takes priority (33).
  * A colour enable outside `mctbc`'s bounds gives 26/27.
  * Enabling a colour with a store, followed by YFENCE.RVK.
  * Coloured DDC in integer pointer mode.
  * Untagged `mctbc` gives 26/27 with tval = col/8.
  * `mctbc` without R gives 26.
  * A locked PMP entry over the colour table makes a store give cause 5,
    with `mtval` = enable byte address.
* Compares: YSS, YEQ and YBLD.
* `medeleg` bits 26 and 27 are writable.

**`test-xypicasso-off.S`** (`-cpu rv64`) checks that without the property:

* `ycolr`, `ycolw` and `yfence.rvk` are illegal.
* The CSRs are illegal.
* `medeleg` bits 26 and 27 read as zero.
* A capability with a COL bit set still fails the integrity checks.

Both tests are also run with the opposite setting, where they are expected
to fail.
