# ff-pipeline: the fast-forward pipeline and the threads' scheduling (Pokémon White, 4x, ff 3x, nds-color, 1608 MHz)

Area: the KMS frontend's frame loop, pacing and ff_draw; the drawn/undrawn split; what the emulator's thread waits
for in a drawn and in an undrawn frame; the governor and clocks at ff; the sound thread at ff. Everything below is
from the code at `bds-perf` (5245a84) unless marked "device" or "estimate". Numbers quoted from the device are the
coordinator's (BRIEF) or mk4x's (`docs/mk4x/*.md`).

Facts to explain (BRIEF): normal speed a drawn frame is 17-20 ms on the emulator's thread ("a frame takes
20.5 / 17.4, the shader's pass ends 16.2 / 13.1 after the vblank"); the same game at 2x takes 6.9 ms; at ff the
device reaches **emu 70** with a drawn+undrawn pair taking 28.6 ms together.

---

## 0. What is actually on in this scenario (settings → code paths)

From the card and the defaults (`docs/SETTINGS.md`): `render.scale=4` → Gengis at 4x on `render.gengis_threads=3`
threads (`emu.cpp:1206-1255`), Banana 2D engine threaded (`render.2d_thread` on at scale ≥ 2, `emu.cpp:1290`),
`render.2d_lazy` on, `render.2d_kick=64`, `render.2d_merge/skip/out_skip/ring=split` on, `render.3d_share=true`,
`render.3d_wait2d=true`, `render.gengis_wake=1`, `render.gengis_help=1`, `render.gengis_vbwait=-1` → `VbConvOnly`
at 4x (`gengis_renderer.cpp:44`), `render.gengis_units=3` → Sub=8, 96 work units of 2 DS lines
(`gengis_renderer.cpp:40-45`).

Frontend: `kms.commit_thread=auto` → **on** at scale 4 (`frontend_kms.cpp:2073-2078`), `kms.rt` → presenter at
SCHED_FIFO 5 (2639-2645), `kms.shader=nds-color` → a GPU pass per displayed frame (1244-1261), `kms.rgb565` **off in
effect** (a shader is on: frames stay XRGB8888, 2086-2106), `kms.ff_draw=refresh` (patch 0015), `kms.pace=display`
→ the pacer at the panels' measured rate (2311-2314), `kms.pace_phase` on but **inert at ff** (2605: `!ff`),
`kms.lowlat` off (aims also disabled at ff, 2570), `kms.queue=2`, `kms.stats` per the user, `kms.fps=on`.
Sound: `audio.stretch=on`, `audio.servo=on`, `audio.realtime=on` → bds-audio at SCHED_FIFO 10 (`alsa.cpp:95-99`);
`mic.source=none` → no mic thread (`alsa.cpp:521`). `sched.emu_excl` on, `sched.emu_share=auto` → **1** at 4x
(`frontend_kms.cpp:2275`). `cpugov.cap_4x_khz=1608000` → fmax_=hwmax_=1608 at scale 4 (`cpugov.cpp:513-519`).

Machine per frame at 4x (from mk4x, MKDS race, similar class): Gengis bins ~40-42 CPU-ms/frame across the render
threads (HANDOFF.md:50, STATUS.md:24), 2D ~19.5 CPU-ms, emulator's thread ~10-11 CPU-ms, presenter+audio ~3:
~85 CPU-ms/frame vs 66.8 available; emulation itself +55% cycles vs 2x from L3/DRAM contention (M6, HANDOFF.md:51).

---

## 1. Timeline of a drawn frame at 4x on the emulator's thread (Q1)

### 1.1 The loop (frontend_kms.cpp:2353-2625)

Per iteration: menu/save/lid/touch/grid/rgb565 housekeeping → `t_start = now_us()` (2449) → ff_sound EMA +
`alsa_ff_rate` (2450-2465) → **draw decision** (2466-2470) → drawn: `dp.take()` (2487), `draw_into` (2502-2506),
`emu.run_frame()` (2508), `frame_fence` (2561), `publish` (2564) → lowlat aim (off at ff) → pace_phase (off at ff)
→ `pace.wait()` (2624). The presenter thread (this same thread at 0.8.0.4's start? no — the presenter is `run_kms`'s
own thread, 2742-2978) wakes per publish and per flip event and runs `commit_next` (2787).

### 1.2 Inside `run_frame` (emu.cpp:1341-1414 → melonDS `NDS::RunFrame`, NDS.cpp:1085)

`nds_->RunFrame()` runs one DS frame: `GPU::StartFrame` (VCount 0), then per line: ARM9/ARM7 slices (the JIT, the
bulk of the thread), `GPU::StartHBlank` (GPU.cpp:1150) → `Rend->DrawScanline(line)` for line<192 (1166),
`Rend->DrawSprites(line+1)` (1168); VCount 215 HBlank → `Rend->Start3DRendering()` (1174); VCount 192 →
`Rend->Finish3DRendering()` (1299) **before** `GPU3D.VBlank()` (1309, polygon-list swap + register latch) and
`Rend->VBlank()` (1311); VCount 262 → `Rend->DrawSprites(0)` (1179) and `FinishFrame` → `SwapBuffers` (GPU.cpp:1196).

On the Banana 2D engine with `DrawFrame=true` (drawn frame):

- **Line 0 HBlank** (`GPU_Banana.cpp:1305-1361`): `FlushPending`, `NewJob`, `PrepareScanlineJob` (1401-1458). With
  `render.3d_share`+`3d_wait2d` and `QuarterRows()` true (`gengis_renderer.h:97` — no X scroll, no abort) the job
  takes the 3D row **pointers** without waiting (`job.WaitRows=true`, GPU_Banana.cpp:1421-1434); the 2D thread waits
  later (`WaitRows`, gengis_renderer.cpp:664). `QuarterRow` hits `if (Pending) StartPending()`
  (gengis_renderer.cpp:822 / header:99) — **with `kms.ff_draw` (LazyStart) this is where the 3D frame starts**, at
  the drawn frame's own line 0, not at line 215 of the frame before.
