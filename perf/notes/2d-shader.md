# The Banana 2D engine at 4x and the path of a frame to the panels with a shader on (nds-color)

Area: Pokémon White (IRAJ), `render.scale = 4` (1024x768 panels), fast-forward 3x (`kms.ff_speed = 2`, 70 emulated
fps, `kms.ff_draw = refresh` draws every second frame), `kms.shader = nds-color`. Code read at the worktree's HEAD
5245a84 (the 0.8.0.4 commit). Facts from the code are marked as such; the rest are estimates with the arithmetic
shown, and each unknown names the setting or counter that would settle it on the device.

---

## 1. Where the time goes: every buffer a drawn frame touches

### 1.1 Sizes that everything below uses

- A panel is 1024x768 = 786,432 pixels; a 32-bit slot row is 4 KB, a full slot 3.0 MiB (3,145,728 B); an RGB565 slot
  half that. Two panels: **6.29 MB written per drawn frame in XRGB8888, 3.15 MB in RGB565**.
- The display scans out both panels every refresh whether or not a new frame was shown: **6.29 MB / refresh
  (~377 MB/s) with a shader, 3.15 MB / refresh with `kms.rgb565`**, on top of everything else.
- At 4x a DS line is 16 quarters of 256 px (`NQ = Sc*Sc = 16`, `gpu2d/GPU_Banana.h:105-106`): one quarter line is
  1 KB (`u32` per pixel), one full 1024-px row 4 KB, one DS line's worth of 3D rows **16 KB**, one DS line of output
  **16 KB per screen** (a DS frame: 3.15 MB per screen).

### 1.2 The path with the shader on (the user's settings today)

A drawn frame (`src/frontend_kms.cpp:2469-2564`):

1. The emulator's thread takes a slot (`Display::take`, `frontend_kms.cpp:887-902`), and `dp.direct` is true at 4x
   (`packed()`, `frontend_kms.cpp:904-910`: rows packed at pitch 4096), so `Emu::draw_into(dp.map(0,s), dp.map(1,s))`
   hands the two slots to the 2D engine (`emu.cpp:1605-1614` → `BananaRenderer::SetOutput`, `gpu2d/GPU_Banana.cpp:87-101`).
   A shader forces 32-bit frames: `is16[s]` stays false because `want16` requires `!shader_live`
   (`frontend_kms.cpp:2436-2447`). With a shader, `kms.rgb565` never engages.
2. `emu.run_frame()` → melonDS per line (`melonDS-perf/src/GPU.cpp:1150-1192`): `DrawScanline`/`DrawSprites` submit
   snapshot jobs (`gpu2d/GPU_Banana.cpp:1305-1360`), the 2D thread (`bananads-2d`) draws each line **straight into
   the two scanout slots** — XRGB8888, ~6.29 MB per drawn frame minus the bottom-screen rows `render.2d_out_skip`
   leaves (see 1.4).
3. The 2D thread's fence passes (`frame_fence`/`wait_frame`, `emu.cpp:1575-1589`), the presenter takes the slot off
   the queue even while the last flip is pending (it draws ahead through the shader, `frontend_kms.cpp:1213-1229`).
