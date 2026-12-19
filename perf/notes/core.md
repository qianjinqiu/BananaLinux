# The emulation thread outside the JIT's generated code (scheduler, geometry, SPU, DMA, per-line 2D work, cart, Wi-Fi, BananaDS's own per-frame work) — Pokémon White, 4x, fast-forward 3x

Round: analysis only. Everything below is from `E:\bananaos\.ref\melonDS-perf\src\` (melonDS + 75 patches) and
`E:\bananaos\.ref\bds-perf\bananads\` (frontend), plus the measured numbers in `docs/PERF.md`. Each count is marked
**(code)** = derived from the code and its constants, **(measured)** = PERF.md's own device/qemu numbers on
HeartGold/Mario Kart DS, **(assumed)** = borrowed from those games for Pokémon White, **(device: X)** = only the
named counter/setting on the handheld can give it.

## 0. The frame budget

An emulated frame is 560,190 system cycles (NDS.cpp:1097), 263 lines of 2130 cycles (GPU.cpp:32). The user's
settings: `core.slice = auto` (`core.slice_idle = 512`, `core.slice_hold = 4096`), `core.arm9_mhz = 133`
(`ARM9ClockShift = 2`, so the ARM9 gets 2 ARM9-cycles per system cycle; emu.cpp:584-607), `core.card_fast = 3`
(NDSCart.cpp:825-850: ROM transfer delays >> 3), `wifi.dns = kaeru` + slirp (emu.cpp:149-165), no RetroAchievements
account, `mic.source = none`, no cheats, `kms.ff_draw = refresh` (~half the emulated frames at 70 emulated fps are
undrawn), `kms.fps = on`, `render.scale = 4`.

Device-profile shape to explain (BRIEF): **3D geometry 16-31%, scheduler (`NDS::RunFrame`) 7-10%, audio 4-8%,
slow memory ~7%, DMA 2-5% — flat, nothing over 5%**. The model below lands in those ranges.

For a 3D game like Pokémon White the workload assumption (until the device says otherwise): **1,000-2,000 polygons
and 4,000-10,000 GX FIFO entries a frame**, of which the GX FIFO DMA carries most (Mario Kart DS's race start:
~31,700 DMA words vs ~2,076 CPU STRs, PERF.md "mk2geom"; HeartGold's map: 5,046 DMA words + 3,537 STRs for ~7,200
entries). Against that, the reference points used below:

| Scene (PERF.md) | FIFO entries | polygons | vertices | normals | Run calls | thread instructions/frame |
|---|---|---|---|---|---|---|
| MK race start (mk2geom/mk3geom) | ~27,400-28,900 | ~1,330 | ~8,100 | ~4,600 | ~2,180 | 12.7-13.6 M |
| HeartGold grass (P5) | ~7,200 | 568 (461 clipped away) | 2,148 | — | ~1,280 | ~12 M (P3) |

Pokémon White at 4k-10k entries sits between them.

## 1. Per-frame cost model of the emulation thread

Table: item × count/frame × instructions per one run = share of a ~12-13 M instruction frame. "Instr" counts are
qemu instruction counts from PERF.md's sessions on the same code, or code-derived estimates (flagged).

### 1.1 The scheduler and its slice loop

| Item | Count/frame | Instr each | Total | Share | Source |
|---|---|---|---|---|---|
| Slice ends returning to the C++ loop (`RunSlicesJIT` iteration) | 3,800 (HG grass) | ~60 (mk2: the frame loop ~60/slice) | ~230 k | 1.8-2% | (measured, HG; **device: same count for White** — P3's counters were in a debug build; today `jit.stats` or a `core.slice_stats` run approximates the iteration count from IPC/IPC-free share) |
| Slice ends continued inside the ARM9's block chain (`SliceChain9`, NDS.cpp:1867-1877) | 2,820 (HG) | ~60 ("the call it adds is ~60 instructions", PERF 0030) | ~170 k | ~1.3% | (measured) |
| `NextTarget` per non-chained slice (FastSched: one load+compare+select, NDS.cpp:908-948; adaptive select at 942) | 3,800 | ~8 | ~30 k | 0.2% | (code) |
| HaltSkip steps (both CPUs halted, NDS.cpp:1656-1687) | 25.8% of the frame's time (HG) | ~25 per skipped span | ~10 k | <0.1% | (measured share; per-span count code) |
| Events fired (`RunEventsDue`, NDS.cpp:955-987) | ~1,900-2,200 total, = the rows below | ~75 each incl. handler and re-arm (mk2) | ~150 k | 1.2% | (measured per-event, mk2) |
| ARM9 turn (`ExecuteJITInline` → JIT code) | one per slice the ARM9 runs | (JIT area — other agent) | — | — | — |
| ARM7 turn (`runARM7Busy`, NDS.cpp:1607-1628) | HG's ARM7 wakes often (both halted only 25.8%); MK: the sound driver's turns | ~16 loop + ~22 dispatch per turn (PERF "What's left" 5); its JIT code excluded | ~130 k for the loop/dispatch alone | ~1% | (measured, cpubench busy ARM7; **device: `jit.stats`** dispatch counts per CPU) |
| `RunTimers` (fast_timers: only when `TimerNext` overflows, NDS.cpp:1729, 2517-2559) | only on timer overflows (events below don't include them in P3's list; MK's 1,900 events ≈ LCD+SPU+RTC+Div+Sqrt, so timer-overflow *events* are few; the per-slice check is 2 loads+cmp) | ~40-80 when a timer overflows (4 `RunTimer` calls + `TimerNextUpdate`) | ~30-60 k | 0.3-0.5% | (code; **device: perf function share of `RunTimers`/`HandleTimerOverflow`**) |

Note on `core.slice = auto` for *this* game: the slice is 64 cycles whenever the game touched IPC
(IPCSYNC/IPCFIFOCNT/SEND/RECV, WRAMCNT; hooks at NDS.h:604, 638, 667, 687, 691, 764; `SliceIPC` NDS.h:832-842)
within 4096 cycles. Pokémon games are IPC-heavy (PXI: sound commands, touch, mic through the ARM7). If White is
near IPC for more than ~60% of the frame, `auto` ≈ 64 and the slice-end count approaches the full 8,750
(560190/64), i.e. the first two rows above grow ~1.6x (+~0.9%). **(device: `core.slice_stats=300` prints the IPC
accesses/frame and the near-IPC share — PERF.md's own "Next" item.)**

### 1.2 The events

| Event | Count/frame | Where | Instr each | Total | Share | Source |
|---|---|---|---|---|---|---|
| LCD `StartScanline` | 263 | GPU.cpp:1226-1348 | ~55 incl. `ScheduleEvent` (mk2: StartScanline 29k/526) | ~15 k | 0.1% | (code: 263 events; per-event measured) |
| LCD `StartHBlank` | 263 | GPU.cpp:1150-1192 | ~100 base (flags, windows via `UpdateWindows`, `CheckDMAs`, IRQ, `ScheduleEvent`) + melonDS `UpdateRegistersPreDraw`/`PostDraw` ×2 units (GPU.cpp:1158-1159, 1182-1183; GPU2D.cpp:562-656, ~40-100 each when enabled) | ~60-80 k | 0.5-0.7% | (code) |
| — 2D job per line *on drawn frames* (`PrepareScanlineJob` + `PrepareSpritesJob` + `Submit`) | 383 jobs × ~½ the frames (ff_draw=refresh) | GPU_Banana.cpp:1305-1361, 1401-1468, 2079 | ~400-700 per line (two units' `Banana2DRegs::From` ~100 regs each, 6 VRAM-tracking `Unchanged` tests (GPU2D_Banana.cpp:2793-2862), the 3D line only when BG0 shows it (GPU_Banana.cpp:1427-1445), sprites; `Submit` ~10 after 2d_merge) | ~80-130 k | 0.7-1% | (code estimate; **device: prof.hz share of `PrepareScanlineJob`/`PrepareScanline`**) — **on undrawn frames this whole row is skipped** (GPU_Banana.cpp:1311-1312) |
| — melonDS's per-line 2D register side effects | 263 × 2 units, every frame incl. undrawn | GPU2D.cpp:562-656 | ~40-100 | ~30 k | 0.25% | (code; required for capture/mid-frame changes, not skippable exactly) |
| SPU `Mix` | 547 (`MixInterval` 1024, SPU.cpp:323, re-armed at 1372/1422/1446) | SPU.cpp:1224-1447 | ~1,000-2,000 (mk2: SPU ~1.1 M/547) | ~0.9-1.1 M | 7-8% | (code: 547; per-Mix measured) |
| RTC `ClockTimer` | 548 (RTC.cpp:513-523: delay = 33513982>>15 = 1022 (+error), 560190/1022.5 ≈ 548) | RTC.cpp:526-539 | ~20 handler + ~15 `ScheduleEvent` + ~40 walk share | ~40 k | 0.3% | (code: count; per-event code estimate) — *this is the "RTC event 548×/frame": the 32,768 Hz clock tick; it only increments `ClockCount` and tests two masks, once per second (every 32,768th tick) counting the time* |
| Divider (`Event_Div`) | 254 (HG) / 162 (MK) | NDS.cpp:2718-2726 | ~40-100 (the host 64-bit divide + `StartDiv`'s cancel/schedule; `jit.divblock` merges STM-driven starts) | ~20 k | 0.15-0.2% | (measured count; per-event code) |
| Square root (`Event_Sqrt`) | 288 (HG) / 85 (MK) | NDS.cpp:2766-2770 | ~30 | ~10 k | <0.1% | (measured count) |
| Wi-Fi `USTimer` | 0 when the game's RF is off; ~0.06 when powered on (one per 269 host ms, `kTimerInterval=8`, Wifi.cpp:323-333) | Wifi.cpp:1763-1907 | ~150-300 (counters, beacon compares; `MSTimer` every 8th, beacons on the same tick) | 0-5 k | ~0 | (code) |
| Cart ROM transfer (`Event_CartROMTransfer9`) | **(device: unknown — no counter; `MELONDS_IOSTATS` shows the data reads, not the events)** — a streaming game issues tens per frame; `core.card_fast = 3` only shortens the *delays* (NDSCart.cpp:825-850), not the count | NDSCart.cpp:820-900 | ~100-300 (the word-copies into the FIFO + IRQ) | unknown | 0-1% | (unknown) |
| SPI (`Event_SPITransfer`) | touch/breadcrumb traffic, a few per frame when the ARM7 reads the TSC | SPI.cpp:564 | ~100 | <10 k | <0.1% | (code) |
| Display FIFO (`Event_DisplayFIFO`) | 0 unless the game uses the main-memory display FIFO or FIFO DMA (GPU.cpp:1144, 1268-1269) | GPU.cpp:1101-1134 | — | ~0 for White (assumed) | 0 | (code condition; **device: check `GPU::RunFIFO` via a counter or GXSTAT**... actually check `DispCnt >> 16 == 3` / capture source B) |

### 1.3 The geometry engine (GPU3D) — details in §3

| Item | Count/frame | Instr each | Total | Share | Source |
|---|---|---|---|---|---|
| `GPU3D::Run` call overhead (setup, rings, the deferred DMA/IRQ checks, `FinishWork`'s GXSTAT bits, GPU3D.cpp:3307-3358, 3107-3119) | ~1,000-1,800 (HG 1,280; MK 2,180 — the stream is CPU-paced: one call per slice end while busy) | ~90 after 0050 (mk2/mk3) | ~90-160 k | 0.8-1.2% | (measured) |
| FIFO entry: loop mechanics + dispatch + cycle bookkeeping (0080/0081 on) | 4,000-10,000 (assumed) | ~45-60 + the command's work (mk3geom: ~26+11+14) | ~200-600 k | 1.7-4.5% | (measured per-entry; count assumed) |
| Vertex (`SubmitVertexBody` incl. NEON transform, GPU3D.cpp:1908-2012) | ~1.5-4,000 (MK ratio: ~28% of entries) | ~95 (mk2geom) | ~150-380 k | 1.2-3% | (measured per-vertex; count assumed) |
| Lighting (`CalculateLightingBody`, GPU3D.cpp:2020-2116) | ~1-2,500 normals (MK: 4,600 for 28.9k entries; "about one light each") | ~140 (mk2geom) | ~140-350 k | 1.1-2.7% | (measured per-normal; count assumed) |
| `SubmitPolygon` setup (culling, clipping, zero-dot, slots; GPU3D.cpp:1109+, ~340 instr stored) | stored polygons ~400-1,500 + rejected ones (0140) dropped at ~20 | 340 / 20 | ~150-550 k | 1.2-4.3% | (measured; counts assumed) |
| VBlank polygon Y-sort (`YSortCounting`, GPU3D.cpp:3581-3594, ≥64 polys) + opaque/translucent split (3628-3636) | 1-2,000 | ~30/poly + ~4/poly | ~40-70 k | 0.3-0.5% | (measured per-poly mk2: 39.5k/1,330) |
| GX FIFO DMA (`Run9GX` + `WriteGXFIFOBlock`, DMA.cpp:615-632; ~14 instr/word timing after 0082, ~36/word decode) | ~4,000-10,000 words (if White sends its display list by DMA, as MK/HG do) | ~50 | ~200-500 k | 1.7-4% | (measured per-word mk2/mk3; count assumed) |
| `DMA::Run9` call overhead (the GX-run check + per-call setup, 0066) | ~200-600 calls (MK: 1,240 for 31.7k words ≈ 25 words/call) | ~76 | ~15-45 k | 0.1-0.35% | (measured) |
| CPU STRs to 0x04000400-05FF (`render.gx_str`'s path, GPU3D.cpp:3708-3876) | ~6% of the words in MK/HG (mk2geom) — for White ~240-600 | ~50 (mk2: `WriteToGXFIFOBody` 103.1k/2,076) | ~12-30 k | 0.1-0.25% | (measured) |
| STMs into the GX FIFO (`render.gx_batch`) | 0-16 (MK: 2; HG's older profile had them at 5.7%) | ~1-2/word + ~16/STM | <5 k | <0.05% | (measured) |

Geometry bucket total: **~0.95-2.3 M instructions ≈ 8-18% of the frame**; the device profiles' 16-31% is this plus
its cache/fetch stalls (the emulator thread runs at IPC ~0.46, R3), which instructions don't count.

### 1.4 The SPU — details in §4

| Item | Count/frame | Instr each | Total | Share | Source |
|---|---|---|---|---|---|
| `Mix` event (fixed part: `MixChannelsFast`'s due-mask + sums + the tail + re-arm) | 547 | ~150-250 | ~90-140 k | 0.8-1.1% | (code estimate) |
| Due channel work (`RunValid`/`RunSamples`, SPU.cpp:1049-1076, 0070's `RunSamples`) | MK: 547 Mixes × ~10.4 channels; ~4.6k ADPCM calls (6.1k samples) + 1.1k PCM16 a frame | ~110/`RunValid` call; less after 0070 (−24%) | ~0.5-0.9 M | 4-7% | (measured mk) |
| `blip_add_delta` (output changed) | ≤2 per Mix | ~120 (mk2: 65k/frame) | ~65 k | 0.5% | (measured) |
| `BufferAudio` (blip resample to 48 kHz + ring copy, SPU.cpp:1449-1476) | ~8.5 (every 65,536 emulated cycles) | ~1-2 k | ~15 k | 0.1% | (code) |
| Capture units (SPU.cpp:1267-1297) | 0 if the game captures nothing (FastMix's not-due skip otherwise) | ~10/Mix | ~0-5 k | ~0 | (code) |

### 1.5 Slow memory and the rest (other agents have the JIT's fast paths; this is the slow-path shape)

HG's grass IOSTATS (P3, current build): **~243 LDMs (12 k words) and ~122 STMs (5.2 k words) of main RAM a frame
through `SlowBlockTransfer9`** (one call per block after 0121, ~2-4 instr/word in the loop), plus the per-word
route `IOFastRead9/9` for anything not all-main-RAM. MK's race start added the ARM7's ~3,700 WRAM words (0072's
path now). Old whole-profile bucket: `SlowBlockTransfer9` 3.5% + `ARM9IOWrite32` 2.2% + `ARM9Read32` 1.9% +
`ARM9Write32` 1.2% + `SlowRead9/9` 1.9% (PERF "Where the main thread's time goes") — the direct routes and 0010
have since eaten much of it; what remains for White specifically is §6.

### 1.6 Sum

| Bucket | Instructions/frame | Share |
|---|---|---|
| Scheduler + events + slice ends | ~0.6-0.9 M | 5-7% |
| LCD/line events + 2D Prepare | ~0.15-0.25 M | 1.3-2% |
| Geometry + GX DMA | ~0.95-2.3 M | 8-18% |
| SPU | ~0.6-1.1 M | 5-8% |
| Slow memory (slow paths only) | ~0.4-0.7 M | 3-6% |
| Wi-Fi + RTC + Div/Sqrt + cart + misc | ~0.1 M | ~1% |
| (the rest of the thread is JIT code/dispatch — other agents) | ~9-9.5 M | — |

This matches the device profile's shape: geometry 16-31% (instructions + their fetch stalls), scheduler 7-10%,
audio 4-8%, slow memory ~7%, DMA 2-5% (the GX DMA rows above), and flat.

## 2. Slirp and Wi-Fi: where it runs and what an unused radio costs

**What exists in this build:**

- `MPInterface`/`LAN` are compiled out: `BANANADS_LAN` is off in the device build, `Emu::setup_local` only logs a
  warning (emu.cpp:169-184), and `Emu::run_frame`'s `MPInterface::Get().Process()` is inside `#ifdef BANANADS_LAN`
  (emu.cpp:1342-1344). Zero cost.