- **`StartPending`** (gengis_renderer.cpp:698-777): `WaitAll()` of the *previous* started render (line 701) — at ff
  the previous started render is two emulated frames ago and is long done (bins ~13 ms wall on 3 threads vs 28.6 ms
  since), so **no wait**; VRAM flat coherence (716-719); bin keys (BinKeys); swap `Out` (758-759), `gen++`,
  `Next.store(0)`, wake `Active` threads (`render.gengis_wake=1` → 1 thread, 769-775). **The emulator's thread does
  not convert and does not raster here.** Without LazyStart (normal speed) `RenderFrame` at line 215 calls
  `StartPending` directly and the `WaitAll` is where the emulator's thread can wait for the previous frame's bins
  and help render them (`render.gengis_help=1`: only after `Converted==2`, gengis_renderer.cpp:652-662; device:
  the emulator's thread drew 13% of bins at 4x, M5.md:9).
- **Lines 1-191**: one merged job per line (scanline + next sprite line, `render.2d_merge`, GPU_Banana.cpp:1331-1336,
  1537-1545), `Submit(2)` per job (2079-2090); head published every 8th job without a wake, `Kick()` (futex wake on
  the emulator's thread, ~1-2 µs) every 64 units → **6 kicks per frame** + the VBlank kick and the SwapBuffers kick.
  4x writes: unit A+B composite each DS line into 4 hires rows of 1024 px per screen → **1.57 Mpx / 6.3 MB per
  drawn frame** (XRGB8888, no shader → not RGB565) written into the scanout slot by the 2D thread.
- **VCount 215** (`Start3DRendering`, GPU_Banana.cpp:2134-2140): `FlushPending`; **`WaitFence(FenceCur)`**
  (2127-2130) — waits for the 2D thread to finish **all jobs up to the last frame's fence**. At ff normal speed this
  is the frame before's jobs; at ff with undrawn frames between, `FenceCur` is the last *drawn* frame's head — see
  §2 (this wait fires inside the *undrawn* frame too).
- **VCount 192**: `FinishRendering` (gengis_renderer.cpp:784-792): `Pending` false (the lazy frame started at line
  0); `VbConvOnly` (vbwait −1→0 at 4x) waits only for the **conversion** (`Converted==2`) — done ~1 ms after line 0
  — so **no wait**; the bins keep running past VBlank (patch header, gengis_renderer.cpp:779-786). Then
  `GPU3D.VBlank()` swaps polygons (emulation), `BananaRenderer::VBlank` (GPU_Banana.cpp:2142-2148) kicks the 2D
  thread with the frame's last lines.
- **VCount 262**: `DrawSprites(0)` prepares the sprite line of the next frame's line 0 (this is the one piece of 2D
  work an *undrawn* frame still does, §2). `FinishFrame` → **`SwapBuffers`** (GPU_Banana.cpp:2150-2177): with
  `LazyFrames && Thread2D && !AInPlace`: hand over the last jobs, `FencePrev=FenceCur; FenceCur=LocalHead;
  WaitFence(FencePrev)` (2159-2161) — **the emulator's thread waits for the frame-before's 2D lines** (the
  render.2d_lazy contract, SETTINGS.md `render.2d_lazy`). At ff the frame before submitted no jobs, so `FencePrev`
  is the last *drawn* frame's head and the wait is for *its* remaining lines. Front/`SoftRenderer::SwapBuffers`
  only on `DrawFrame` (2170-2176).
- Back in `Emu::run_frame`: `note_capture`, `flush_save` (a dirty save hands bytes to the writer thread,
  emu.cpp:1640-1655), idle/slice stats. The SPU ran inside the slices (emulation).

### 1.3 After `run_frame`, publish, and the presenter

- `emu.frame_fence(fence)` (emu.cpp:1575 → GPU_Banana.h:82): returns `FenceCur` (this frame's head) — no wait.
- `dp.publish(...)` (frontend_kms.cpp:947-973): PiMutex, queue push, drop past `depth=2` (966-970), eventfd wake.
- **Presenter** `commit_next` (1204-1288): takes the oldest frame off the queue (1224-1226, the slot is protected
  from recycle), **`wait2d(fence[s])` (1230) — the presenter blocks on the 2D thread** (blocking cv,
  `render.2d_fence_wait=block`, emu.cpp:1300) until `TailP ≥ fence` (GPU_Banana.cpp:2127-2130): *this* frame's lines
  complete. The 2D thread, when the presenter waits, is executing the frame's last jobs (kicked at VBlank); the
  dependency is exactly the slot's 6.3 MB being fully written before the shader reads them — **needed for the pixels
  shown**. Without lowlat, `ready` is stamped right here (1231), *before* the shader.
- **Shader pass** (1244-1261): `shader_draw` per panel (`shader.c:594-611`), `glFinish` with the second panel; reads
  2×3.1 MB frames, clears + writes 2×3.1 MB sbufs ≈ 18.6 MB through one Mali core at the 600/400 MHz floor
  (gpu_floor, 1262-1322). Device: the pass ends 13.1-16.2 ms after the vblank it followed (`pl_pass`,
  frontend_kms.cpp:1254-1257) — nearly a whole refresh; this is the normal-speed "shown fps under 60" mechanism,
  and at ff it caps how fast drawn frames can flow (~1 per refresh at best).
- **Commit** (1132-1186 → `committer`, 1071-1117): on `bds-commit` (SCHED_FIFO 6) as a **blocking**
  `drmModeAtomicCommit(PAGE_FLIP_EVENT)` — the VOP2 programming runs in the caller's RT context (the reason
  `kms.commit_thread` exists: the nonblocking path's kworker ran late at 4x, M4.md:17-31), then sleeps in the
  kernel until the flip. One commit per refresh; pair commits cost the top panel nothing (M4.md:16).
- **flipped** (1353-1413): both panels' flip events → `shown++`, `repeats += gap-1` for refreshes without a new
  frame (1408-1412) — the governor's stutter signal.

### 1.4 Every wait, its owner, and whether the pixels need it

| # | wait (site) | waits for | what that thread was doing | real dependency | pixels? |
|---|---|---|---|---|---|
| 1 | `StartPending`→`WaitAll` (gengis 701), at line 0 (ff) / line 215 (normal) | Gengis workers | rendering the *previous* started render's bins into the other `Out` | bins' `Done[gen]` release (608) before the VRAM flats/polygon RAM are re-coherenced/latched for the next render | yes, for the new render's correctness; **0 at ff** (previous render finished during the intervening undrawn frame) |
| 2 | `FinishRendering` conv wait (gengis 787-791) | converting Gengis thread | `Convert()` reading `RenderPolygonRAM` | conversion must finish before `GPU3D.VBlank` swaps the lists (GPU.cpp:1309) | yes (raster correctness); ~0 at ff (converted at line 0) |
| 3 | `NewJob`/`LogReserve` ring/log full (GPU_Banana.cpp:2059-2076, 1964-1979) | the 2D thread | executing jobs | ring slot / 4 MB log space consumed | backpressure only — scheduling artefact when it fires |
| 4 | `Start3DRendering`'s `WaitFence(FenceCur)` (GPU_Banana.cpp:2138) | the 2D thread | the last drawn frame's lines | none under LazyStart (no render starts — RenderFrame returns at gengis 686-690); without lazy: the render would write the rows 2D jobs read (render.3d_share) | **artefact at ff** (see §2/P3) |
| 5 | `SwapBuffers`' `WaitFence(FencePrev)` (GPU_Banana.cpp:2161) | the 2D thread | the frame-before's lines | the lazy contract (buffer reuse); in direct mode with NB=7 a slot is reused only after it was scanned out, so the fence is long passed | belt-and-braces — artefact at ff unless the 2D thread is badly behind |
| 6 | GXFIFO stall (NDS.cpp:1159-1165) | — (emulation) | geometry timing | emulation, not a thread wait | yes (emulation exactness) |
| 7 | `publish`'s PiMutex | presenter / committer | `commit_next`, `tail_vbl` | µs | artefact |
| 8 | `pace.wait()` (cpugov.cpp:450-471) | the pacer | — | at ff below target: **never sleeps** (see §3) | artefact |
| 9 | presenter `wait2d` (1230) | the 2D thread | this frame's last lines | the slot's bytes before the shader reads them | **yes — the pixels** |
| 10 | shader pass + `glFinish` | the GPU | — | 18.6 MB through Mali | **yes — the pixels** |
| 11 | blocking commit / flip | the kernel, the panels | — | the vblank | panel timing |

The 2D thread's wake-ups: 6 per drawn frame from `render.2d_kick=64` + VBlank + SwapBuffers; each is a futex wake
syscall **on the emulator's thread** only when the 2D thread is asleep (rare at 4x: it is ~87% of a core, M5.md:21).

### 1.5 Where the 17-20 ms (normal speed) and the ff pair's 28.6 ms come from

- Normal speed 30 fps: the game itself is 30 fps; every frame is drawn. The emulator's thread is emulation
  (~10-11 CPU-ms) + 2D job prep + the line-215 `StartPending` wait/help when the previous raster isn't finished,
  stretched by L3/DRAM contention with bins+2D+GPU (M6's +55% on the emulation alone). The pace_phase log line
  (2618-2620) is emitted **only when not ff** (`!ff` at 2605), so "a frame takes 20.5 / 17.4" is a normal-speed
  number; `feed.frame_ms` is start→publish (2562), i.e. the emulator's thread's own span, not the wait for the
  panels.
- ff, emu 70: a drawn+undrawn pair = 28.6 ms (1000/70). **A constraint falls out of the rule + this number**: the
  ff_draw rule (§3) draws the frame after a drawn one iff it starts ≥ 15 ms after the drawn frame's *start*. The
  pacer never sleeps at ff below target (§3), so the gap after a drawn frame equals the drawn frame's own
  start→publish + loop overhead. If that were ≥ 15 ms, **every** frame would be drawn and the rate would collapse
  to ~1000/d ≈ 57-62 fps. emu 70 with the rule therefore proves **the drawn frame's start-to-start gap is < 15 ms**,
  and the undrawn frame is ≥ 13.6 ms of the 28.6. The split D/U is not separable from today's counters (the trace
  has no undrawn rows, §7/P2) — this is the single most useful measurement to add.
- Why the drawn frame is not much more expensive than the undrawn one at ff: the lazy 3D starts at the drawn
  frame's own line 0 and its bins (≈40 CPU-ms on 3 threads ≈ 13 ms wall) run *beside* its own emulation and spill
  into the undrawn frame; the emulator's thread pays no wait for a previous raster (waits #1/#2 are 0), only job
  prep and contention. The undrawn frame in turn runs its emulation beside the raster's tail, the 2D thread's
  remaining lines, the presenter's shader pass and the waits #4/#5 — which lands it at about the same wall time.
  Total CPU per pair ≈ emu 2×11 + bins 40 + 2D 19.5 + shader ~8 ≈ 90 CPU-ms per 28.6 ms ≈ 3.1 of 4 cores — the pair
  is critical-path bound (the drawn frame's raster must finish by its line 191; the emu thread is a serial 22 of
  28.6 ms), not throughput bound.

### 1.6 How `kms.lowlat_trace` shows each of them on the device

`kms.lowlat_trace=<file>` works without `kms.lowlat` (2057-2058, 3008-3018). Fields: `seq start pub aim take ready
commit flip ftop fbot ab tempo ra` (Trace, 321). **Undrawn frames are absent** (no publish). Per drawn frame:
- `start→pub` = the emulator's thread's frame (waits #1,#2,#3,#6 inside it; prof.hz or `render.gengis_stats`'s
  "emu wait" attribute wait #1 specifically).
- `pub→take` = queue wait (drops show as missing seqs).
- `take→ready` = the presenter's `wait2d` (wait #9) — without lowlat, stamped at 1231 before the shader.
- `ready→commit` = the shader pass (+overlay/comp_icon) — **with** `kms.lowlat` `ready` is stamped *after* the pass
  by `ll_ready` (1344-1352, called at 1270), so the two modes stamp it differently; at ff lowlat is off, so
  `ready→commit` is the pass.
- `commit→ftop` = the vblank wait (missed refreshes); `ftop→fbot` = the bottom panel's offset (+5.7 ms, M4.md:16).
- `ab` = audio backlog, `tempo` = the stretch tempo ×1000 (≈3000 at 3x) — the sound's health at ff.
- Gaps between consecutive `start`s that contain no row = the undrawn frame(s) + their waits (today the only way to
  see them at all). P2 makes them explicit rows.

---

## 2. Timeline of an undrawn frame (Q2)

`draw == false` path (frontend_kms.cpp:2471-2484): `set_draw_frame(false)` → `run_frame()` →
`set_draw_frame(true)` → `ra_frame()`, `companion_frame()` → `dp.undrawn++` → `pace.wait()`. No `dp.take`, no
`draw_into` (`Out` still points at the last drawn frame's slot), no publish, no fence.

What the emulator's thread still does for the 2D engine and Gengis:

- **2D: almost nothing, by design** (patch 0015): `DrawScanline` returns immediately for every line
  (GPU_Banana.cpp:1311-1312) — no job, no copy-log record, no `Prepare*`, so the engines' VRAM/palette/OAM copies
  keep what they had and GPU's dirty sets accumulate. **Exception: `DrawSprites(0)` at VCount 262 still runs**
  (GPU_Banana.cpp:1529-1535): melonDS pre-renders sprites one scanline in advance (GPU.cpp:1176-1180), and the
  *next drawn frame's line 0* sprites must be prepared from memory as it is at this frame's end. It submits exactly
  one sprites-only job (`NewJob`+`PrepareSpritesJob`+`Submit(1)`, 1550-1554); on the 2D thread it draws into the
  internal sprite buffers (`Execute`'s SpriteBit path, 1573-1586), never into `Out` — safe while the last drawn
  slot is queued/committed/scanout.
- **3D: one atomic and a bool.** `Start3DRendering` at line 215 (`GPU_Banana.cpp:2134-2140`) runs
  `WaitFence(FenceCur)` **even though with LazyStart nothing renders** (RenderFrame just sets `Pending`,
  gengis_renderer.cpp:683-690). `FinishRendering` at VBlank returns immediately (`if (Pending) return`, 785).
  At the next drawn frame's line 215, `Pending` was still set → `Skipped=true` → the next `StartPending` draws
  whatever `GPU3D.RenderFrameIdentical` says (690-691, 749-750).
- **Emulation, all of it**: every slice, the geometry engine (`GPU3D::Run`), the SPU, DMA, timers, `GPU3D.VBlank`'s
  polygon swap and register latch at line 192 — the polygons the *next drawn frame* will convert are the ones this
  undrawn frame latches. `prof_->frame`, `note_capture`, `flush_save` run too; `ra_frame`/`companion_frame` are
  per-frame bookkeeping (ra.c:468-478, companion.cpp:63-65; rc_client_do_frame does memory checks when RA is on).
- **Waits it can take**: #4 (`Start3DRendering`'s `WaitFence` — for the last *drawn* frame's remaining 2D lines;
  the real find of this round, P3), #5 (`SwapBuffers`' `WaitFence(FencePrev)` — same fence again at frame end), #3
  (ring/log full from the sprite job — unlikely). None of them is needed for the pixels: with LazyStart nothing
  writes the 3D rows, and the drawn slot's fence is re-checked by the presenter anyway (wait #9).

What the other threads do meanwhile: the Gengis threads finish the drawn frame's bins (~spill of the 40 CPU-ms), the
2D thread finishes the drawn frame's last lines + the sprite job, the presenter runs the shader pass and commit for
the drawn frame, the sound thread keeps its 5.3 ms cycle.

**What would be wrong if more were skipped** (i.e. what the undrawn frame does that the *next drawn frame's pixels*
need): (a) the line-0 sprite job — otherwise one line of stale sprites per drawn frame; (b) everything emulation
(memory, geometry, SPU) — the next drawn frame's 2D lines and its lazily-started 3D picture are derived from this
frame's memory (`set_draw_frame` contract, ffdraw.h:1-7, patch 0015 header); (c) `GPU3D.VBlank`'s swap. What is
rightly skipped: the 2D line jobs and the 3D raster; the next drawn frame's first line re-derives the engines'
copies all at once and `StartPending` re-coherences the texture flats from the dirty sets (GPU_Banana.cpp:1307-1310;
gengis_renderer.cpp:716-719). Exactness caveat carried by the `kms.ff_draw` setting: the lazily-drawn picture's
texture-VRAM coherence point moves from line 215 of the frame before to line 0 of the drawn frame (~47 DS lines
later), so a game writing texture VRAM in that window shows the newer bytes — that is what "drawn from memory as it
is then" means here (gengis_renderer.h:84-88, patch 0015).

---

## 3. Fast-forward pacing (Q3)

### 3.1 The `Pacer` (cpugov.cpp:441-471, cpugov.h:34-60)

- Clock: `std::chrono::steady_clock` (CLOCK_MONOTONIC) — **not vsync-aware**. Period: the panels' *measured* rate
  (`pace_display`, frontend_kms.cpp:2311-2313: `dp.period_us`, updated from flip timestamps ±0.02 per pair,
  1358-1361) else the DS's 16.715 ms. `set_speed(ff)`: `period_ = base_/ff`; ff=99 → 168 µs — and since a frame is
  always behind, `wait()` hits the CATCH_UP reset (`now - due_ > period_*CATCH_UP`, CATCH_UP=8, cpugov.h:60) and
  **never sleeps**: Max = run flat out, as documented (frontend_kms.cpp:2389).
- At ff below target (70 < 120/180): every `wait()` finds `due_` in the past. `b` (whole missed periods) grows 1-2
  per frame until the reset ~5 frames later: **~70-105 `GovFeed::late` per second** are manufactured by ff's own
  pacing (§5). `feed_.catching` is stored true whenever `b > 0` (464) → the governor's EDGE step-up and
  pace_phase's move are suppressed during ff by design.
- When the emulator *exceeds* the ff target, `wait()` sleeps to `due_` — a plain timer, no vblank alignment; at ff
  the drawn frame's phase in the refresh is arbitrary (pace_phase deliberately does not run at ff, 2605).

### 3.2 The `ff_draw` rule (ffdraw.h:25-41, frontend_kms.cpp:2466-2485)

Drawn iff `t_start - last_drawn_start ≥ 0.9 × period` = 15 ms (and not forced, no capture pending). The threshold
is in *refresh* units, deliberately independent of ff speed. Patterns at uniform frame time T (pacer behind →
back-to-back frames), drawn rate = emu/⌈15/T⌉:

| emu fps | T (ms) | pattern | drawn/s | vs the 60 Hz panel |
|---|---|---|---|---|
| 70 (measured) | 14.29 | D U, strict | 35 | under — fine |
| 120 | 8.33 | D U | 60 | at the panel |
| 130 | 7.69 | D U | **65** | **over-draw**: 5/s drawn that no refresh can show (queue drops + repeats) |
| 150 | 6.67 | D U U | 50 | under |
| 165 | 6.06 | D U U | 55 | under |
| 180 (the goal) | 5.56 | D U U | 60 | at the panel |
| 200 | 5.0 | D U U | **66.7** | **over-draw band again** |
| 240 | 4.17 | D U U U | 60 | at the panel |

No beat at these rates: a beat needs 2T straddling 15 ms (T ≈ 7.5 ± jitter); the ff times are bimodal (d, u), and
with d < 15 ≤ d+u the pattern is strict alternation. **But the rule has a cliff**: the threshold is measured from
the drawn frame's *start*, so if the drawn frame's own cost rises to ≥ 15 ms (a heavier scene, a thermal step to
1416: +13%), the frame after a drawn one is *also* ≥ 15 ms later → **every frame drawn** → emu fps collapses to
~1000/d ≈ 57-62 while the panel shows 60 — ff gets *slower* exactly when the device is struggling, and
`kms.stats`' "ff_draw: 0 of those frames were not drawn" is the signature. The user's device sits just under this
cliff (d < 15 proven by emu 70). The reverse waste is the over-draw bands above.

Is the rule right for the goal? The panel caps shown fps at 60, so drawing >60/s is pure loss; drawing *at* 60/s at
4x costs 60 × d ≈ 840-1020 CPU-ms/s of the emulator's thread — at today's d that alone exceeds the whole ff budget,
so reaching 180 emu fps needs d and u both to fall ~2.6x (BRIEF); the pacing rule's job is then to (a) never draw
more than one per refresh *as the panel actually refreshes*, (b) never draw while the previous drawn frame's
pipeline is still busy, and (c) degrade drawn rate instead of emu rate when the budget can't carry it.

### 3.3 Better rules (the concrete proposal is P1/P6)

- **From the panel, not the clock**: require the last drawn frame's *flip* (or at least its commit) to have
  happened: `t_start - last_drawn_flip ≥ period`. Display already has the timestamps (`last_flip`/`commit_us`);
  expose one atomic. Kills the 120-133/180-200 over-draw bands and keeps drawn frames landing just after a vblank
  (max pipeline time before the next one).
- **From the pipeline, not the clock**: draw only when (i) the last drawn frame's 2D fence has passed (a lock-free
  `TailP` read via a new `BananaRenderer::FencePassed(u32)`), (ii) Gengis's last started render is fully done (one
  atomic `LastDoneGen`, set in `RenderOne` when the last unit of a gen completes, gengis_renderer.cpp:607-611), and
  (iii) the presenter has committed/taken it (queue empty, `pending==0`). This is "draw at most one a refresh but
  never when the render threads are still busy with the last one", decided from the render threads' progress —
  at 70 fps it agrees with today's pattern (the pipeline drains during the undrawn frame); under load it converts
  drawn-frame cost into emu fps instead of into repeats+drops, and it removes the ≥15 ms collapse cliff by
  construction (a slow drawn frame delays the next drawn decision instead of triggering it).
- **Would `half` be a better default at 4x?** `half` = 1.8 × period = 30 ms (ffdraw.h:28): at emu 70 that is every
  *third* frame (28.6 < 30) → 23 drawn/s, saving ~12 × 14 ≈ 170 CPU-ms/s → emu fps rises to roughly 80-85 (estimate:
  the saved time is emu-thread time; u ≈ 11-14 ms) at the visible cost of 30 fps motion (each drawn frame shown for
  two refreshes). As a *user setting* it is already there and worth an A/B at 4x; as the *default* it trades
  smoothness the user did not ask to give up — `refresh` plus the pipeline-aware rule dominates it once the
  pipeline rule exists, because the rule drops drawn frames automatically exactly when they don't fit, which is
  what `half` does crudely with a fixed 2x factor.

---

## 4. The render threads against the emulator's thread (Q4)

### 4.1 Who runs where (4 cores, `sched.emu_excl` on + `sched.emu_share=auto`→1)

- **cpu3**: the emulator's thread (`bds-emu`), pinned, SCHED_FIFO 1 when share is on (`frontend_kms.cpp:2269-2283`).
  Every other thread of ours is affined off it: the setup scan (2287-2300) covers the 2D thread, the presenter
  (this thread — no, the presenter *is* run_kms's thread and is excluded as "self"), Gengis workers (created during
  `load_rom`, before the scan, and self-excluding via `sched_off_emu_core`, emu.cpp:57-75, gengis_renderer.cpp:616),
  the committer, sound, rom-read (nice 19), Platform threads (`platform.cpp:145`), later-created threads.
- **cpus 0-2**: 3 × `bds-gengis` (SCHED_OTHER, `sched.gengis_nice=0`), `bananads-2d` (SCHED_OTHER,
  `sched.2d_nice=0`), the presenter (`kms.rt`, SCHED_FIFO 5), `bds-commit` (FIFO 6), `bds-audio` (FIFO 10), plus
  kernel work. `share=1` lets the Gengis workers back onto cpu3; the emu thread at FIFO 1 preempts them the moment
  it wakes. `share=2` would add the 2D thread; `share=off` keeps cpu3 clear.
- During a **drawn frame**: cpu3 = emu ~100% (at ff it never sleeps, so the workers get ~0 there anyway); cpus 0-2
  carry 3 Gengis (bins, ~40 CPU-ms — `render.gengis_wake=1` wakes one at `StartPending` and `MarkLate`
  (gengis_renderer.cpp:639-650) brings the others the first time the 2D thread's `WaitRows` or the emulator's
  `WaitBin` finds a bin missing, then holds them for 60 frames — at 4x ff this fires on essentially every drawn
  frame, so **3 workers are the de-facto steady state**), the 2D thread (jobs), the presenter (wake → wait2d →
  shader), the committer (asleep in the flip), the sound thread (5.3 ms cycle, ~2-4% of a core).
- During an **undrawn frame**: cpu3 = emu; cpus 0-2 = the raster's tail + the 2D thread's remaining lines + the
  presenter's pass. Same occupancy, less of it.
- M5's verdict for 4x MKDS at 60 fps applies here: every placement/priority/worker-count variant was within ±1%
  (m5 table, M5.md:29-39) because the frame is throughput- and memory-bound, not placement-bound. `sched.emu_excl`
  is still right: it bought +2.8% at 2x ff (SETTINGS.md) and costs nothing; `emu_share=1` (+0.9% at 4x) is the best
  of the variants and is already `auto` at 4x.

### 4.2 "The emulator's thread must never wait for a core, and must share as little cache as possible with the raster"

Never wait for a core: satisfied by construction — FIFO 1 on a private core; the only threads that may preempt it
on cpu3 are higher-RT ones, and they are affined off. Cache: each A55 has private L1D/L2; the only shared levels
are the 512 KB DSU L3 and DRAM, which no affinity can partition. `share=off` would additionally protect the emu
core's private L1/L2 from a worker sneaking in during the emu thread's sleeps — at ff it sleeps ~never, so `share=1`
is safe at ff and reclaims the core's idle for the raster during the rare stall; at normal speed (paced sleeps of
~5 ms) the trade is the ±1% M5 measured. Leave `auto` as it is; the win is elsewhere (bytes, P1-P3).

### 4.3 What the settings do at 4x, exactly

- `sched.emu_excl` (on): cpu3 private, as above. `sched.emu_cpu=-1` → last core. `sched.emu_nice` irrelevant once
  FIFO 1 is taken (RT outranks nice).
- `sched.emu_share=auto`→1: Gengis workers may use cpu3; emu thread FIFO 1. (`2`: also the 2D thread; `off`: neither.)
- `render.gengis_wake=1`: one worker woken per `StartPending` (`Active=1`, gengis_renderer.cpp:56); the others wait
  on `WakeLate` and join only on a late bin (then 60 frames of full wake). `=3`: all three every frame — the
  pre-2026-10-25 behaviour that cost ~4% at 2x ff by bursting beside the emulator's thread (PERF.md:1148-1168).
- `render.gengis_help=1`: the emulator's thread renders a bin itself only inside a wait, and only after conversion
  (`Help==1 && Converted==2`, 656). At ff its only waits are #1/#2, both ≈0, so **the emulator's thread does ~0
  raster at ff** (at normal speed it did 13% at 4x, M5.md:9). `=2`: help in every wait; `=0`: pure wait.
- `render.gengis_vbwait=-1`→0 at 4x: VBlank waits for the conversion only; bins run past VBlank until the next
  `StartPending`'s `WaitAll` or a row wait — the reason a ff drawn frame's raster can legally spill into the
  following undrawn frame.

### 4.4 Runtime-decidable improvements

1. **Wake all three workers when a ff drawn frame starts** (frontend sets a static flag, `StartPending` honours it
   when `LazyStart`): removes the reactive `MarkLate` stall of the 2D thread's early lines. Cheap and exact (which
   thread draws a bin doesn't change it — SETTINGS.md `render.gengis_wake`). *But first measure*: ` LateHold`
   probably already achieves this; A/B `render.gengis_wake=3` at ff before writing code.
2. **The 2D thread only starting when a frame is to be drawn**: already true — undrawn frames submit exactly one
   sprite job; nothing to do.
3. **`sched.2d_nice=-5`** at ff only: M5 measured +0.5% at 4x normal (m5t-n2d, M5.md:36); an A/B at ff, no code.
4. The presenter/commit/sound priorities are right (the commit thread's blocking commit was the fix for the kworker
   lateness, M4.md:27-31).

---

## 5. cpugov and clocks under fast-forward (Q5)

### 5.1 How it decides (cpugov.cpp:233-439)

Every 250 ms window: per-thread CPU (`thread_ns`, CLOCK_THREAD_CPUTIME sched — sound/mic/cpugov excluded,
265-287), `umax`/`usum`; emulated fps over 4 windows from `feed.frames` (= `made + undrawn`, frontend_kms.cpp:2788
— **undrawn frames count**, so fps at ff is the emulated rate, 70); `late = GovFeed::late delta + repeats delta`
(only when `umax ≥ 0.5`, cpugov.cpp:339-341). Any `late` (or fps < 58.5 with load): one or two steps **up** and a
strike+ban on the current clock (365-373) unless `cur == top` or the kernel's cooling cap is active (`hot`,
346-348: cooling `cur_state > 0`). Clean for 40 windows: one step **down**, gated by `cpugov.sum_limit` (auto 3.3
cores at scale ≥ 3, 415-418) and `cpugov.tail` (p99 frame time scaled to the lower clock < 1.4 refresh, 419-422).
Strikes are per game+scale in memory (mem_load/mem_save), forgiven 2 min clean per clock, retried after clean time
(374-394).