4. **The GPU pass** (`frontend_kms.cpp:1234-1251`, one `shader_draw` per panel): the input texture is **an import of
   the 2D engine's own dumb buffer as a dma-buf** (`shader.c:217-246`: `drmPrimeHandleToFD` → `eglCreateImageKHR`
   `EGL_LINUX_DMA_BUF_EXT`, XRGB8888, cached per buffer-generation in `cache[64]`; the upload path
   `shader_draw_mem` has no caller in BananaDS). The output is a panel-sized dumb buffer `sbuf[2][3]`
   (`frontend_kms.cpp:1013-1014`), XRGB8888 1024x768. So per displayed frame the pass **reads 6.29 MB (both slots)
   and writes 6.29 MB**, and `kms.shader_clear` first **writes 6.29 MB more** (clear both targets so the tile GPU
   doesn't read their old contents back, `shader.c:461-467`). Total ≈ **18.9 MB of DRAM per displayed frame for the
   pass alone**. Two passes, not one: one quad per panel, `glFinish` after the second (`shader.c:594-603`,
   `i == 1 || cs` at `frontend_kms.cpp:1246-1250`).
   - What the CPU does per pass on the presenter thread (`shader.c`): a generation-keyed image-cache lookup
     (`image_for`, normally 0 imports), `pick()` (per-size twin verdict, no twin exists for nds-color so always the
     file's program), 2 texture-parameter calls, `glViewport`, `glClear`, 4 uniform calls, 2 attribute pointers,
     `glDrawArrays(GL_TRIANGLE_STRIP, 0, 4)`; Mesa/Panfrost builds and submits the job; the second panel's
     `glFinish` blocks the presenter until the GPU drains. Measured at 4x with ds-grid-2x's twin: **8.1 ms a frame,
     presenter 11.7% of a core** (docs/mk4x/M4.md final table); nds-color has two `pow()` per pixel and no twin, and
     the floor held for it is **600 MHz** (`kms.gpu_floor_mhz` auto, `frontend_kms.cpp:1293-1322`) — its real
     duration is on the device in the `[kms] shader: %.1f ms a frame` line (`frontend_kms.cpp:2963-2965`), or the
     user's own `pace_phase` line ("a frame takes 20.5 / 17.4, the shader's pass ends 16.2 / 13.1 after it") shows
     the pass overlapping the frame's end, which `kms.pace_phase` steers around (`frontend_kms.cpp:2605-2623`,
     `src/pacephase.h`).
5. Commit: both panels in one atomic commit, blocking on `bds-commit` at SCHED_FIFO 6 at scale 4
   (`kms.commit_thread` auto, `frontend_kms.cpp:2072-2078`); the display scans the `sbuf`s **1:1** (plane src = crtc
   size, `add_plane`, `frontend_kms.cpp:680-691`): **XRGB8888 1024x768 x 2 read per refresh**.
6. `kms.pace_phase` (on) times the frames so their ends miss the pass (`pl_pass`, `frontend_kms.cpp:1254-1257`).

Per **new displayed (drawn) frame**, DRAM traffic, shader on:

| Producer | Bytes | Note |
|---|---|---|
| 2D thread → slots | ~3.15 MB (top) + ~0.1-3.15 MB (bottom; out_skip skips unchanged rows) | XRGB8888 |
| Gengis → its Out buffer | 3.15 MB | every drawn frame starts a 3D frame (LazyStart) |
| GPU pass | ~18.9 MB (read 6.29 + write 6.29 + clear 6.29) | presenter thread, GPU at ≥600 MHz |
| Display scanout | 6.29 MB / refresh (constant ~377 MB/s) | from the `sbuf`s |
| **Total per drawn frame** | **~25.5 MB + scanout** | |

### 1.3 The path with shader None and `kms.rgb565` (the same comparison the RGB565 round measured)

`want16` becomes true when no shader draws (`frontend_kms.cpp:2436`), `Display::make16` makes the RGB565 twins,
`emu.set_rgb565(true)` switches the 2D engine's writers (`emu.cpp:1520-1528` → `GPU_Banana.cpp:109-129`, self-test at
`Rgb565SelfTest`, `GPU_Banana.cpp:825-900`). The 4x NEON writers pack the 6-bit channels directly into 5/6/5
(`Load16P`/`Pack16`, `gpu2d/GPU_Banana.cpp:608-663`; with `kms.grid_cpu` also `Load16GP`, `GPU_Banana.cpp:517-566`).
No GPU pass, no `sbuf`, GPU idle (floor released): the presenter only waits the 2D fence and commits
(`frontend_kms.cpp:1234-1241`).

| Producer | Bytes | Note |
|---|---|---|
| 2D thread → slots | ~1.6 MB (top) + ~0.05-1.6 MB (bottom) | RGB565 |
| Gengis | 3.15 MB | unchanged |
| GPU pass | 0 | GPU idles, no floor |
| Display scanout | 3.15 MB / refresh (~189 MB/s) | from the 16-bit slots |
| **Total per drawn frame** | **~4.9 MB + scanout** | ≈ **5x less** than the shader path |

This is measured, not just argued: `kms.rgb565` at 4x cut the 2D thread's CPU per frame 13% (8.3-8.9 → 7.2-7.6 ms)
and max temperature 68-70 → 68 C in MKDS (docs/PERF.md "4x frames as RGB565"); at 3x, all-core CPU −2..12% and the
2D thread −10..16% in dsreal (docs/PERF.md dsreal rows). The DS colour itself is kept exactly (5/6/5 truncation of
expanded 6-bit channels; only the 3D layer's and master brightness's odd red/blue levels lose their lowest bit,
`GPU_Banana.cpp:602-618`).

