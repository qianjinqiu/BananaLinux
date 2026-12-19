# The ARM9/ARM7 JIT: what one block costs, what is left, what it is worth (2026-12-19)

Analysis only; every number below is either from the code (`file:line`, countable) or quoted from
`bananads/docs/PERF.md` (marked). Device numbers that only a counter can give are named. Tree read:
`E:\bananaos\.ref\melonDS-perf\src\` at a8a01274 (all 75 patches applied), BananaDS docs at 5245a84.

Frame budget the coordinator set: emulation thread ~6.5 ms/frame at 1608 MHz today, goal <= 5.5 ms
(180 emulated fps). The JIT's generated code is ~29-32% of that thread and its dispatch/exit-stub/compile
side another ~7% (PERF.md "Where the main thread's time goes", mkjit's 29.1%, jitcode's 32%), i.e.
~2.3-2.5 ms. Everything in this report is about that ~2.4 ms.

---

## 1. What one ARM9 block costs today

### 1.1 Registers and conventions (the fixed state of all generated code)

- `x29 = RCPU`, `w28 = RCycles`, `w27 = RCPSR`, `x26 = the CPU's fastmem base` (`ARMJIT_A64/ARMJIT_Compiler.h:41-44`).
- Host allocatable: w19-w25 (callee-saved), w8-w15 (caller-saved) — 15 (`ARMJIT_Compiler.cpp:92-98`).
- PINREGS `300f` (BananaDS default, `emu.cpp:881`): guest r0,r1,r2,r3,r12,r13 live in w19-w24 across
  linked blocks (`Compiler::SetupPins`, `ARMJIT_Compiler.cpp:1760-1792`); w25 is free.
- LOOPREGS is on (BananaDS `jit.loopregs` default on since the J6 gate, `emu.cpp:920`): a block that
  branches back to its own start may become a LoopMode block — every guest register it uses stays in a
  host register round the loop, a leftover callee-saved register holds the Timestamp address
  (`LoopTsReg`, `ARMJIT_Compiler.cpp:2019-2027`), and its way round skips the CPSR store (ExitLazyLoop).

### 1.2 Entry (the loop's way in)

`ARM_Dispatch` (`ARMJIT_A64/ARMJIT_Linkage.S:36-65`), hot path, counted from the code:

| instruction | count |
|---|---|
| stp pairs saving x19-x30 | 6 (12 host stores) |
| mov x26, x2 (patch 0040: the base, so blocks have no prologue) | 1 |
| adrp+ldr `melonds_jit_link`, cbz (link request, usually empty) | 3 |
| mov x29 (RCPU) | 1 |
| ldr RCycles, ldr RCPSR | 2 loads |
| br x1 | 1 |

= 14 instructions, 12 host-register stores, 2 CPU-state loads. Then the block's entry prologue with
`300f`: `Comp_EntryPrologue` → `Comp_PinnedSync(false)` = 3 LDP (r0/r1, r2/r3, r12/r13), 3 loads of
24 bytes (`ARMJIT_Compiler.cpp:1794-1815`). Every other guest register is an LDR at its first use.

A linked exit, DynExit or self loop enters past the prologue (`EntrySkip[Num]`, patch 0300/0400), so the
cost above is paid once per *return to the loop*, not per block.

### 1.3 Per guest instruction, by kind (all from the emitters; "conditional" = ARM cond < 0xE)