### 5.2 Is a ff frame ever "late"? Yes — constantly, and by design

`Pacer::wait` adds `GovFeed::late` whenever the emulator falls further behind the ff schedule (§3.1): at emu 70 vs
a 120/180 target that is ~1-2 per frame ≈ 70-105 late/s, plus ~25 repeats/s from the refreshes that show no new
frame (35 drawn of 60). Consequences at ff: the clock is stepped to the top and **never steps down** (`late` blocks
the down path); at 4x `cur == top == 1608` (the cap) so **no strike/ban is recorded** (`cur < top` fails, 365) and
`fps ≥ 58.5` so `slow` is false; `catching` suppresses the EDGE step-up. Net: the governor is a no-op that holds
1608 — correct outcome, arrived at wastefully. **The hole**: at scales without the cap (3x ff on a Plus: top 1992)
the same manufactured lates strike and ban 1800/1608/1416 *in the per-game memory that normal speed also reads*
(mem_path has no ff tag, cpugov.cpp:192) — ff's by-design lates poison the normal-speed clock ladder for that game.
P5a fixes this.

### 5.3 Is 1608 the right cap under ff?

The clock sensitivity splits by work: the drawn frame's raster+compositing is memory-bound (4x: 1608 costs 1.5% vs
1992, 1416 costs 13% — M5.md:71-79, i.e. ≈ +0.08%/100 MHz above the knee, ≈ −1%/100 MHz below it), while the
undrawn frame is pure emulation, which scaled with the clock at 2x ff (HeartGold 64→125 emu/s from 1104→1992:
≈ +1.2%/100 MHz, task text) but is itself +55% memory-penalised at 4x (M6). The mix at ff sits between; the knee
almost certainly stays near 1608, but the *undrawn-only ceiling* is the part worth measuring per clock.
Arithmetic per 100 MHz at 4x (M5's drawn table): 1992→1608: −1.5% fps / −19% clock (≈0.08%/100 MHz — heat for
nothing); 1608→1416: 13.6% clock ≈ 13% fps (≈1%/100 MHz); 1416→1104: 22% clock ≈ 19% fps (≈0.86%/100 MHz). At ff
multiply the emulation share by its higher elasticity: expect the undrawn rate to gain ~0.5-1%/100 MHz down to
~1104, the drawn rate ~0-0.1%/100 MHz above 1608.
Thermal: the kernel's cpufreq cooling (trip 70 °C) trips at ~36 s at 1992, ~77 s at 1608, and then holds
1800/1608/1416 (step_wise) — the 1416 phases are what cost frames (M5.md:45-59); sustained equilibrium ≈1550 MHz.
`cpugov` already refuses to strike under the cooling cap (728a3b8) but cannot see that the *kernel* is holding
1416 while it asked 1608.
A thermal-aware ff policy: hold the highest clock the cooling carries to equilibrium (on the Plus ≈1550 → snap to
1608 and accept the late trip, or 1416 to never trip — M5's data says 1608 wins: +1.5-2% fps and the trip's 1416
dips are bounded); never strike/ban during ff (P5a); a per-game override already exists (`cpugov.cap_4x_khz`),
plus an optional auto mode that probes once. Measure on the device: `/sys/class/thermal/thermal_zone*/temp` +
`type` (soc-thermal), `/sys/class/thermal/cooling_device*/cur_state` + `type` (cpufreq-cpu*),
`/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq` and `scaling_max_freq`, sampled 1 s; correlate with
`kms.stats` windows ("emulated/s" at ff) and the `[cpugov]` lines; A/B `cpugov.cap_4x_khz=1416|1608|1992` (the
last via `0`) at pinned windows before the trip. The m5samp.sh kit (M5.md:4) already does exactly this.