So **the shader pass is ~20 MB/frame of DRAM traffic, an 8+ ms GPU+presenter serialization, and a 600 MHz GPU
clock** stacked on top of a frame path that runs fine without it. In fast-forward (35 drawn fps) that is ~660 MB/s
of avoidable DRAM traffic plus the GPU's power on a SoC that trips 70 C after 40-80 s — the trip is what caps FF
today (docs/mk4x/HANDOFF.md: "bytes per frame are the lever, not cycles").

### 1.4 The 2D thread's own work for a top-screen line at 4x (3D + 2D over/under it)

Per DS line of unit A where BG0 shows the 3D layer (Pokémon White's overworld), on `bananads-2d`
(`gpu2d/GPU2D_Banana.cpp:2950-3112`, `DrawScanlineFrom`):

- **PrepareSplit** (`GPU2D_Banana.cpp:2430-2490`): builds the painter's step list (per priority 3..0, each drawn BG
  then the sprites of that priority, ≤ 8 steps), finds the start layer, and composites the steps **below** the 3D
  step into `BelowTop/BelowSec` and the steps **above** it onto zero into `AboveTop/AboveSec` — two `CompositeAny`
  passes over the non-3D steps, once per DS line (256 px each). Per-layer work before this: each BG's
  `DrawBG_Text/Affine/Extended/Large` into its 256-px layer line, `ApplyWindow` per layer under windows
  (`GPU2D_Banana.cpp:3052-3059`), the sprite line's `ResolveSprites`, and `MakeWin3D` (the window's BG0 bit as the
  3D step's mask, `GPU2D_Banana.cpp:528-545`). **These parts scale with the number of 2D layers** (and with windows
  and sprites); the 3D step itself costs nothing here (raw path, `Raw3D`, `GPU2D_Banana.cpp:3021-3033`).
- **16 composites, one per quarter** (`CompositeSplit`, `GPU2D_Banana.cpp:2493-2516`): each quarter's 3D line
  (1 KB, read from Gengis's own rows via `render.3d_share`/`render.3d_wait2d` — `gengis_renderer.h:97-113` points
  into `Out`; the emulator's thread copies nothing in the default config, `gpu2d/GPU_Banana.cpp:1427-1445`) is
  slotted between `Below` and `Above`, masked by `Win3D`. ~10 NEON instructions per 4 px, per quarter → **fixed
  per pixel**: ~8k instructions per DS line.
- **Effects per quarter** (`CompositeTo` → `EffectsPassNeon`/`BrightnessPassNeon`, `GPU2D_Banana.cpp:3137-3189`,
  `2564-2648`): alpha/3D/sprite blending (`VBlendN`), brightness (`VBright`), windows — **fixed per pixel**,
  ~1.6-1.9k instructions per quarter → ~28k per DS line. This is where Pokémon White's blending and brightness
  land, and it runs 16x per DS line because the second blend target is the 3D layer, which differs per quarter.
- **EmitAN** (`gpu2d/GPU_Banana.cpp:1075-1116`): four `WriteZipN<4>` rows — master brightness (in the writer when
  `HiLines == 1`), 6→8-bit expansion (`Expand6`), zip 4 quarters per row, **16 KB stored** to the slot. The M3
  profile of MKDS at 4x: `WriteZipN<4>` 2.5%, and on the bottom screen `WriteRepN<4>` **9%** of the 2D thread
  (docs/PERF.md "The 2D engine at 3x/4x").
- The bottom screen (static 2D menu): unit B's line cache (`render.2d_skip`, `DrawBCached`,
  `gpu2d/GPU_Banana.cpp:1594-1632`) hits ~99% of lines on static screens (HeartGold's menu 99.4%, docs/PERF.md P7),
  and `render.2d_out_skip` then skips `EmitB` for rows the slot already holds (`OutSkipB`,
  `gpu2d/GPU_Banana.cpp:1675-1708`): after the first drawn frame the bottom slot is written only where the menu
  changes. MKDS 4x: rows not rewritten 51,648 → 83,636 with the sprite-content key (docs/mk4x/M3.md final).

M3's profile of the 2D thread's own share at 4x (MKDS, shader None): 72% of a core, ~35% of it helping with Gengis
bins; its 2D part: DrawBG_3D 11.4% + ApplyWindow 3.2% (windows on, before the raw-3D fix), WriteRepN<4> 9%,
WriteZipN<4> 2.5%, compositing/effects ~6%, DrawBG_Extended 3.8%, sprites ~4% (docs/mk4x/M3.md). Pokémon White's
numbers will differ; the device gives them with `prof.hz` + the `[2d]` exit lines.

**Bytes per top-screen DS line:** read ~16 KB of 3D rows + ~4 KB of split/layer buffers (L2-resident), write ~3 KB
internal + **16 KB to the slot**. The DRAM-visible part is the slot stores.

### 1.5 What could be cached when only the 3D layer changes (question 2's core)

The split makes the answer clean. `BelowTop/BelowSec/AboveTop/AboveSec/Win3D` (and the effect constants
`BlendCnt/EVA/EVB/EVY`, `WindowsOn`, `WindowMask`, `needSecond`) **do not depend on the 3D layer at all** — they are
a pure function of the 2D registers, the BG/OBJ memory copies, the sprite line and the palette conversions, exactly
the input set unit B's line key already captures (`LineKey`, `gpu2d/GPU_Banana.h:219`, and `SprSnapSame`
`GPU2D_Banana.cpp:2902-2928`). So:

- **Cacheable, pixel-identical by construction:** per DS line, the 5 buffers + masks + effect constants, keyed like
  unit B's key (registers-with-Prepare-flags + `GenBNoObj`-style memory generation + sprite-line snap). On a hit:
  skip every `DrawBG_*`, `ApplyWindow`, `ResolveSprites` and both `PrepareSplit` composites; still run the 16
  `CompositeSplit` + 16 effects + `EmitAN` (those need the 3D pixels).
- **Not cacheable:** the "2D-over-3D" result itself. Where BLDCNT blends (second target includes the 3D layer or
  sprites over it), every output pixel needs that quarter's 3D colour — a cached composite would go stale with every
  3D frame. The split stack with its per-pixel alpha structure *is* the right cache unit, exactly as the question
  hypothesizes; the brightness-only case (`needSecond == false`) could additionally cache the effects output of the
  pure-2D pixels, but the effects pass is per-quarter anyway and cheap — not worth a second key.
- Cost when it hits, from M3's MKDS profile: the skippable part is the per-layer work + split composites
  ≈ DrawBG_* 15.2% + ApplyWindow 3.2% + ~half of the ~6% compositing ≈ **~20% of the 2D thread's own work**, at
  unit-B-like hit rates (MKDS's remaining unit B misses were register churn — 66,241 register misses — so the key
  must watch registers and the device must confirm the hit rate with a counter like `StatSkipped`).
- Size: 4x1 KB split buffers + 1 KB `Win3D` + 256 B `WindowMask` + key ≈ 5.3 KB/line ≈ **~1 MB for 192 lines**.
- Note quarter 0 is `Output2D[0]` (display capture reads it) and `dstOverride` already exists
  (`GPU2D_Banana.cpp:2950`), so the cache can live beside `HiOut` without touching the output layout.

### 1.6 Fast-forward's undrawn frames (question 4)

In an undrawn frame (`Emu::set_draw_frame(false)`, `frontend_kms.cpp:2475-2478`):