| guest kind | host instructions (hot way) | CPU-state memory accesses |
|---|---|---|
| Thumb DP imm, sets NZCV (ADD/SUB/CMP/MOV) | 1 (`adds`); LAZYFLAGS leaves flags in NZCV (`DropsPendingFlags`, `ARMJIT_Compiler.cpp:971-990`) | 0 |
| Thumb DP, register forms | 1-3 | 0 |
| ARM conditional DP, no S | 1 (b.cond on live host flags, `CheckCondition` `ARMJIT_Compiler.cpp:750-775`) + 1 op + 1 `ADD w28` (conditional cycles are not folded, `Comp_AddCycles_C` `ARMJIT_Compiler.cpp:2374-2386`) = 3; the 6-instruction table (LSR/MOVI2R/LSLV/ANDI2R/CBZ or TBZ) only when the host flags were lost | 0 |
| ARM DP with S (NZCV+CV from one `mrs`) | cond check + op + (lazy: 0, else MRS/AND/ORR 3) | 0-1 (CPSR store only at exit, via stub) |
| register-shift operand with S | +4-9 (`Comp_RegShiftReg`, `ARMJIT_ALU.cpp:26-98`) | 0 |
| fastmem load 32-bit, offset 0 (`OptMemAddr`) | AND w1 + LDR + UBFIZ+RORV (rotate) = 4; with offset +1 | 1 (the guest access) |
| fastmem load 8/16-bit | AND + LDR(B/H) = 2 | 1 |
| fastmem store 32-bit | AND + STR = 2 (address in rn itself) | 1 |
| load/store that faulted once → patched call | `BL PatchedLoad/StoreFunc`: MRS NZCV (KEEPFLAGS) + ABI push/pop (4+4) + call + fixup ≈ 11, then `SlowRead9/SlowWrite9`'s inline common cases (~40-70 with 0010's routes, `ARMJIT.cpp:303-576`) | several |
| LDM/STM fastmem (0008) | ADD x1, x26, x0 (1) + STP/LDP per pair + 2 (push x30, ret) ≈ n/2+4 | n guest words |
| LDM/STM slow call | gather/scatter to stack (n/2 pairs) + PushRegs/PopRegs + `BL SlowBlockTransfer9` ≈ 20+4n; with 0121 the main-RAM body is a plain loop | n |
| B imm (taken or fall-through, FOLDEXIT) | CheckCondition 1 (conditional) + per-way exit: BL ExitCheck 1; R15 store deferred to the stub (`OptExitPC`), RegionCodeCycles store skipped when known (`Comp_KnownCodeStore`, `ARMJIT_Branch.cpp:201-213`); fetch cycles folded into ConstantCycles | via stub |
| BL | + MOVI2R lr 1-2 | via stub |
| BX/BLX reg, POP/LDM pc, LDR pc | MOV w0 (1) + BL `JumpToFunc` (`Gen_JumpTo9` ≈ 17-18 instr: RegionCodeCycles store, ITCM/kCodeCacheTiming CSELs, R15 store, cycles) + DYNCACHE hit: movz/movk w1, cmp, b.ne, bl ExitCheck, b slot = 6 | several |
| MCR p15 nop (0086, `A_Comp_MCRNop` `ARMJIT_Compiler.cpp:141-189`) | UBFX+CBNZ = 2 hot; cycles folded; user mode → far region (the old ~75-instruction call) | via stub |
| interpreter fallback (no compiler) | SaveCycles+SaveCPSR+RegCache.Flush+PinnedSync (stores) + MOVI2R/STR for R15, CurInstr, (CodeCycles ARM9) + MOV x0 + BL + LoadCycles/LoadCPSR/PinnedSync ≈ 20-30, then the `A_*` itself (~100-400 with the interpreter's slow-memory calls) | many |

Cycles: unconditional instructions' cycles are folded once per block into `ConstantCycles` and added with
one `ADD w28, w28, #ConstantCycles` at the block's end (`ARMJIT_Compiler.cpp:2292-2293`); conditional
ones add per instruction. Known upstream quirks kept because they change timing if "fixed":
`Comp_AddCycles_CI(c, reg, shift)` adds twice and ignores the register (`ARMJIT_Compiler.cpp:2402-2415`,
used only by ARM7 long multiplies), and `Comp_AddCycles_C(true)` folds a not-taken path's cycles into the
block (PERF.md "melonDS's A64 quirks").

### 1.4 Exits (the part that is left)

**ExitCheck / ExitCheckPC** (`Gen_ExitStubs`, `checks` lambda `ARMJIT_Compiler.cpp:1311-1329`), per
execution, counting MOVP2R as 3 on the device's 48-bit addresses:

| instruction | count |
|---|---|
| LDR w0, StopExecution | 1 load |
| CBNZ w0 (stop way) | 1 |
| MOVP2R x16, &ARM9Timestamp | 3 |
| LDP x17, x0, [x16] (Timestamp **and** Target) | 1 load (16 B) |
| add x17, x17, w28 sxtw | 1 |
| STR x17 → Timestamp | 1 store |
| movz w28, 0 | 1 |
| cmp x17, x0; b.hs (late way) | 2 |
| c=1: STR RCPSR → CPSR | 1 store |
| RET | 1 |

= **10-11 instructions, 4 CPU/NDS-state accesses** (StopExecution, the Timestamp/Target pair, Timestamp
store, CPSR store). ExitCheckPC adds `ldr w0,[x30,4]; str w0,R15` (+1 load +1 store); ExitCheckF/PCF
(patch 0042 `jit.flagstub`) run FlushFlags' three first (MRS/AND/ORR) in the stub instead of the block.
STOPMASK (0341) adds 5 on the stop way and continues past a masked IRQ; the late way may call
SliceChain9 (0030, `callChain` ≈ 8 + a stack pair) and continue the chain; REGIONSTUB (0342) does the
region step for DynExit's outside way.

**Self loop inline** (`Comp_ExitTo`, selfLoop path `ARMJIT_Compiler.cpp:1182-1213`): LDR+CBNZ (2) +
MOVP2R x16 (3; none in LoopMode — LoopTsReg) + LDP (1) + add (1) + STR Timestamp (1) + movz w28 (1) +
TBZ/CMP+B (1, signed check in LoopMode keeps NZCV) + STR CPSR (c, skipped by ExitLazyLoop) + B slot (1)
= **9-11 round the loop**; the way out adds flagsOut (3) + MOVI2R/STR R15 (3) + B RetLoop (1).

**DYNCACHE** (in-block part of a return whose site cached its target): movz+movk w1 (key, 0344), cmp w4,
b.ne, bl ExitCheck, b slot = **6** + ExitCheck's 10-11. DYN2 (0343) learns a second target on the far way.

**DynExit/DynExitA** (`ARMJIT_Compiler.cpp:1472-1606`): the checks (10-11) + CPSR store + R15/T-bit
extract (2-3) + lookup-range LDP+SUB+CMP+B.hs (4) + `FastBlockLookup` pointer load + index + entry load
(3) + key cmp + b.ne + code-base literal load + ADD + BR ≈ **24-26, ~6 loads + 2 stores**.

**RetLoop → ARM_Ret** (PINREGS `300f`): RetStub = 3 STP (pinned) + ldr x16 + br x16 ≈ 5-6 (3 stores);
`ARM_Ret` (`ARMJIT_Linkage.S:76-86`) = STR Cycles + STR CPSR + 6 LDP + RET = 9 (2 CPU stores, 12 host
loads). A full return to the loop ≈ **15 host instructions, ~7 memory accesses**; SliceChain9 (0030)
turns ~2.8k/frame of the late ways around without it.

**Per-block end** (`CompileBlock` `ARMJIT_Compiler.cpp:2287-2324`): RegCache.Flush (STR per dirty
non-pinned reg), one `ADD w28, w28, #ConstantCycles`, then Comp_Exit per way.

### 1.5 What the patches already removed (so proposals below must not re-claim it)

- **Block linking (0001)**: the exit itself does the loop's between-blocks work; constant targets have a
  linked slot (`Link`/`UnlinkBlock`, `ARMJIT_Compiler.cpp:1885-1950`).
- **Host flags (0002) + LAZYFLAGS + KEEPFLAGS**: conditions branch on NZCV (1 instr, 4.2→1 cycles);
  multi-flag writes are MRS/AND/ORR (3) not 4 cset/bfi (8.4); pending flags cross instructions inside a
  block; faulted fastmem calls preserve NZCV.
- **0007's parts** (each `MELONDS_JIT_NO<name>` off alone): CONDEXIT, EXITSTUB, EXITPC (R15 stored by
  the stub from its literal), SELFLOOP, LOOPREGS, KEEPFLAGS, LAZYFLAGS, FOLDEXIT, DEAD, FASTENTRY,
  DYNADDR, DYNCACHE, MEMADDR, CODESTORES.