- What remains is melonDS's own radio emulation (`Wifi.cpp`) + melonDS's access point (`WifiAP.cpp`) + slirp
  (`net/Net_Slirp.cpp`) + BananaDS's DNS redirect (`WfcDns`, src/wifi.cpp), all on the **emulator's thread**:
  - The Wi-Fi event (`Event_Wifi`, `Wifi::USTimer`, Wifi.cpp:1763) is scheduled **only when the game powers the
    module** (`W_PowerCnt` bit 1 → `UpdatePowerOn`, Wifi.cpp:335-377), and then fires every 269 host ms
    (`kTimerInterval=8`, Wifi.cpp:323-333) — **0.06 times per emulated frame**, ~150-300 instructions each
    (counters, beacon compares). Beacons are built
    in `WifiAP::RecvPacket` (WifiAP.cpp:327-361) when the game's `CheckRX` polls.
  - slirp itself (`slirp_pollfds_fill`/`_poll`, `slirp_input`) runs from `Net::RecvPacket` → `Driver->RecvCheck()`
    (net/Net.cpp:56-68; Net_Slirp.cpp:447-457), which is called from `WifiAP::RecvPacket` **only after the game has
    associated** (`if (ClientStatus < 2) return 0;` WifiAP.cpp:383). `WfcDns::SendPacket`/`RecvCheck` act only on
    DNS packets to slirp's 10.64.0.2:53 (src/wifi.cpp). A game that never associates never reaches slirp: **zero
    calls**.