- **The 2D engine does almost nothing.** `DrawScanline` returns before any snapshot, copy-log record or job
  (`gpu2d/GPU_Banana.cpp:1305-1312`: `if (!DrawFrame) return;`). The only exception is `DrawSprites(0)` at VCount
  262 (`GPU.cpp:1179`), which still runs (`gpu2d/GPU_Banana.cpp:1525-1530`): the next drawn frame's line 0 reads the
  sprite line prepared *before* it, so one sprite job per undrawn frame keeps that hand-over — PrepareSprites'
  snapshot, its copy-log records, one `DrawSpritesFrom` on the 2D thread. No 3D line copy (the 16 KB per line only
  happens for drawn lines, and with the defaults it isn't a copy at all — see 1.4).
- **Gengis does nothing:** `set_lazy_3d(ff != 0)` arms LazyStart (`frontend_kms.cpp:2390`,
  `gengis_renderer.cpp:682`); the frame's picture starts only when a 2D line asks for it
  (`QuarterRow` → `StartPending`, `gengis_renderer.h:102-107`).
- What the emulator's thread still pays per line is melonDS's own per-line work — `UpdateRegistersPreDraw/PostDraw`,
  `UpdateWindows`, `CheckDMAs` (`GPU.cpp:1157-1191`, `1260-1264`) — which is emulation (the games' mid-frame
  register side effects) and cannot be skipped, plus the dirty-bit setting inside the JIT's store paths
  (`VRAMDirty_*`, `PaletteDirty`, `OAMDirty`), which is where the frame's changes are recorded.

**What the next drawn frame then does:** its line 0's `PrepareScanline` derives all six VRAM tracking sets over
everything that changed during the skipped frames and `CopyDirty`s every dirty 512-byte block into the engines'
copies through the copy log (`GPU2D_Banana.cpp:2793-2862`), copies palette halves and OAM when dirty
(`GPU2D_Banana.cpp:2864-2883`, `1491-1538`), and line 0 draws from the copies as of its own time. Each later line
applies only its delta (`ApplyLog` up to the job's `LogEnd`, `gpu2d/GPU_Banana.cpp:1982-2009`).

**What the copy log guarantees:** each drawn line is drawn from bytes as they were *at that line's time* — a
line-granular snapshot built from ordered `{dst, len, bytes}` records, applied in order before each job. This is the
thing a "read memory as it is" drawn-frame path would break: Pokémon (like most games) rewrites palettes, OAM and
tile VRAM mid-frame; drawing line 150 from end-of-frame memory would show line 150 with line 190's palette. The
guarantee is what makes `render.2d_thread` pixel-identical (checked, docs/PERF.md "2D off the main thread").

**Could a drawn-frame-only path avoid more?** No: the design *is* a drawn-frame-only path. Undrawn frames cost the
dirty-bit bookkeeping plus one sprite job; nothing else scales with them. Copy-log bytes per frame: 13-28 KB on the
stress ROMs (docs/PERF.md P-round 1); Pokémon White's number is on the device — the `[2d]` exit line prints the
total MB through the log (`gpu2d/GPU_Banana.cpp:1916-1920`); divide by `frames_run` (or log it per drawn frame once,
a one-line counter next to `StatLogBytes`).

---

## 2. Proposals, ranked by expected gain per unit of risk

### P1. `kms.color_cpu`: nds-color applied by the 2D engine's NEON writers, the GPU pass dropped (the `kms.grid_cpu` pattern, generalized to a per-pixel colour shader)

**What.** A new setting `kms.color_cpu` (`off` default | `on` | `force`). When `kms.shader` names a shader that is a
pure per-pixel function of the input colour at the current scale (nds-color at 4x is 1:1: no geometry, no
letterbox; the same holds for ds-crisp-color and the other generated `*-color` twins at integer scales), and the
setting is on, then:

1. At the first frame, initialize GL as today (`shader_init`), but instead of using the program per frame, run one
   **calibration pass** on the GPU and derive the 2D engine's tables from its readback, exactly as
   `shader_grid4_lut` does for the grid (`src/shader.c:535-591`).
2. Hand the tables to the 2D engine (`BananaSetGrid4`'s pattern, `gpu2d/GPU_Banana.cpp:188-205`) and mark the
   frame `gridded[s]`-style so the presenter skips the pass — the skip logic already exists:
   `frontend_kms.cpp:1234` (`pass = shader_on && !gridded[s] && !is16[s]`) and the floor release at
   `frontend_kms.cpp:1241`.
3. The colour function is applied where the grid is: in `Load16` and its RGB565 packing, i.e. a
   `Load16C<mode>` beside `Load16`/`Load16GP`/`Load16P` (`gpu2d/GPU_Banana.cpp:384-393, 517-566, 620-630`), used by
   `WriteZipN<4>`/`WriteRepN<4>`/`WriteZip4PNeon`/`WriteRep4PNeon` (and `Fill`, `OutputDisplayNeon`) at 4x.

**(a) The math in the NEON output stage.** The function is per channel
`out = round(G(clamp(0.89 * Σ_j m_oj * pow(in_j, 1.91))))`, G = `pow(·, 1/1.91)`, m rows summing to 1, and one
column-negative pair (−0.125) so the intermediate can go negative before the clamp. Every input byte the shader can
ever see is `Expand6(c)` of a 6-bit channel (all 2D paths, blending, brightness and the 3D layer produce 6-bit
values: `Bright6` stays ≤ 63 by construction, `VBlendN` clamps to `0x3F`, `GPU_Banana.cpp:181-232`,
`GPU2D_Banana.cpp:2521-2554`) — **64 values per channel**. Pipeline, all table-driven, per 16 pixels:

- **Linearise, per channel:** `L[c] = Q16(pow(e(c)/255, 1.91))` — 64-entry u16 tables (as lo/hi byte pairs for
  `vqtbl4q`), 384 B total. The darkest nonzero linearised level is `pow(4/255, 1.91) * 65536 ≈ 23`, so Q16 keeps
  the dark end representable (Q8 would round it to 0 and cost 3-4 output levels there — this is the trap).
- **Matrix + lum, fixed point:** coefficients `m'_oj = 0.89 * m_oj` in Q12 (s16); `vmlal_s16` of `L` (s16 lanes)
  into s32 accumulators; `vqshrun` to a Q16 intermediate `v16 ∈ [0, 65535]` (it can't exceed 0.89). Errors:
  coefficient rounding ≤ 0.5/4096 → ≤ ~19 Q16 units summed → ≤ 2.9e-4 of `v` → at the darkest visible level
  (v ≈ 2.8e-4, output slope ≈ 26 levels per unit-v) that is **≤ 0.008 levels**; at v = 1 the slope is 0.52, giving
  ≤ 1.5e-4 levels. Negligible.
- **Encode, per channel: a 256-segment slope/offset table.** `seg = v16 >> 8` (256 segments of Δv = 1/256),
  `out = O[seg] + (S[seg] * (v16 & 255)) >> 8`, O u8/S u16 tables (1.5 KB). The chord error of a segment is
  `|out''|·Δv²/8`; worst case is the darkest segment: |out''| ≈ 2.3e5 at v = 1/256 → **0.44 levels < 0.5** (the
  uniform-64-segment variant gives 0.63 — fails; 256 uniform segments pass; non-uniform (log) segments also work if
  a CLZ-based index is preferred). Index 8 bits → two `vqtbl4q` + two selects per table per channel.
- Total ≈ 80-100 extra NEON instructions per 16 output pixels vs today's ~12 (load, Expand6, pack): the output
  stage's ALU grows ~6x. Per drawn frame at 4x that is **~4-5 ms per screen, ~7-10 ms both screens** of extra
  2D-thread arithmetic *if it were ALU-bound* — but the stage today is store-bound (16 KB/line of `vst4`), and much
  of this ALU fills the store stalls; the real increase must come from the device (`top -H bananads-2d`, `kms.stats`).
  In FF only drawn frames pay it (~35/s → ≤ 0.35 core added, ~0.3 at 30 fps normal speed).
- **Tables derived from the GPU, not from CPU floats.** Mali's `pow` is not correctly rounded (fp16 if the shader
  is mediump, ~2⁻¹¹ relative; highp fp32 ~1e-6). Two consequences: the CPU curve should be seeded from real math but
  the **encode table should be rebuilt from the calibration readback** — every sample (input triple → GPU byte)
  also yields the CPU's own `v16` for that channel, so `O/S` per segment can be fitted to the GPU's own bytes
  (majority per segment), which removes the GPU-vs-real delta from the equation; and the final arbiter is the proof
  below, not the error bound. If `nds-color.frag` is highp, the real-math tables alone will nearly always pass.

**(b) The self-test: a complete proof on this device in one pass.** The reachable input space is exactly
**64³ = 262,144 triples** (5-bit 2D palette colours expand to the 32 even 6-bit values per channel; blending,
brightness and the 3D layer supply the odd ones — a pure-2D screen reaches 32³ = 32,768, the proof covers it by
superset). One 1024x768 pass holds 786,432 pixels ≥ 262,144 triples: build the picture so pixel i < 262,144 is
triple `(i&63, (i>>6)&63, (i>>12)&63)` (the grid test's construction at triple granularity, `shader.c:545-550`).
Draw it through the file's program, `glReadPixels` (3 MB), and compare all 262,144 composed results — a few ms of
CPU. All equal ⇒ the CPU path gives the GPU's bytes for **every input the game can ever present**, on this GPU,
driver and shader build (re-run at every `shader_init`; ~one frame of GPU time). Compare the readback of two
consecutive passes once for determinism, as `fast_check` does per size (`shader.c:480-527`). This is exactly the
philosophy that made `kms.grid_cpu` accepted: "the tables are the GPU's own output … no float rounding is guessed on
the CPU" (`frontend_kms.cpp:980-987`, M4: 0 of 2,359,296 bytes disagreed).
Note the test must run against the XRGB8888 frame format; for the RGB565 mode, verify the packed variant the same
way `Rgb565SelfTest` does (`GPU_Banana.cpp:825-900`), since `kms.rgb565` re-engages once `shader_live` clears
(`frontend_kms.cpp:2436`).

**(c) The fallback.** If any of the 262,144 colours differs: `on` keeps the GPU pass as today and logs like
`shader_grid4_lut` does (`"%ld bytes … disagree"`, `shader.c:583`), with the count and max deviation. `force` turns
the CPU path on regardless and logs "not byte-exact on this device: N of 262144 colours differ, worst ±d levels" —
an explicit setting that says what it changes (rule 2/3 compliant; at most the handful of darkest colours should
differ, given (a)). No silent near-match mode.

**(d) The saving.** Per displayed frame, vs today's nds-color path:
- DRAM: the pass's ~18.9 MB disappears; and with `kms.rgb565` re-engaging, the 2D writes and the scanout halve
  (6.29 → 3.15 MB written, 377 → 189 MB/s scanout): **~25.5 MB → ~4.9 MB per drawn frame**, i.e. ~880 MB/s less
  DRAM traffic in FF. This is the lever HANDOFF.md asks for ("bytes per frame").
- GPU: no pass → `gpu_floor` released (600 MHz held today only while a shader draws); the GPU idles, its clock and
  power drop — directly against the 70 C trip that caps FF at 4x.
- Presenter: the pass off the thread (M4: presenter 11.7% → 6.4% with grid_cpu; nds-color's ms on the device via
  the `[kms] shader` line), plus no `glFinish` stall and no `kms.pace_phase` constraint (it becomes a no-op,
  `pl_pass = 0`, `frontend_kms.cpp:1237`).
- 32-bit → RGB565 frames: same 13% 2D-thread reduction the RGB565 round measured at 4x.
- Costs: the 2D-thread ALU above; ~2 KB of tables (L1-resident); the known screenshot difference — F + L2 shots,
  the menu's grab and savestate `.pic`s contain the colour, the precedent being grid_cpu's grid-in-screenshots
  (M4, "Known difference").

**Exactness class:** *needs a check* — exact on the device once the 262,144-colour proof passes byte for byte
(stronger than the grid's per-byte proof: it covers the whole input space, not a per-byte factorization); the
RGB565 variant additionally carries `kms.rgb565`'s own documented r/b lowest-bit truncation, which today's
shader+32-bit path does not have — so relative to the user's current panels it is byte-identical only in the 32-bit
sub-mode, and the RGB565 sub-mode is the same change `kms.rgb565` already makes (a setting that says so).
**A/B:** `kms.color_cpu=on` vs `kms.shader=nds-color`, PIN=1, `kms.stats` windows, `top -H` for bananads-2d /
presenter, SoC temperature and time-to-70 C, audio tap gate; `[kms] shader` ms line for the pass cost it removes.

**Risk.** The 2D thread gaining 0.2-0.35 of a core in FF while all four A55s are busy; mitigations if the A/B says
so: apply the colour only on written rows (out_skip already skips most bottom rows), or fall back to the GPU pass
for the bottom screen only (its pixels are static — the pass there is pure re-work). The proof failing on a dark
cluster (fp16 GPU noise): the readback-fitted encode table of (a) is expected to absorb it; `force` remains.

### P2. Unit A's split-composite line cache: `render.2d_skip`'s key extended to the 3D lines

**What.** In `BananaRenderer2D`, keep per line the `PrepareSplit` products (`BelowTop/BelowSec/AboveTop/AboveSec`,
`Win3D`, `WindowMask`, and `BlendCnt/EVA/EVB/EVY/effect/needSecond`), keyed by the unit-B-style key (registers with
Prepare-flags, a memory generation counted from the copy-log records that touch unit A's copies, the sprite-line
snap `SprSnap`, `CacheEpoch`). On a hit at a 3D line, skip the per-layer draws, `ApplyWindow`, `ResolveSprites` and
both split composites; run only the 16 `CompositeSplit` + effects + `EmitAN` (`gpu2d/GPU2D_Banana.cpp:3084-3111`
insertion point; the existing `DrawBCached` is the template, `gpu2d/GPU_Banana.cpp:1594-1632`).

**Exactness:** *exact by construction* — the cached buffers are a pure function of the key's inputs (same argument
as `DrawBCached`, docs/PERF.md P7), and nothing in the key involves the 3D rows, so any 3D animation stays correct.
Add a `render.2d_verify` check that redraws the hit lines the reference way (`Banana2DVerifyCount(5, …)`).

**Mechanism and gain:** removes the part of a 3D line that scales with the 2D layer count. From M3's 4x profile:
DrawBG_* ~15% + ApplyWindow 3.2% + ~half the compositing ≈ **up to ~20% of the 2D thread's own work** at a high hit
rate; in FF that time goes back to the Gengis bins it already helps with (the M3 pattern: 2D −18 points of a core
→ +0.9-2.6 fps). Pokémon White's overworld top screen (BG text/vector layers over 3D, mostly static per line while
walking) should hit well; MKDS's 66k register-miss warning says the hit rate must be measured, not assumed.
**A/B:** the setting (`render.2d_skip_a`, default off), `[2d]` exit counters (hits/miss reasons like unit B's),
`kms.stats` windows, `render.2d_verify` on.
**Memory:** ~1 MB (5.3 KB x 192 lines). **Risks:** key churn from per-line register writes (OBJ mosaic lines are
always drawn, as unit B does); `WindowMask` staleness covered by the registers' flags.

### P3. Unit A row skip (`EmitA` out_skip) on top of P2, for static top screens

With P2's cache a unit-A line gets a version number like unit B's `VerB`; `OutSkipA` then skips the 16 KB
`EmitAN` store for rows whose slot row already holds the same version + brightness + display bit (the exact
`OutSkipB` mechanism, `gpu2d/GPU_Banana.cpp:1675-1708`, extended to `BaseA`). Worth little in Pokémon White's
overworld (the 3D animates → top rows change) but removes most top-screen writes in map/menu/pause screens and in
games whose top screen is 2D-only. *Exact by construction*, same invalidation set (unit A rows are already forgotten
per line, `GPU_Banana.cpp:1754`). Small; do after P2 if the `[2d]` counters show static top screens matter in this
game.

### What this area needs from the device (counters that decide)

- Pass cost and overlap: `[kms] shader: %.1f ms a frame` (`frontend_kms.cpp:2963-2965`), `kms.lowlat_trace`'s
  take→ready, `prof.thread = present` (Mesa/ioctls/libc shares, M4's profile method).
- 2D thread shares: `prof.hz` on the emu thread + `top -H bananads-2d`; the `[2d]` exit lines (jobs, copy-log MB,
  waits, unit B cache, out_skip rows, miss regions) — P2 needs the same counters for unit A.
- `render.2d_verify` for any pixel-level change (it exists for raw3d-win, emit, b-cache, rgb565; add one per new
  path). `render.gengis_stats` for the 3D side the freed time flows into.

---

## 3. Dead ends considered

1. **Plane-scaling the bottom screen to kill `WriteRepN<4>`** — VOP2's upscaler is bilinear/bicubic, not nearest:
   not today's pixels (M3/M4 measured and dropped, docs/mk4x/M4.md "Item 2").
2. **Caching the finished 2D-over-3D line** — needs the quarter's 3D colour wherever blending touches the 3D layer;
   stale with every 3D frame. The split stack (P2) is the cacheable form.
3. **A runtime 64³ table for nds-color** — 262,144 entries can't be indexed by `vqtbl` (6-bit) and would stream
   ~3 MB/line from L2; the two-stage per-channel pipeline (P1a) is the practical shape. The 64³ pass is for the
   *proof*, not the runtime.
4. **Emulating Mali's `pow` bit-for-bit in software fp16** — needless: the readback proof makes the GPU's own bytes
   the reference; fitting the encode table to the readback absorbs the rest.
5. **Skipping the Prepare*/copy-log on undrawn frames** — already done (`DrawFrame` guard, `GPU_Banana.cpp:1311,
   1529`); the remaining per-line cost there is melonDS's register/window/DMA work, which is emulation.
6. **Reading live VRAM at draw time instead of the copy log** — not exact; games change palette/OAM/VRAM mid-frame,
   and line-granular snapshots are precisely what the log guarantees (1.6).
7. **A GL_NEAREST fast twin for nds-color (`kms.shader_fast`)** — at 1:1 `GL_LINEAR` already returns the exact texel
   (weights 0/1); there is nothing to save, unlike ds-grid-2x's per-pixel uniform math. Superseded by P1 anyway.
8. **One combined pass for both panels** — the two slots are separate dumb buffers; a 2048x768 framebuffer pair or
   same-attachment multi-view is a driver-side change for a pass that P1 removes entirely.
9. **Dropping `kms.shader_clear`** — saves a 3 MB write but the tile GPU then reads each target's old contents back
   first (`shader.c:461-467`): net worse; already default on.
10. **AFBC scanout buffers** (HANDOFF lead) — dumb buffers can't be AFBC; it needs GBM/EGL client buffers and a
    render node in the KMS path, a frontend rewrite out of this area's scope. P1 removes more traffic with none of
    that.