- **0040** `jit.entry_x26` (no entry prologue), **0041** `jit.dyncold` (miss ways in the far region),
  **0042** `jit.flagstub` (flags moved into the stub; on by default since 2026-12-19).
- **0030** `jit.slice_chain`: late exits continue the chain when the loop would only keep time
  (~2.8k/frame on HeartGold's grass, PERF.md P3).
- **0341-0346** `jit.exits`: masked-IRQ stops continue inline (1.25k of HG's 1.75k stops), region steps
  in the stub (0.59k), second DYNCACHE target, keys in movz/movk, conditional indirect exits are
  DYNCACHE (HG "other dynamic" 632→0), ARM9 restoreCPSR jumps and TriggerIRQ through inlined functions.
- **0361**: the not-taken exit of a followed-taken conditional branch stores R15 (its loops go round
  inline; ~20% of HG's ARM9 block entries).
- **0381-0385**: LOOPREGS relink fix (0381), loops with followed branches / single LDM-STM (0382),
  multi-register block transfers (0384), RegionCodeCycles stored once per LoopMode block (0385);
  measured on device: LoopMode +2.3%, 0385 +1.3% more (PERF.md J5).

### 1.6 The measured whole

- HeartGold's grass: ~28.9k ARM9 block entries/frame, ~7.5 guest instructions each; by exit kind: 41%
  loop back into themselves, 52.7% dynamic (bx lr / pop {pc} / ldr pc / blx reg), 4.4% the
  32-instruction limit, 1.0% static branch not followed, 1.2% IRQ pending at compile (PERF.md J4).
  J3: 19.5k linked exits, 0.7k self loops, 11.8k indirect (BX 7.9k, POP/LDM 3.4k, LDR 0.4k), 0.42k
  restoreCPSR, 0.63k other dynamic, 4.9k→3.3k returns to the loop, DYNCACHE 8.4k hits/3.2k misses.
- MKDS race start: JIT code 1.54M of the thread's 13.27M host instructions a frame (11.6%), IPC ~0.2 in
  JIT code vs 0.49 thread average — the JIT code's cost is stalls/fetch, not instruction count (mk3jit).
  ~18k exit checks/frame; the shared stubs (ExitCheck 163k+37k, JumpTo 140k, DynExit 59k+10k, patched
  calls' save/restore 60k) are a third of it; the dynamic mix: ALU 30%, constants 13% (the exit check's
  3 MOV/MOVK at ~18k/frame), CPU-state loads/stores 15%, flags 7%, cycles 5%, guest memory 4%.

---

## 2. What is left, ranked

### 2.1 A cycle budget in a register across blocks (PERF.md item 1) — the big one

**Not done in this tree.** RCycles/w28 is per-block only: every exit reloads Timestamp and Target from
memory (the `checks` lambda above). The nearest things present: LOOPREGS' LoopTsReg (one register, one
self-looping block) and SliceChain9 (continues a chain past the slice end but still materializes
Timestamp first). BananaJIT did exactly this design and it is parked, working, in
`bananads/jit/{bananajit.cpp,linkage.S}` — worth copying as a design, not as code (GPL, ours, but it
plugs into a different compiler).

**Mechanism** (BananaJIT's, `jit/bananajit.cpp:413-460,1331-1370` and `jit/linkage.S`):
`w28` holds *elapsed-since-last-sync minus budget-remaining*, i.e. negative while the slice runs. The
exit check becomes **`adds w28, w28, #cycles` (already emitted today as the cycles' ADD) + `tbnz w28,
#31, late`** — 2 instructions, 0 memory accesses, replacing the 10-11-instruction, 4-access check of
1.4. The contract that keeps it exact:

1. `ARM_Dispatch` computes the budget once per return to the loop: `B0 = Target - Timestamp` (one LDP +
   SUB) into its stack frame slot; `w28 = Cycles - B0`; if StopExecution, force (`B0 += w28, w28 = 0`)
   — BananaJIT linkage.S lines 45-57 are the template.
2. `ARM_Ret` stores `Cycles = w28 + B0` (2 instructions instead of today's blind store) so every reader
   of `Cycles` stays exact: `ExecuteJITInline`'s `timestamp += cpu.Cycles` (`NDS.cpp:1566`),
   `SliceChainStep` (reads `ARM9Timestamp`; the stub must materialize Timestamp before calling
   SliceChain9 — 3-4 instructions on that path, ~2.8k/frame), savestates (`ARM::DoSavestate`,
   `ARM.cpp:227`, between frames), run-ahead snapshots (same).
3. Before every C call from JIT code: sync (`Timestamp += w28 + B0; B0 = -w28`), after it: refresh
   (`B0 = Target - Timestamp; w28 -= B0`) **and sample StopExecution, forcing if set**
   (BananaJIT's `EmitSync`/`EmitBudget`, `bananajit.cpp:1337-1360`; its `GenMemStub` shows the whole
   call-out wrapper). ~10 instructions each way, on paths that already cost a call.
4. `StopExecution` (= Halted|IRQ|IdleLoop bytes, `ARM.h:159-168`) sampled at dispatch and after every
   call. Who can set it while the CPU runs linked code: only the compiled idle-branch store
   (`Comp_BranchSpecialBehaviour`, `MOVI2R w0,1; STRB IdleLoop`, `ARMJIT_Compiler.cpp:906-910`).
   Everything else writes it from the loop or from C: `TriggerIRQ`/`TriggerIRQJIT` (`ARM.cpp:347-361`,
   loop only), `UpdateIRQ` (`NDS.cpp:2240-2250`, reached through the JIT's own slow/direct IO calls —
   covered by rule 3), GPU3D's `SetIRQ` (`GPU3D.cpp:2403`, runs in `GPU3D::Run`, between the CPUs'
   turns), savestates/resets (between frames). So blocks that contain an idle branch keep one cheap
   check (`ldr`/`tbnz` on the IdleLoop byte, 2 instructions); everything else drops it. This argument
   (writers enumerated) is what makes the scheme exact rather than approximate.

**Functions touched**: `ARMJIT_Linkage.S` (dispatch, ARM_Ret), `Gen_ExitStubs` (all four stub variants
lose `checks`), `Comp_ExitTo` (self-loop inline check), `Comp_StatInc` counters untouched, the
call-out wrappers (PatchedLoad/StoreFuncs `ARMJIT_Compiler.cpp:544-645`, static-address call sites
`ARMJIT_LoadStore.cpp:249-350`, `Comp_MemAccessBlock`'s slow call, `A_Comp_MCRNop`'s far path,
`JumpToTrampoline`, interpreter fallbacks `ARMJIT_Compiler.cpp:2125-2133,2262-2267`), `SliceChainStep`
input, and a `SyncTime`/`RefreshBudget` pair of stubs per CPU. `Gen_JumpTo9/7`'s `ADD RCycles` and the
folded `ConstantCycles` stay as they are.

**What can go wrong**: the HeartGold class of bug — state in registers that a relinked/restored path
does not re-derive. Here the budget lives in ARM_Dispatch's *stack frame*, which only exists on the
loop's way in, so every restore/relink goes through a real dispatch: the 0381 failure mode (a restored
LoopMode block re-linked to its entry, which reloaded stale register copies) cannot repeat, but the
review point is the same: every path into generated code that is not ARM_Dispatch (linked slot, DynExit,
self loop, fault-handler restore via `ARM_RestoreContext`... which this scheme must also keep out of —
a fault resumes *inside* a block, where w28/B0 are still valid: the patched call wrapper syncs first, so
the fault path is safe as long as patch functions keep rule 3).

**Gain, with the arithmetic**: HG grass: ~19.5k linked + 0.7k self-loop + ~11.6k indirect exits all run
the 10-11-instruction check ≈ 32k × ~9 removed ≈ **290k host instructions/frame**; MKDS race: 18k exit
checks + 11.6k DYNCACHE/DynExit checks × 9 ≈ 200-260k of the JIT code's 1.54M ≈ **-13-19% of JIT-code
instructions** (PERF.md's own estimate: -15 to 20%). Because the removed instructions include the 3-4
data accesses per check (18k×4 ≈ 70k fewer loads/stores of NDS state — likely the stalls at IPC 0.2),
the thread-level gain should be at the instruction-proportional share or better: JIT code is 29-30% of
the thread ⇒ **~3-6% of the emulation thread (~0.2-0.4 ms)**, plus a smaller far region and less L1I
pressure. Exact by construction if the writer enumeration above holds; verify with the checks in §5.

**Risk**: the largest single change to the exit protocol; every exit path (5 stub variants × 2 CPUs,
self loops, DYNCACHE both targets, SliceChain, faults) must move at once. Behind a toggle
(`jit.budget=on|off`, default off), in-run A/B like 0349's.

### 2.2 Guest registers resident across linked blocks, then loops over several blocks (PERF.md item 2)

**Partly done.** PINREGS (0300, `jit.pinregs=300f` BananaDS default) pins 6 registers in w19-w24.
Measured on device: `200f` +2.5%, `300f` +3.0% (PERF.md J1). The boundary traffic left: ~1.5 register
accesses per entry (5.2 per entry × 28% not covered) plus exit stores of dirty non-pinned registers.

**Full residency (all 15)**: needs homes w19-w25 (7 callee-saved, free of cost) + w8-w15 (8
caller-saved). The caller-saved homes are the problem only where C calls actually clobber them — and
much less than assumed in J1:
- `PatchedLoad/StoreFuncs` (faulted fastmem calls) already `ABI_PushRegisters` w8-w15 *inside the
  callee* (`patchSaved`, `ARMJIT_Compiler.cpp:544-597`): homes there survive for free.
- `Gen_JumpTo9/7` touch only w0-w3 + RCPSR/RCycles: free.
- What remains: static-address direct calls (`GetFuncForAddr` path, `PushRegs` around them,
  `ARMJIT_LoadStore.cpp:251`), `SlowBlockTransfer9`, interpreter fallbacks, `JumpToTrampoline`,
  `UpdateModeTrampoline`, `ReadBanked/WriteBanked` (w1-w5 args). MKDS: ~1.8k GX STRs + ~10k other
  slow calls/frame; a per-call *clobber mask* (known per callee: e.g. the GX read/write funcs take
  (addr,val) in w0/w1) keeps pushes only where needed. BananaJIT's `CallHigh` shows the generic form
  (save x9-x15 round the call, `bananajit.cpp:812,835-837`).
- A "second entry for registers loaded" already exists as the mechanism: `EntrySkip[Num]` is exactly
  that (entry prologue loads pins; linked entries skip it). Extending = the prologue grows to ~8 LDP
  (~32 B per block, prologue only).

**Readers/writers that a resident scheme must sync with** (all found by grep; each already has a hook
or needs one):
- `R[]`: interpreter fallbacks (`InterpretARM`/`InterpretTHUMB`/`A_BLX_IMM` — `Comp_PinnedSync(true)`
  round the call, generalize to all 15), `UpdateModeTrampoline` (`UpdateModeInl` swaps R[13,14] and
  R[8-14] with the banks, `ARM.cpp:527-604`), `JumpToTrampoline` (restoreCPSR jumps; PushRegs/PopRegs
  already store the hi regs), `ReadBanked`/`WriteBanked` (banks only — but after an FIQ/IRQ swap the
  homes for r8-r14 are stale and must be reloaded: happens inside the trampolines' PopRegs),
  `A_Comp_MCRNop`'s far path (store loop includes `PinnedRegs`, `ARMJIT_Compiler.cpp:166,178` — extend),
  `TriggerIRQJIT` (writes R[14]; runs from the loop, after ARM_Ret — safe), savestates and run-ahead
  (between frames), `NocashPrint`'s register dump (log only). Checked clean today: `SlowRead/Write9/7`,
  `SlowBlockTransfer` (stack buffer), `SliceChain9`, IRQ/halt handling (PERF.md J1's audit — re-audit
  with the bigger mask, especially `NDS::ARM9Write*` paths reached through `SlowWrite9Full`).
- `CPSR`: unchanged by residency (RCPSR stays; the c=0/c=1 stub split already tracks CPSRDirty).
- `Cycles`/`Timestamp`/`Target`: unchanged by residency; see 2.1 for their reader list.
- The banks `R_FIQ[]..R_UND[]`: only ReadBanked/WriteBanked and exceptions touch them; no generated
  code keeps them.

**Multi-block loops (the -5% of JIT code part)**: LOOPREGS today requires one block whose last
instruction branches to its own start (`LoopBlockWhy`, `ARMJIT_Compiler.cpp:1653-1723`). LZ-decompress /
sprite-sort loops span 2-3 blocks. Mechanism: mark a chain of linked blocks as a loop body (the back
edge is where the budget/target check already sits), keep the body's registers live across the links,
store them on every way out of the body. The 0381 lesson applies directly: a restored block's incoming
links must target the body entry, not the register-loading entry — `LinkSlot.loopStart/loopBody`
(`ARMJIT_Compiler.cpp:1245-1251`, `Link` `:1918-1919`) is the pattern to extend, and
`MELONDS_JIT_LOOPRELINKOLD=1` remains the way to demo the failure.

**Gain**: HG grass boundary traffic after `300f`: ~29k entries × ~1.5 + exit stores ≈ 60-80k register
loads/stores/frame; full residency removes most of the loads and the dirty-register exit stores of
non-loop blocks ≈ 60-90k instructions/frame ≈ -5-8% of JIT-code instructions (matches PERF.md's -6-8%);
thread-level **~1.5-3%**, more with multi-block loops (-5% of JIT code more, PERF's estimate; the two
compound because loop blocks stop paying PrepareExit entirely). Net can go negative if calls pay ~16
instructions each uncapped — the clobber-mask work is what decides it. Needs a check (register-audit)
but exact by construction once audited.

### 2.3 Cheap intermediate: hoist the Timestamp address into w25 (new, not in PERF.md)

The `checks` lambda's `MOVP2R x16, &ARM9Timestamp` (3 instructions) runs at every exit check — ~31k
executions/frame on HG (19.5k linked + 11.8k DYNCACHE/DynExit checks). w25 is free with `300f` (pins
stop at w24), callee-saved, and dispatch already saves/restores it. `ARM_Dispatch` sets w25 once per
turn per CPU (2 CPUs: two literals); `RetStub`/`ARM_Ret` preserve it; LoopMode already proves the
pattern (`LoopTsReg`, `ARMJIT_Compiler.cpp:2019-2027`). Exact by construction (the address is constant
per CPU). Saves ~2 instructions × 31k ≈ **60k instructions/frame ≈ -4% of JIT-code instructions ≈
~1% of the thread**, and it is the natural stepping stone to 2.1 (w25 becomes the budget's companion
slot holder). A day of work, no protocol change.

---

## 3. The other costs of the JIT area

### 3.1 Block lookup and dispatch per return to the loop

- Lookup (`ExecuteJITInline` `NDS.cpp:1479-1513`): instrAddr compute (1) + range check (1-2) + u64 entry
  load (1) + compare (1-2) + rxBase add (1-2) ≈ 6-7 instructions; prefetch at the slice end (0120) took
  the miss cost out (was 2.3% of the thread, now ~+0.5-1% won, PERF.md P3).
- `ARM_Dispatch`: 14 instructions + 12 host stores (§1.2). After 0341/0342 HG returns to the loop
  3.3k/frame (ARM9) + 1.01k (ARM7) → ~150k instructions/frame for lookup+dispatch+ARM_Ret ≈ ~1% of the
  thread. 2.1 reduces ARM_Ret's work; the rest is already close to minimal.
- `JitStubRegion` (0342) handles DynExit's outside-region case (0.59k → in-stub).

### 3.2 Interpreter fallbacks that still run

Which instructions have **no compiler** (A_Comp/T_Comp NULL, `ARMJIT_Compiler.cpp:825-857,893-897`):
SWP/SWPB, QADD/QSUB/QDADD/QDSUB, LDRD/STRD, MRC, SVC, UNK; Thumb UNK/SVC; plus conditional ARM MCRs in
user mode (0086's far path) and the LDM/STM forms LoopBlock refuses outside LoopMode (user-bank `^`,
PC in list). Correction to the task's premise: **MRS/MSR are compiled** (`A_Comp_MRS`/`A_Comp_MSR`,
`ARMJIT_Compiler.cpp:107-267`) — the banked (SPSR) forms call the ReadBanked/WriteBanked stubs, and MSR
with the control mask calls `UpdateModeTrampoline`; coprocessor *writes* that CP15 ignores are compiled
by 0086 (~1,000/frame on MKDS: -74k instructions, PERF.md). Frequency: MKDS race start's ~1,000 MCRs
were the big one and are gone; what remains measured: nothing named per-game except the GX port STRs
(~1,830/frame through patched memory stubs, mk3jit — those are fastmem faults made permanent, §3.5).
Cheap win if wanted: compile LDRD/STRD as two-word fastmem (they are `NULL` only because nobody wrote
them; the x64 JIT also skips them) — rare in game code, skip.

### 3.3 Compiling during play

MKDS race start: ~4.5 new blocks/frame, ~214k host instructions/frame of compile (mk3jit); the device
profile's "JIT compiler" area is 1.2% of the thread; 0088 (`jit.fastclz`) already removed ~38k of it.
**The compile cannot move wholesale to another thread**: `CompileBlock`'s walk *runs each instruction
through the interpreter* (`ARMJIT.cpp:1311-1333`: R[15]/CurInstr/CodeCycles set, then
`InterpretARM[kind](cpu)`), so the walk **is the block's first execution** — it charges real cycles,
updates the ARM9 ICache model (`CodeRead32` → `ICacheLookup`, RNGSeed) and performs the instructions'
memory side effects; after the walk `Execute`'s loop continues at the block's end (the compiled block
is entered from its second pass on). The walk must stay on the emulation thread. What *could* move to a
worker: the emitter half (`CompileBlock` in `ARMJIT_Compiler.cpp:1963-2336`: RegCache.Prepare, the
comp functions, MOVI2R/IsImmLogical work) given the decoded `instrs[]` — feasible (the emit results are
entered later only), but the shared state it touches (`LoadStorePatches`, `LinkSlots`, the near/far
code regions, `FlushIcacheSection`) is also touched by the fault handler (`RewriteMemAccess`) and by
`Link` on the emulation thread, so it needs per-thread allocation or locks; gain bounded by ~0.5-1% of
the thread (the compile share minus the walk). Cheaper first: a `perf record`/qemu per-function split
of the ~47k instructions/block (walk vs emitter vs bookkeeping: XXH3 hash, `unordered_map`
`LoadStorePatches`/`LinkSlots` inserts, `new JitBlock`, `FlushIcache`) — the split is not known, and
the biggest term is unknown; `Compiler::Reset` during play (0.7% in the old profile; `ResetBlockCache`
when the 32 MB near slice fills, `ARMJIT_Compiler.cpp:1965-1974`; MK's 14.4k blocks are 4.4 MB so
steady play should not fill it — confirm with `jit.stats`' `JS_Resets` counter before doing anything).

### 3.4 The ARM7

- Its JIT code on MKDS race start: ExitCheck 37k + DynExit 10k of the 1.54M JIT-code instructions
  (mk3jit); returns to the loop 1.01k/frame after 0341/0342 (J3); busy-ARM7 turn ~16 loop + 22 dispatch
  instructions (qemu, cpubench busy ARM7). The sound driver keeps its state in ARM7 WRAM: 0072
  (`jit.wram7fast`) routes ~3.7k words/frame straight there (PERF.md mk2cpu). Patches touching the
  ARM7: 0072, `MELONDS_JIT_PINREGS7` (0300's second mask, else the ARM9's), `Gen_JumpTo7`
  (CodeRegion/CodeCycles 64-bit store, `ARMJIT_Branch.cpp:137-150`), and all shared stubs.
- Nothing ARM7-specific is left in PERF.md's list. Two small exact ideas: (a) a **SliceChain7** mirroring
  0030 — the ARM7's late ways still return through the loop (~1.01k/frame × ~45 instructions ≈ 45k
  ≈ 0.3-0.7% of the thread; the ARM7's timers run every slice, so the chain's "no timer due" check does
  the gating); (b) its `Gen_JumpTo7` stores CodeRegion/CodeCycles per jump — already folded into one
  64-bit store by 0007's CODESTORES.
- The ARM7's JIT code share is small enough that budget+residency (which cover it too, both masks) are
  the ARM7 work; nothing ARM7-only is worth a project.

### 3.5 `ARMJIT_Memory`'s fault/patch path (a fastmem access that faults once is a call for good)

Mechanism: fastmem maps RAM pages; a 16 KB page holding any compiled-code granule is mapped read-only
(`MapAtAddress` → `memstate_MappedProtected`, `ARMJIT_Memory.cpp:637-780`), so a *store* through it
faults; `FaultHandler` (`ARMJIT_Memory.cpp:832-853`) calls `RewriteMemAccess`
(`ARMJIT_LoadStore.cpp:36-68`) which `BL`s the per-access-kind PatchedLoad/StoreFunc — permanently, or
until `ResetBlockCache` clears `LoadStorePatches` (`Compiler::Reset`, `ARMJIT_Compiler.cpp:2343`).
Who faults in practice: writes into pages holding code — overlay loading/decompression into main RAM
code pages (rare, a few sites), writes into ITCM code pages, VRAM only if code executes from VRAM.
Pokémon White: writes BG/OBJ tiles to VRAM every frame, but VRAM holds no code there, so those stay
inline; its stack is DTCM (mapped RW by patch 0014's whole-DTCM mapping, `ARMJIT_Memory.cpp`'s DTCM
case). The LDM/STM sites that faulted become `SlowBlockTransfer9` calls for good — HeartGold runs
~243 LDM + 122 STM/frame that way (PERF.md P3) and 0121 (`jit.ldm_mainram`) already made the main-RAM
body cheap; 0122 handles divider/sqrt STMs. **Measure, don't guess**: `MELONDS_IOSTATS=n` (patch 0005)
prints the slow accesses by address per frame; `jit.stats` gives the counts. If Pokémon White shows hot
permanent calls, the exact fix is re-inlining a patched site when its page becomes writable again
(`InvalidateByAddr` already flips protection back when a range's `Code` goes to 0,
`ARMJIT.cpp:1713-1717`; keep patched sites per page and restore the LDR/STR words + icache flush — the
original instruction words are recoverable from `LoadStorePatch`'s data). Not proposed unconditionally;
gain unknown until counted.

---

## 4. Ideas beyond PERF.md's list

1. **Timestamp address in w25** — §2.3. Exact by construction. ~1% of the thread, trivial risk.
2. **Budget across blocks** — §2.1. Exact with the writer-enumeration contract. 3-6% of the thread.
3. **Full register residency + multi-block loops** — §2.2. Exact after audit; 1.5-5%.
4. **Traces/superblocks**: J4 already closed the general case (only ~5% of entries cross a boundary a
   superblock could join; ≤0.3-0.5%; and the Target check cannot move). What linking + budget + residency
   leave at an exit is: DYNCACHE compare + `b` — nothing structural left to merge. Not pursued.
5. **The 32-instruction block limit**: raising `MaxBlockSize` (clamp 1..32, `ARMJIT.cpp:1089`) moves
   where the Target check happens → timing changes; an exact variant keeps a check at every old boundary,
   which is what linking already gives. J4: 4.4% of entries end at the limit. Dead end.
6. **Thumb IT blocks**: do not exist on ARMv4T/ARMv5T — N/A. Conditional ARM instructions are compiled
   with `CheckCondition` + FOLDEXIT already.
7. **Flags in NZCV across linked blocks**: flagstub (0042) already runs the same three instructions in
   the stub, so the instruction count is identical; keeping NZCV live across blocks would need a second
   prologue state (flags-pending at entry) and complicate every `CheckCondition` — code-size win only.
   Not worth it.
8. **A larger return-address cache**: DYNCACHE is a per-site 1-2 target cache (8.4k hits vs 3.2k misses
   + 2.0k DynExitA lookups/frame on HG). A third target or a 2-way per site costs bytes in the hot way
   for ~5k/frame of misses; the budget work makes each miss cheaper anyway. Marginal; only if the
   budget lands and misses still show in the profile.
9. **Huge pages (0085), region pair/trio (0071/0087), lookup prefetch (0120), MCR nops (0086), fast CLZ
   (0088)**: all landed and on by default; expected gains are in PERF.md (+0.3-1.5% iTLB, +0.2-0.4%
   regions, +0.5-1% prefetch, +0.3-0.5% MCR, +0.1-0.3% CLZ). Verify each on the device with its named
   counter (`prof.pmu`'s iTLB line; `[jit] code memory ... on huge pages`), don't redo.
10. **Re-inlining faulted fastmem sites** — §3.5, conditional on the Pokémon White count.
11. **SliceChain7** — §3.4(a). Exact (same checks), ~0.3-0.7%.
12. **Compile-split to a worker thread** — §3.3, bounded ~0.5-1%, medium risk (shared maps). Only after
    the per-function split shows the emitter is most of it.

Honest total: budget + residency + w25 + SliceChain7 + compile work ≈ **6-11% of the emulation thread
(0.4-0.7 ms)**. The JIT cannot alone deliver the ~1 ms the goal needs; the rest must come from the
render/2D/scheduler areas.

---

## 5. How to check exactness here, without a device

- **Differential runs** (`tools/difftest.cpp`): `bananads-difftest --every --regs --timing --frames 300`
  toggle-off vs toggle-on (JIT vs JIT), on: `tests/cpubench` Thumb, ARM and busy ARM7 (the busy ARM7
  exercises CPU interleaving), `tests/membench` (IO stores, stores into a code page), `tests/iorom`,
  `tests/ipcrom` (IPC timing), `tests/jitloops` (IRQ-driven wait loops, mid-loop exits, IntrWait:
  the exit-protocol's masked-IRQ and idle-loop paths), `tests/cp15nop`. `--timing` hashes the geometry
  engine's timing state incl. the ARM9 timestamp — the check that catches a slice ending one block late
  (a budget bug's signature); `--regs` catches register residency bugs; `--fresh-save` for MK-style
  saves-during-run.
- **Result-block ROMs**: the ARMv5TE differential ROMs vs `tools/check_results.py`; `--region
  0x02300000:0x4000` for computed-and-stop ROMs (timing drift makes running games differ, so use stop
  ROMs for register/flag exactness).
- **Audio**: `tools/dmasnd` dump byte-for-byte; on-panel tap test (the 60+ s panel gate used by J1/J3/J5).
- **Pictures**: the 17-ROM suite every 50 frames to 300 (PERF.md's `evidence/jit/exact-suite.sh`
  pattern), soft and Gengis, `render.2d_thread` off and on.
- **Savestates**: full savestate at two mid-run points byte-identical to the base build's (0086's
  pattern: `a57737e0...`-style hashes); savestate *reload* mid-run then continue, compared against the
  uninterrupted run — this is the restore/relink path, i.e. the 0381 class, so for any exit-protocol or
  residency change it is mandatory.
- **Sabotage discipline**: every instruction the change removes must be proven live by a sabotage run
  that fails somewhere. 0042's lesson stands: ExitCheckPCF's flag sabotages were *not* caught in the MK
  scene (flags dead at those 7,271 exits) — before changing the exit protocol, add a test whose flags
  live across an exit that follows a non-branch instruction; for the budget, a test whose slice end
  timing is observable (a divider started just before the slice end: `tests/cpubench`'s divider section
  plus `--timing`).
- **Counters for the A/B on device**: `jit.stats` (JS_ExitCheck*/JS_DynExit*/JS_SelfLoop*/JS_Chain*),
  `MELONDS_JIT_EXITSTATS=1` (J3 per-kind exit counts), `MELONDS_JIT_PERFMAP=1` + the census scripts for
  block bytes, `prof.pmu` for L1I/iTLB (the mechanism check: the JIT code is fetch-bound, IPC ~0.2),
  in-run A/B flip + JIT reset every 240 frames, `tools/device/quick.sh` (42-frame rtc.fixed compare),
  `tools/device/hgquick.sh` for fps.
- A change to the **exit protocol specifically** must additionally pass: jitloops with `--every` from
  frame 1 (IdleLoop paths), cpubench busy ARM7 (`--timing`, the ARM7's turn interleaving), the masked-IRQ
  path (HG's 1.25k/frame: any game with the IRQ handler's pre-acknowledge exits — jitloops' irqmask
  section covers it), and the fault path (membench's code-page store: the patched call must still sync
  the time/refresh the budget, §2.1 rule 3).

## 6. Dead ends (not to be proposed twice)

- **Inlining exit checks into every block** (0001's first version): -1% instructions, +22% L1I refills,
  +43% iTLB walks, slower (PERF.md patch 1). Shared stubs stay.
- **Superblocks that move the Target check**: not exact unless a check stays at every old boundary, and
  only ~5% of entries cross a joinable boundary (J4): ≤0.3-0.5%. Done with.
- **Continuing from ARM_Ret without returning to the loop** (the "busy ARM7's turn" idea): tried, exact,
  +144k instructions with a busy ARM7 (PERF.md third session item 5). Dropped.
- **`core.gx_notdue`** (skipping GPU3D::Run calls with nothing due): R3 measured ~16/frame, in-run A/B
  within noise. Dropped.
- **qemu instruction counts as the device proxy for JIT-code changes**: 0007 cut ~40% of JIT-code
  instructions on cpubench and showed nothing on HeartGold — the JIT code runs at IPC ~0.25 (fetch
  bound). Use counts to rank work, decide only with the device profile.
- **BananaJIT as a replacement compiler**: parked at 44 vs melonDS-JIT's 48 fps in its scene; its gap
  was instruction fetch (41% more L1I refills, 90% more iTLB walks). Its *designs* — the countdown cycle
  budget (`bananajit.cpp:413-460`), resident registers (`:314-347`), the call-out sync/refresh wrappers
  (`:1331-1425`) — are the reference implementations for §2.1/2.2, not a thing to resurrect wholesale.
- **Raising `MaxBlockSize`**: moves Target checks = timing change; exact variant degenerates to what
  linking already does (see §4.5).
- **The GX FIFO ring buffer** (geometry area): exact with savestate conversion but more instructions
  (PERF.md fourth session). Geometry agents' problem anyway.
- **Comp_AddCycles_CI(c,reg,shift)'s double-add / Comp_AddCycles_C(true)'s folding**: upstream quirks
  that are the timing; "fixing" them changes emulated timing. Leave.