- So a game "not on Wi-Fi" costs: 0 (RF off) to ~5 k instructions/frame (RF on, idle: ~0.06 USTimer/frame).
  **There is nothing worth saving**: the remaining observable state is the whole wifi register file the game
  polls (0x04800000-0x0480FFFF reads through `ARM7Read16`'s case 0x048), `IRQ_Wifi` on the ARM7, the USCounter
  the game reads through `W_USCountCnt`, and the ARM7 waitstates on that region (NDS.cpp:2173-2188). All of it is
  driven by registers the game writes; the only recurring cost is the 269 ms tick that keeps `USCounter` running,
  and `USCounter` is directly readable — it must keep ticking. Collapsing the tick further is not possible without
  changing what a register read returns. Dead end (see §9).

## 3. The geometry engine for a scene like this one

All of `render.geom_fast`, `geom_queue`, `geom_switch`, `gx_dmafast`, `gx_dmarun`, `gx_dmatime`, `gx_batch`,
`gx_str`, `geom_reject`, `geom_sort` are on in the user's build (defaults; emu.cpp:982-1093 envs). Today's cost
per unit (PERF.md's own qemu counts on the current code):

- **A FIFO entry**: ~8 loop mechanics (0080's run-by-run queue read, GPU3D.cpp:3268-3284) + ~10 dispatch (0081's
  single switch, ExecuteEntryBody GPU3D.cpp:2460+) + ~14 cycle bookkeeping (`AddCyclesT`, 0221's out-of-line
  pipeline leaf) + the command's work. For a texcoord ~25-35 total; for a parameter of a matrix load ~25.
- **A vertex** (`VTX_16` and friends): two FIFO entries, ~95 instructions in `SubmitVertexBody` (NEON transform
  GPU3D.cpp:1913-1917, colour copy, texcoords, the strip shuffles 1969-2008, `VertexPipeline = 7`).
- **A NORMAL**: ~140 (`CalculateLightingBody`: texgen-matrix multiply, VecMatrix transform 2029-2031, per enabled
  light 2041-2107 — one light in MK's stream).
- **A polygon**: `geom_reject` first (GPU3D.cpp:1051-1079): a polygon the first clip plane (Z, else Y, else X)
  drops entirely costs **~20 instructions** and skips culling/clipping/setup (0140; HeartGold's map: ~460 of ~570
  a frame). A *stored* polygon costs ~340 in `SubmitPolygonBodyT` (culling line test, `ClipAgainstPlane` passes
  with GeomFast's plane mask, zero-dot test, `SortKey`, slots/pipeline, the build).
- **The GX FIFO DMA word**: ~14 timing instructions (0082's 4-at-a-time burst table read) + ~36 decode/store in
  `WriteGXFIFOBlock` (0060/0066), i.e. ~50, plus ~76 per `Run9` call (0066's `Run9GX` check, DMA.cpp:615-632).

**What a 1-2k-polygon game still feels:**

1. **Transform + lighting spent on polygons later dropped.** 0140 rejects at `MTX_END` — after every vertex of the
   doomed polygon was transformed (~95) and lit (~140). HeartGold wastes 81% of that work (461/568 clipped away).
   For Pokémon White at 1-2k polys with an unknown clip-away rate, the waste is `dropped polys × ~470`. This
   cannot be pulled earlier exactly: whether a polygon survives isn't known until its last vertex, and the lazy
   engine that could replay observations was checked and rejected (PERF mk3geom "Lazy geometry ... not built";
   observers.md). The only honest lever is measurement first: **no counter exists today** for "polygons dropped by
   0140 vs stored" — an `MELONDS_GEOMSTATS` debug counter would say what fraction of the vertex/lighting work is
   spent on dropped polygons. If it is ~80% like HeartGold, the only remaining *exact* direction is a wider
   0140-style pre-test that also handles strips (see dead ends — it isn't exact for shared vertices).
2. **Strip polygons with shared vertices** (`PolygonMode >= 2` with a live `LastStripPolygon`,
   GPU3D.cpp:1053-1058): `geom_reject` deliberately does not apply (the shared vertices' clip state differs from
   the new vertices'), so every strip polygon pays the full cull + plane tests on its own vertices plus
   `ClipAgainstPlane`'s keep-the-shared-vertices behaviour. Pokémon's overworld (terrain, trees) is strip-heavy.
   Cost: the stored strip polygons' ~340 each, no shortcut possible by construction.
3. **Lighting itself**: ~140/normal, ~0.64 M/frame in MK (4% of the thread). Two exact observations: (a) when the
   polygon attr enables **no lights** and texgen isn't mode 2, the normal transform is dead work —
   `CalculateLightingBody` always computes it (GPU3D.cpp:2022-2031) even though only `VertexColor` (emission) is
   used; an early-out keeping `NormalPipeline = 7; AddCyclesT(1)` is exact (the cycles are the same: `c<1 → 1`).
   Worth little for a game that lights its world (~0.1%), real for menus/dialogue. (b) Shininess-table lookups
   and the specular path are already branch-cheap. Nothing else exact here.
4. **The 8-cycle-per-something stalls and `PolygonPipeline`** (`StallPolygonPipeline`, `AddCyclesPipelines`,
   GPU3D.cpp:745-871): emulated GX timing state the next commands read; irreducible exactly. 0221 already moved
   the pipeline loops out of line.
5. **Batch-level savings: none left with evidence.** Three were measured and dropped on this stream: middle
   parameters of a multi-parameter command in one loop with their cycles at once (exact; −0.1%: "the parameters
   arrive a few per Run call, 0.6 per batch"); the GX FIFO as one ring (exact; more instructions); prefetch of the
   DMA block's source (device A/B: −1.2%, the display lists are already in cache). The structural reason stands:
   the stream is CPU-paced — `Run` is called at slice ends with 2.7-13.4 entries each, and MK's FIFO sits under
   half, so the DMA restarts at every burst end and command runs are short. `MTX_LOAD/MTX_MULT` reloads per object
   cost ~25 per parameter × 16-32 — they are exactly that: parameter stores with per-parameter cycles; batching
   their *cycles* would change GX timing. Nothing exact to take.
6. **What is genuinely untried and exact, small:** `CheckFIFOIRQFast` runs per `Run` (per FIFO refill batch) and
   per DMA block; MK measures GXSTAT's IF bit toggling ~270×/frame with the `GXIRQSynced` guard
   (GPU3D.cpp:2385-2405) already making it two loads+compares when unchanged. Nothing there.

Net for Pokémon White: the geometry is at its measured floor; the felt cost scales with entries × ~55-60, vertices
× ~95, normals × ~140, stored polys × ~340, DMA words × ~50. A dropped-polygon counter (above) is the next fact
to buy.

## 4. The SPU

Configuration: `core.fast_mix`, `core.fast_samples` on (0013, 0070), `core.fast_spu` off (default; 0004's channel
skip — redundant with FastMix), FastTail on. `MixInterval = 1024` (SPU.cpp:323): **547 Mix events per emulated
frame** (code fact), each charged 1024 emulated cycles — `core.arm9_mhz = 133` does not change this (the SPU runs
on system cycles).

- **One Mix with ~10 due channels**: the due-mask NEON scan (SPU.cpp:1101-1117), per due channel either the
  `FastValid` timer-only path (~15) or `RunSamples`/`RunValid` (~110/call, ~1.3 samples; 0070 keeps melonDS's code
  for start/header/loop/end/refill), the NEON sums (1206-1218), then either the FastTail short-out (1354-1374,
  ~25) or the full tail (bias, clamp, blip deltas, ~80-120). MK measured the whole SPU at ~2,000 instructions per
  Mix event average (1.1 M / 547).
- **The 48 kHz output**: blip's rates are 16,756,991 Hz → `OutputSampleRate` 48000 (SPU.cpp:35, 1502-1503;
  BananaDS sets 48000 at emu.cpp:770). Deltas are added only when the 10-bit-degraded output changes (~65 k
  instructions/frame in MK); `BufferAudio` (blip_end_frame + `blip_read_samples` into the ring, 1449-1476) runs
  every 65,536 emulated cycles ≈ **8.5 per frame**, ~1-2 k instructions each, holding `AudioLock`.
- **Capture units**: with FastMix, a not-due capture only adds its cycles (1267-1297) — ~10/Mix. A game that
  captures pays `Capture::Run` per sample into main RAM (0013's direct path). White: assumed off; **(device:
  check capture-enable)**.
- **The sound thread's side**: `Emu::audio` = `SPU::ReadOutput` (mutex + ring copy, SPU.cpp:1525-1549) +
  `Mic::note_output` (an RMS over the chunk, mic.cpp:14-22) — all on the sound thread. `set_audio_skew` →
  `SPU::SetOutputSkew` → two `blip_set_rates` (SPU.cpp:1583-1587), only when the servo changes the skew (≈ a few
  times a minute). The servo's time stretch lives in alsa.cpp, not on the emulator's thread.
- **Fast-forward scaling**: the SPU's cost is **per emulated frame and unchanged at 3x** — 547 Mixes/frame,
  8.5 BufferAudio/frame; per wall-second it triples (98 k Mixes/s, ~1,530 BufferAudio/s), which is exactly the 3x
  sample production. Nothing on the emulator's thread scales with the sound thread's pull rate: `ReadOutput` runs
  on the sound thread and only shares `AudioLock` with `BufferAudio` (brief, uncontended in practice; measure with
  `audio.stats` if suspected).
- **Anything exact left in `SPU::Mix`**: almost nothing. The per-channel checks are the due-mask itself; pan is
  two multiply-shifts (1166-1168); ADPCM loops are inside `RunSamples` (0070, checked by audio dump). The
  candidate with real instructions on it — the full tail when the output changes (~80-120 × ~500 = 0.4%) — is
  already as small as exactness allows (the output must reach blip when it changes). The only arithmetic left:
  `spucycles` is constant 1024 every call, yet `MixChannelsFast` recomputes `cycshift` (1120) and
  `SyncFastTimers` compares `FastCycles` (1081-1086) — two or three instructions; noise. **Dead end.**

## 5. BananaDS's own per-frame work on the emulator's thread

`Emu::run_frame` (emu.cpp:1341-1414) per frame:

| Item | What it does per frame | Cost | Source |
|---|---|---|---|
| `MPInterface::Get().Process()` | compiled out (`BANANADS_LAN` off) | 0 | emu.cpp:1342 |
| skew check | one relaxed atomic load + compare | ~3 instr | emu.cpp:1345-1348 |
| `prof_->frame()` | `prof_` is nullptr when `prof.hz=0` → one branch | ~2 | emu.cpp:1349, prof.cpp:695-697 |
| `nds_->RunFrame()` | the emulation (this report's §1) | — | emu.cpp:1351 |
| `core.idle_stats` | off: one branch | ~2 | emu.cpp:1352 |
| `debug.pc` | off: one branch | ~2 | emu.cpp:1364 |
| `bank3d_` check | one load+compare; on a 3D RAM swap a `fetch_add` (feeds `emu.swaps3d()` for the fps counter) | ~5 | emu.cpp:1399-1402 |
| `note_capture()` | one load+compare of `GPU.CaptureFrames` (run-ahead's capture bookkeeping) | ~5 | emu.cpp:1403, 1417-1422 |
| `flush_save(false)` | `now_us()` (a vDSO `clock_gettime`, ~20-25 cycles) + compare of `save_dirty_us_`; only when the game wrote its save >1 s ago: a copy of the whole save into the writer's queue + a notify (the actual write is on `bds-save`) | ~30 cycles normally | emu.cpp:1677-1710 (the clock at 1695) |
| `core.slice_stats` | off: one branch | ~2 | emu.cpp:1405 |

Frontend loop per frame (frontend_kms.cpp, the `bds-emu` thread):

- `set_keys` (2434/2437): one atomic load + a store. `emu.set_draw_frame(false/true)` around an undrawn frame
  (2472-2476): two stores.
- **`ra_frame()`** (ra.c:468-479): with no account, `ra_init` returns before creating the client (ra.c:432-439,
  "RetroAchievements off: no account"), so per frame it is `frames++; if (!rc) return;` — ~4 instructions.
  `rc_client_do_frame` never runs.
- **`companion_frame()`** (companion.cpp:62-64): if the companion isn't attached (`bcomp_attach` failed at start:
  no `BANANA_COMPANION`, no `companion.path`), `prod.shm` is null → one load+branch. When attached,
  `bcomp_service` (src/third_party/bcomp/bcomp.c:201-227) per frame is: **one store of the frame number to shared
  memory + one acquire load of `req_seq` + compare**. It is *not* a copy of main RAM or DTCM per frame: the
  regions are registered once as pointers into melonDS's own memory (`bcomp_add_region`, companion.cpp:56-57), and
  the `resolve` copies happen only when banana-ui has posted a new request (`req_seq` changed) — i.e., only while
  the companion UI reads memory. With the DS companion overlay (`companion.overlay = on`) and
  PokeDaisy-type use, the per-frame cost on the emulator's thread stays those ~6 instructions; the overlay's
  picture blending is on the presenter (and with `companion.icon_plane = on` on a spare plane, not into the
  game's frames at all — SETTINGS.md). **(device: the `[companion] overlay` line in `kms.stats` output prints
  icon blends and copies if any land in the frames.)**
- **Cheats**: none loaded (`g_cheats.enabled()` false → `AREngine.Cheats` empty): `ARM::TriggerIRQ` checks the
  ARM7's VBlank bit then `RunCheats` returns on `Cheats.empty()` (ARM.cpp:625, AREngine.cpp:420-423) — ~6
  instructions, 60-180×/s.
- **The FPS counter** (`kms.fps = on`): drawn by the **presenter thread**, twice a second (frontend_kms.cpp:2934-
  2946), into the scanout buffers (`bmenu_fps`); not the emulator's thread. Its effect on the emulator is only
  `Emu::output_touched` invalidating `render.2d_out_skip` rows for the drawn frame it paints over.
- **`feed.frame_time()`** (2583): one `steady_clock::now()` + a float store into the governor's 1024-slot ring.
  ~30 cycles.
- **The pacer**: `pace.wait()` (2484/2663) — the frame's clock_nanosleep to the DS's/panels' rate; by design, not
  work. `kms.pace_phase` runs its check once a second on drawn non-ff frames (2605-2628); off during ff.
- **Low-latency trace**: off (`kms.lowlat_trace` empty → no per-frame stores; only the `dp.publish` args change).
- **2D job ring `Submit`**: 0.07% of the thread after `render.2d_merge`/`render.2d_ring` (PERF P7) — ~383 jobs/frame
  on drawn frames, each ~10 instructions.

**What a fast-forward frame doesn't need, and already skips**: on an undrawn frame (ff_draw) the 2D snapshots,
the copy log, the jobs (GPU_Banana.cpp:1311-1312) and the 3D frame start (Gengis `RenderFrame` only sets
`Pending`, gengis_renderer.cpp:680-693; texture-VRAM coherence also deferred to `StartPending`) are all skipped.
What remains and *is* needed even for an undrawn frame: all emulated state (the events, the sort + RAM swap at
`GPU3D::VBlank`, melonDS's per-line `UpdateRegisters*`, `flush_save`'s clock, run-ahead bookkeeping). **Nothing
exact is left to skip**: the entire remaining per-frame frontend overhead outside `RunFrame` is ~50-100 host
cycles (~0.001%). The one candidate that is *not* emulation and not skipped: `BananaRenderer::VBlank`'s
`FlushPending`+`Kick` (GPU_Banana.cpp:2142-2148, two compares when nothing is pending) — noise.

## 6. The memory side: what still takes layers, and what IOSTATS would show

The routes (all on): main-RAM reads/writes incl. `CheckAndInvalidate` (`iofast_MainRAM`), VRAM through the 0010
per-page table (single-bank 16 KB pages, dirty bit + capture check), palette/OAM straight to the GPU, the GX FIFO
ports (`gx_str`/`gx_batch`), IO reads DISPSTAT/VCOUNT/IME/IE/IF/KEYINPUT, the plain IO registers via
`ARM9IOReadDirect` (0010), divider/sqrt/IPC direct, the ARM7's own WRAM (0072), main-RAM LDM/STM in one loop
(0121). Remaining multi-layer accesses for a game like this:

1. **Card data reads** (0x04100010): the game's card DMA reads each word through `ARM9Read32`'s case 0x04100010 →
   `NDSCartSlot::ReadROM` — a switch, the cart's ROMTransfer bookkeeping, per word. `core.card_fast = 3` shortens
   the *timing* (NDSCart.cpp:825-850) and so *increases* how often the game streams. Pokémon White streams
   backgrounds/scripts from the card constantly. **(device: `MELONDS_IOSTATS=1500` — this shows up as "ARM9 IO
   register read (all callers) ... 04100010" — and it is the first thing to route if it tops the list: a direct
   route like the GX FIFO's is exact by construction.)**
2. **Main-RAM writes into pages holding code**: the route is inline (`CheckAndInvalidate` + store,
   ARMJIT.cpp:190-230) and `jit.inval16` bounds the scan, but a store into a page the JIT has code in still walks
   the 16-byte mask logic per store. HG's grass: ~122 STMs/5.2 k words a frame — mostly heap, mostly fine.
   **(device: IOSTATS "ARM9 JIT block write (STM)" and "ARM9 JIT slow write" rows.)**
3. **VRAM writes with two banks mapped, or the LCDC-region cases the 0010 table can't key**: those fall to the
   `SyncVRAM_*`+`WriteVRAM_*` route (ARMJIT.cpp:150-166) — ~41-155 instructions per access. Texture streaming at
   VBlank is where a game touches LCDC VRAM. **(device: IOSTATS "ARM9 JIT slow write ... region" rows.)**
4. **IO registers the routes don't cover**: GXSTAT/GPU3D reads (7/frame in MK — nothing), the cart SPI/ROM
   command ports (per transfer, not per frame), `SPU`/`NDSCart` register writes from the ARM9's driver. The
   generic `ARM9IOWrite32` chain remains for these (2.2% of the old profile). **(device: IOSTATS "IO register
   (all callers)" table — run it once with `MELONDS_IOSTATS=1500 MELONDS_IOFAST=0` as PERF.md 0005 describes, and
   route whatever tops it.)**
5. **The ARM7's**: its own WRAM is direct (0072). What remains: its BIOS round trips for IRQs/SWIs (JIT region
   work, 0087 handles the region swaps), IPC (direct, 0010), SPI (per transfer), and the wifi register file (the
   game polls it — each read is `ARM7Read16`'s case 0x048 + `Wifi::Read`'s switch). On a non-networked frame the
   poll count is the game's own; **(device: IOSTATS ARM7 rows, P3 found "no ARM7 slow access" on the stress ROMs
   but MK had 3,700 WRAM words — White's sound driver will show the same shape, already handled).**

`MELONDS_IOSTATS` for this game would therefore most likely show (predicted, from the sibling games): main-RAM
LDM/STM word counts ~ HG's (12k/5.2k), the GX FIFO port STRs ~ hundreds, **0x04100010 card reads as the one big
new row** (HG's profile predates `card_fast`), VCOUNT/DISPSTAT already routed, and a VRAM tail.

## 7. Proposals, ranked by expected gain per unit of risk

### P1. A debug counter for the geometry's dropped polygons (`MELONDS_GEOMSTATS`) — measure before touching geometry
- **What/where**: GPU3D.cpp, `PolygonClippedAway` (1051) and `SubmitPolygonBodyT`: per frame count total
  submitted, rejected by 0140, culled, clipped-to-zero, stored, plus vertex/normal counts. Behind the existing
  debug-env pattern (`MELONDS_IOSTATS` style), prints a `[geom]` line every N frames.
- **Exactness**: a counter read at frame ends only; emulation unchanged (same pattern as `jit.stats`, which is
  checked exact). *Exact by construction.*
- **Mechanism**: converts "transform+lighting waste on dropped polygons" from a guess into a number (§3.1).
- **Estimated gain**: none directly; it decides whether §3's biggest residual (up to ~2-4% of the thread if
  White clips away 60-80% like HG) has a target.
- **Device A/B**: none needed (measurement aid), one run with the counter on to read the shares.

### P2. Lazy RTC: 548 events/frame → ~1
- **What/where**: RTC.cpp `ScheduleTimer`/`ClockTimer` (513-539): stop scheduling the 1022-cycle tick. Keep
  `State.DateTime` exact by deriving `ClockCount` from `SysTimestamp − Base` when anything observes the RTC (SPI
  register reads, `GetDateTime`), and schedule real events only for the second boundary that flips
  `State.DateTime` **when an RTC IRQ source is enabled** (the minute-carry IRQ must fire on time) or, if none is
  enabled, evaluate the carry lazily on the register reads that can see `IRQFlag`. Sleep mode keeps working
  (`RunSystemSleep` already special-cases only Event_RTC — NDS.cpp:1054 — which becomes "recompute the base").
  Savestates: `State` is saved; `ClockCount` is derived, so a load resumes identically (`rtc.fixed` runs are
  exact by the same argument).
- **Exactness**: the DS-visible behaviour (DateTime through SPI, IRQ1 RTC, the 4-tick minute-carry window as read
  through the status register) is a pure function of elapsed emulated time and the IRQ enables — *needs a check*
  on the boundary cases (an RTC write while the status register is mid-update; melonDS's own `rtc.fixed` 42-frame
  compare plus a difftest with an RTC-polling ROM).
- **Mechanism**: removes ~548 events/frame: ~40 k instructions of handler+re-arm+walk (0.3%), plus 548 fewer set
  bits in `RunEventsDue`'s mask and 548 fewer `SchedNext` min-updates. It is the second-largest event stream
  after LCD/SPU and the only one that does nothing observable per tick.
- **Estimated gain**: +0.2-0.35% of the emulator thread (instructions; a little more in cycles from the walk).
- **Risks**: the RTC is the kind of thing games read once at boot — a wrong lazy derivation would show at boot,
  not in gameplay; the checks above cover it. Behind a toggle (`core.rtc_lazy`, default off → old behaviour).
- **Device A/B**: `EXTRA="--set core.rtc_lazy=on"` hgquick + the rtc.fixed frame compare.

### P3. Card data port route (0x04100010) in the JIT's slow path — *if IOSTATS says it's hot*
- **What/where**: ARMJIT.cpp `IOFastRead9` (103): add a 32-bit case for 0x04100010 (and 16 where the chain has
  one) doing exactly `NDS::NDSCartSlots[0]->ReadROM...`'s end state — the same words, the same `ROMTransfer`
  bookkeeping, minus the region switch/virtual dispatch per word; the same pattern as the GX FIFO route
  (`iofast_GXFIFO`), gated by a new bit of `MELONDS_IOFAST_ROUTES`.
- **Exactness**: copy the chain line for line like 0005 did; the JIT charges the slow access's cycles in compiled
  code so timing can't change. *Exact by construction (with 0005's sabotage method to verify).*
- **Mechanism**: card streaming words go from ~2 calls + switches per word to one leaf. With `core.card_fast=3`
  White streams more often, not less.
- **Estimated gain**: unknown until the count is read: `MELONDS_IOSTATS` first. If the game moves ~2-4 k
  card words/frame through the slow path at ~60-100 instructions/word, the route saves ~0.15 M instructions ≈
  **1-1.2%**. If the game reads the card with LDMs through main RAM staging, it's ~0.
- **Risks**: low; the 0005 machinery (routes mask, sabotage builds, iorom) exists.
- **Device A/B**: `MELONDS_IOSTATS=1500` first; then `MELONDS_IOFAST_ROUTES=16` hgquick + exact-suite.

### P4. `core.slice_stats` run and, if White is near-IPC >60%, retune the adaptive slice
- **What/where**: not a code change first: run `--set core.slice=auto --set core.slice_stats=300` and read the
  `[emu] slice:` line (emu.cpp:1405-1413). If the near-IPC share is high, the candidates (PERF.md 0003's own
  "Next"): hook only the polling reads (IPCSYNC/IPCFIFOCNT reads, not SEND writes) — ~10-line change in
  NDS.h's hook cases; or leave `core.slice_hold` at 4096 but verify 2048/8192 on this game (a setting).
- **Exactness**: hooking fewer accesses only widens the slice *away* from IPC polls; the handshake correctness
  argument is the one 0003 documented (short slice stays through the hold window after any hooked access).
  *Not exact (a timing trade) — it is the setting's own contract, checked by ipcrom and the timing-sensitive
  game list.*
- **Mechanism**: slice ends drop from ~6.6-8.7k toward HG's 6.6k or lower; each end is ~60 instructions plus a
  dispatch round trip.
- **Estimated gain**: if White measures like ipcrom (84% near IPC), `auto` ≈ 64 ≈ 8.7k ends ≈ 0.52 M instructions
  (4%); a poll-only hook could take the near-IPC share down to the real handshake windows and save ~1-2%. If
  White measures like HG (≈62%), nothing to win.
- **Device A/B**: the stats line is the measurement; any change A/B'd with hgquick + the IPC-heavy game list
  (Pokémon itself is on it).

### P5. Mic read path: stop reading the clock per `Mic_ReadInput` call
- **What/where**: platform.cpp:274-289: `Mic_ReadInput` calls `steady_clock::now()` on **every** call (for the 5 s
  "[mic] 5 s" log), and melonDS's `Mic::FeedBuffer` (Mic.cpp:147-176) calls it whenever the game has the mic open
  — potentially ~1,600×/frame (547 Mixes × ~3 samples). Gate the clock read to every 64th call or only when
  samples were actually delivered.
- **Exactness**: log cadence only. *Exact by construction.*
- **Mechanism**: ~1,600 × (vDSO clock read ~20-25 cycles + mutex lock in `Mic::read`) ≈ up to ~40-100 k cycles.
- **Estimated gain**: **0 if Pokémon White never opens the mic** (OpenMask 0 → `Mic::Advance` returns at once,
  Mic.cpp:180-184), up to **~0.5-1%** for a game that keeps the TSC-aux mic source open (many do; Pokémon reads
  the mic in menus/battles). The check: does the log say "[mic] the game listens" in this game?
- **Risks**: none. (Also keep the mutex: the menu's Blow path writes the ring from the sound thread.)
- **Device A/B**: only measurable in a game with the mic open; prof.hz before/after on the `[mic]`-open game.

### P6. `SPU::Mix`/`MixChannelsFast` micro: hoist the constant-1024 invariants
- **What/where**: SPU.cpp:1080-1086, 1120: `FastCycles`/`cycshift` recomputed per call though `MixInterval` is
  constant between `SetOutputSkew`s; fold into the FastTail check. *Exact by construction* (pure functions of
  constants), gain ~10-15 instructions × 547 ≈ **<0.05%**. Listed only to close the question — not worth a
  toggle on its own; fold it into any next SPU touch.

## 8. Dead ends (so nobody proposes them twice)

1. **Making an unused Wi-Fi cheaper.** With RF off the cost is already zero; with RF on and unassociated the only
   recurring work is the 269 ms `USTimer` keeping `USCounter` ticking — and `USCounter` is a register the game
   reads directly. Every shortcut changes a register read. (§2.)
2. **Lazy/deferred geometry engine** (run `GPU3D::Run` only when observed): checked against MK's stream and not
   built — melonDS's GX timing is *defined* by when `Run` runs, the FIFO DMA restarts on every observation point,
   and a deferred engine must replay every call point with the FIFO as it was then. PERF.md mk3geom, with
   observers.md. `Run`'s per-call cost after 0050 is ~90 instructions × ~1-2k calls (~1%): bounded upside anyway.
3. **Batch-decoding display-list commands** (a DMA burst decoded in blocks, middle parameters in a loop, MTX
   loads batched): all measured on this code — −0.1% (parameters arrive 0.6 per `Run` call), FIFO-ring rewrite
   (+instructions), prefetch (−1.2% on device). The stream is CPU-paced; command runs are short.
4. **A wider `geom_reject` that covers strips' shared vertices**: not exact — the shared vertices' clip state is
   the previous polygon's; `PolygonClippedAway` documents why it bails (GPU3D.cpp:1053-1058).
5. **Moving lighting to the geometry worker**: would need the emulator thread to clip without colours and the
   worker to clip again (0083's header says why it isn't in `render.geom_thread`). Also `render.geom_thread`
   itself is measured negative on this device (no free core) — keep off.
6. **Skipping the tail of `SPU::Mix` beyond what FastTail does, or batching blip deltas**: the tail runs only
   when the output changed; blip deltas are the exactness boundary (a sabotaged pan term passed pictures and RAM
   and only the audio dump caught it — PERF 0013). Nothing exact left worth a toggle.
7. **Skipping `GPU3D::VBlank`'s sort or the opaque/translucent split on undrawn frames**: the sort order is
   emulated state (it's in the savestate; 0065's sabotage proves it) — every frame is real, drawn or not.
8. **Cheaper `UpdateRegistersPreDraw/PostDraw` on undrawn frames**: their counters (mosaic latches, references)
   are the GPU's own state the next drawn frame and capture read; skipping any line's pass desyncs the
   latch pipeline. ~0.25% anyway.
9. **`core.fast_spu` (0004's channel skip)**: redundant with `core.fast_mix`'s due-mask; leave off (default).
10. **Interpreting `RunTimers`/`RunSystem` further**: `fast_sched`/`fast_timers`/halt_skip/slice_chain already
    collapsed the walk (mk2: 1.08 M → 0.39 M for NextTarget+RunSystem); what remains is the events themselves
    (§1.2) and the slice ends' irreducible bookkeeping. "Continuing from ARM_Ret without returning to the loop"
    was tried and net worse (+144k, PERF J1-era note).