### 5.4 What 180 emu fps needs from the clock

At today's costs, 180 fps with 60 drawn/s needs 60·d + 120·u ≤ 1000 CPU-ms/s *on the emulator's thread alone* even
if the raster were free: with u ≈ 11, d ≈ 17 that is 3060 — impossible; with the M5-class cuts applied (the other
agents' area) the budget closes only if d+2u ≤ 16.7. A clock raise does not close that gap at 4x (§5.3); bytes and
contention do. The clock's job at ff is to stay at the knee (1608) and not cook.

---

## 6. The sound at fast-forward (Q6)

Path: `alsa_ff(snd, ff)` on toggle (`frontend_kms.cpp:2393-2399`, alsa.cpp:530-538) — with `audio.stretch` the
resampler stays at 1 and the tempo takes over; `alsa_ff_rate(snd, ff_ema)` every frame from the emulator's thread
(2452-2464): dt filter, clamp, an EMA (0.15), one relaxed atomic store (`alsa.cpp:540-543`) — **tens of ns, noise**.
The sound thread (`bds-audio`, FIFO 10) wakes per 256-frame chunk (5.3 ms), pulls the SPU ring + stretch queue
(265-269), sets `tempo` from the measured speed snapped to the fixed ff speed within 5% with backlog nudges
(272-295), `Stretch::pull(chunk, tempo)` (295), writes to ALSA (432).

`Stretch::pull` at tempo 3 (`stretch.h:15`, `stretch.cpp:37-108`): kWin=512, kHop=256, kSeek=192. Output-driven:
48000/256 = **187.5 hops/s**. Each hop at tempo≠1 runs `seek`: ~193 coarse `score(s,2)` calls (128 iterations
each: 2 loads + 2 MACs) + 3 fine `score(s,1)` (256 iterations) ≈ 25.5k inner iterations ≈ 230k ops, plus the
256×2-channel window overlap ≈ 1k ops. Per second: ~4.8M MACs, ~9.4M sample loads ≈ **1-2% of one A55** (estimate:
scalar float, count from the code). Data: `in_` ≈ (4·2880+704)×2 floats ≈ 100 KB — L2-private on the sound thread's
core; ~20 MB/s of DRAM at worst. It does not fight the emulator for a core (affined off cpu3, and 1-2% is nothing)
or for cache (the emulator's L3 pressure is GB/s-scale). FIFO 10 preempts the raster/2D for ~50-150 µs every 5.3 ms
(<3% of a core) — by design (an even pump).
Exactness: the emulated sound is untouched. The SPU runs in the slices as always; the tap is the SPU mixer's output
*before* the output resampler and its skew (SETTINGS.md `audio.tap`), and ff touches only post-tap stages
(`SetOutputSampleRate`/`SetOutputSkew`/tempo). So at ff the emulated sound is byte-for-byte the same stream, played
at tempo 3 — the exactness rule ("the emulated sound is the same; only its tempo changes") holds by construction;
the `audio.tap` gate at ff confirms it on the device. The tempo snap band (±5%) and the backlog terms only change
*playback*, never the emulation (`alsa.cpp:117-127`).

---

## 7. Proposals, ranked by expected gain per unit of risk

**P1. `kms.ff_draw=auto`: decide the drawn frame from the pipeline and the panel, not the clock.**
Where: `frontend_kms.cpp:2466-2470` (decision), `ffdraw.h` (new mode + predicate), one atomic in `Display`
(last drawn frame's flip or commit time), `BananaRenderer::FencePassed(u32)` (a lock-free `TailP` compare),
`GengisRenderer3D::LastDoneGen` (set in `RenderOne` when the last unit of a gen completes, 607-611).
Mechanism: draw iff ≥1 refresh since the last drawn frame's *flip* AND the last drawn frame's 2D fence passed AND
Gengis's last render is fully done AND the presenter has committed it (queue drained). Removes the >60/s over-draw
bands (120-133, 180-200 emu fps: up to 6.7 useless drawn frames/s ≈ 96 CPU-ms/s ≈ +3-11% emu fps in those bands),
removes the ≥15 ms all-drawn collapse cliff (§3.2: today a heavier scene or a 1416 thermal step can *halve* ff
speed by drawing everything), and under a tight budget degrades drawn rate instead of emu rate (the goal's
"maximise emulated fps for a given drawing cost").
Exactness: emulation untouched; which frame is drawn is already a settings-level choice (`kms.ff_draw`); the drawn
frame's pixels are produced by the same code. *Exact by construction* (pixels identical per drawn frame; the
sequence of drawn frames is the setting's stated behaviour). A/B: `kms.stats` windows at ff — "emulated/s" and the
"ff_draw: N of M frames were not drawn" line; the collapse case is reproduced by pinning 1416 MHz or a heavy scene.
Gain: small at 70 fps (pattern unchanged), large at the 180 goal and on the cliff; risk: low.

**P2. Trace and count undrawn frames; split D and U.** Where: `Display::publish`/the undrawn path
(frontend_kms.cpp:2471-2484): when the trace is on, emit a row with `pub=0` (or a kind flag) for undrawn frames;
add `U` (undrawn-frame time) to the kms.stats ff line as a decaying max like `emu_us`. Mechanism: today only the
pair 28.6 is known and the trace skips undrawn frames entirely; D vs U decides between P3's value, the half-setting
A/B, and how much headroom the undrawn ceiling (~1000/11 ≈ 90 fps) really offers. Cost: one vector write per
undrawn frame when tracing. *Exact by construction* (measurement only). This is the first thing to run on the
device.

**P3. Skip the `Start3DRendering` fence wait in undrawn frames under LazyStart.** Where:
`GPU_Banana.cpp:2134-2140` — `if (LazyFrames && DrawFrame == false) skip WaitFence` (need `DrawFrame` plumbed or
infer from "no jobs since FenceCur": `LocalHead == FenceCur` is exactly it — the frame submitted nothing, so
`FenceCur`'s jobs are the *previous* frame's, and with LazyStart nothing renders into the rows). Mechanism: today
every undrawn frame's line 215 can block the emulator's thread behind the 2D thread finishing the drawn frame's
lines — a wait the pixels do not need (nothing renders; the presenter re-checks the fence itself). If U measures
~14 ms against an emulation-only ~11 ms, this wait plus its cache disturbance is a candidate for the difference:
up to ~2-3 ms/undrawn frame ≈ +15-20% emu fps at ff. *Needs a check*: confirm no reader of the rows depends on the
fence when no render starts (the 2D thread's own `WaitRows` protects it; `GetFramebuffers`' wait is separate and
stays). A/B: P2's U trace, emu fps, `render.2d_verify` off/on runs for pictures.

**P4. SwapBuffers' `WaitFence(FencePrev)` → skip when the frame submitted no jobs and the slot is direct.**
Where: `GPU_Banana.cpp:2150-2161`. Same argument as P3 for the second fence site; in direct mode with NB=7 the
slot is recycled only after scanout, so the fence is belt-and-braces. Lower priority than P3 (the wait is
second-in-line and usually satisfied). *Needs a check* like P3's; A/B the same.

**P5a. cpugov: no strike/ban while fast-forward is on.** Where: `cpugov.cpp:360-373` — pass ff through `GovFeed`
(a bool set in `ff_toggle`/`mh_opt_set`), skip the strike/ban block when set (keep the step-up). Mechanism: ff's
manufactured lates (§5.2) currently record strikes against clocks in the per-game memory that normal speed then
honours — e.g. 3x ff on a Plus (no cap) would ban 1800/1608/1416 for the game, forcing hotter normal-speed
operation. Also extend the memory tag idea: `<rom>.<scale>.ff` if strikes ever should be recorded at ff.
*Exact by construction* (clock policy only). A/B: `cpugov.log=on`, watch the remembered-strikes line at start
(cpugov.cpp:207) with a session that used ff.

**P5b. Thermal-aware ff clock policy.** Keep `cpugov.cap_4x_khz=1608` (patch 0016); add: while ff is on, never
strike (P5a) and optionally probe the sustained clock once per game (hold 1608 until the cooling state rises,
then hold 1416 — the M5 data says the 1416 phases cost 13%, so the probe should prefer "1608 until trip, then
1608 again when it recovers" over dropping to 1416 permanently). A per-game setting already exists; an auto mode
is only worth it if the device measurement shows the kernel's swing (1800/1608/1416) loses to a fixed policy.
A/B: the /sys sampling of §5.3 + kms.stats windows over 3 minutes at ff.

**P6. Cap the drawn rate at the panel's flips (standalone version of P1's first clause).** One-liner relative to
P1: change `ff_last_draw = t_start` (frontend_kms.cpp:2485) to the publish/commit time, or compare against
`dp.last_flip`. Kills the over-draw bands without the pipeline conditions. If P1 is deferred, do this first.

**P7. Proactive full Gengis wake for ff drawn frames** — *measure first*: A/B `render.gengis_wake=3` at ff
(no code) against `=1`; only if the reactive `LateHold` path shows late frames ([gengis] "N late frames" line,
gengis_renderer.cpp:68) and fps moves, implement the flag-based wake. Expected small: the late path already fires
at the drawn frame's first lines.

---

## 8. Dead ends (considered and why not)

- **`kms.ff_draw=every` at 4x ff**: the panel shows ≤60/s; every drawn frame beyond that is lost work. Before 0015
  this was the behaviour; the collapse arithmetic (§3.2) is why `refresh` exists. Dead end.
- **Pacing drawn frames to the vblank at ff (pace_phase at ff)**: the pacer never sleeps at ff below target
  (`catching` reset, §3.1) — there is no schedule to shift. Only relevant if the emulator ever exceeds the ff
  target; even then the drawn frame's phase is set by when the pipeline frees, which P1 tracks directly.
- **`kms.lowlat` at ff**: the code already disables aims at ff (`lowlat && !ff`, 2570, 2564) — the machinery
  assumes full-speed 60 Hz pacing; at ff every frame would miss its deadline. Dead end.
- **Placement/priority micro-tuning at 4x** (share 1 vs 2, nice variants, 4 workers, pinning Gengis): M5 measured
  all within ±1% (M5.md:29-39) — the frame is throughput/memory-bound. Dead end as a primary lever; keep
  `emu_excl`+`share=1` (auto) as is.
- **The emulator's thread helping raster at ff**: `render.gengis_help` fires only inside waits, which are ≈0 at ff
  (§4.3) — there is nothing to help; raising Help would only burn the critical-path thread. Dead end.
- **Skipping more of the undrawn frame** (the line-0 sprite job, the VBlank swap, the emulation): each is required
  for the next drawn frame's pixels or for emulation exactness (§2). The only safely removable costs are the two
  fence waits (P3/P4).
- **Drawing the *previous* frame during the undrawn slot** (defer 2D job prep off the emulator's thread): the job
  prep reads 2D registers at exact HBlank times (emulation-timing bound, GPU.cpp:1157-1159); deferring changes
  emulation. melonDS's lazy-geometry analysis (PERF.md:959-963) says the same for GPU3D::Run. Dead end.
- **Uncapped 1992 at ff**: trips at ~36 s, then the kernel's 1416 phases cost 13% (M5.md:45-59); 1608 loses only
  ~1.5% before the trip and trips 2x later. Dead end except as an A/B datum.
- **GPU (Mali) for the 2D compositing or ff-specific raster**: G1/G2 (another agent's area); mk4x's GPU 3D
  renderer was too slow, and the pass already saturates the one shader core for ~13-16 ms per shown frame.
- **More `kms.queue` depth at ff**: made=35/s < 60/s — the queue never builds; depth is not the binding
  constraint. (It matters only in P1's over-draw bands, which P1 removes.)

## 9. Device measurement checklist for this area (condensed)

- `kms.stats=60` at ff: "emulated/s", "N refreshes without a new frame", "ff_draw: N of M not drawn", "dropped" —
  the D,U pattern and the collapse cliff per window.
- `kms.lowlat_trace=/data/ff.txt` + P2: D (start→pub per drawn frame), U (start-to-start gaps minus D), the pass
  (ready→commit), missed vblanks (commit→ftop), tempo (≈3000).
- `render.gengis_stats=60`: "emu wait X ms/frame" (wait #1), bins CPU/frame, late frames; `render.gengis_wake=3`
  A/B; `[gengis] ... drew N of M bins` for the emulator's share.
- The 2D thread's waits: the quit line "[2d] 2D thread: ... N waits for the thread" (StatWaits); `top -H` for
  per-thread CPU and rq-wait (m5samp-style).
- Clocks/thermal: `/sys/class/thermal/thermal_zone*/temp`, `cooling_device*/cur_state`, `policy0/scaling_cur_freq`,
  1 Hz, against kms.stats windows; `cpugov.cap_4x_khz` A/B at 1416/1608/1992.
- Sound: `audio.stats=on` at ff (tempo, short chunks, backlog); `audio.tap` identity check ff on/off from the same
  state (exactness gate).
