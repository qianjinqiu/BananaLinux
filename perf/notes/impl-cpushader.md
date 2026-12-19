# Impl: `kms.color_cpu` — nds-color applied by the 2D engine's writers, the GPU pass dropped
> **Status (the coordinator): not finished, not in the release.** The work stopped at a colour bug the agent had just
> found (the linearised luminance in Q16 overflows s16 in `vmlal_s16`, bright pixels come out black) and did not get to
> fix; nothing is committed (12 files in `.ref/bds-cpushader`). The GPU pass it would replace is not on fast-forward's
> path once `kms.ff_render=idle` is on: fast-forward is bound by the emulator's thread.

Part: proposal P1 of `2d-shader.md` (the fast-forward round, 2026-12-19). Worktree
`E:\bananaos\.ref\bds-cpushader\bananads`, branch `perf-cpushader` (at 5245a84, the 0.8.0.4 commit).

## 1. The setting

`kms.color_cpu` = `off` (the default) | `on` | `near`, read in `src/frontend_kms.cpp` beside `kms.grid_cpu`.
It applies only when all of these hold:

- `kms.shader` names `lcd1x-nds-color` (or `nds-color` — the built-in extracted from libdrastouch, the one the
  user's card runs; a user-made `nds-color.frag` would also load under that name, and the proof below still
  guards it: if its bytes are not the formula's, the CPU path is refused),
- the frames are drawn straight into panel-sized buffers (`dp.direct`, the Banana 2D engine, the display plane
  scaling), `render.scale = 4`, panels 1024x768 — the shader's pass is 1:1, a pure per-pixel function of the
  input colour,
- the frontend's proof passes (§3): the FILE's own shader program draws every colour the DS can hold twice, the
  readbacks agree (determinism, as `fast_check` does), and the CPU pipeline over the same picture is
  byte-identical (`on`) or within one level a byte (`near`; the count and the worst deviation are logged).

Anything else — other shaders, other scales, a failed readback, a nondeterministic GPU, the engine's own
self-test failing, the host builds (no GL at all) — and the behaviour is exactly as before: the GPU pass draws.
`off` (the default) never engages anything; every added branch in the 2D engine checks a flag that only the
frontend's proof can set.

The design follows `kms.grid_cpu` end to end: tables built at the shader's first frame on the presenter thread
(where `shader_init` runs), handed to the engine between frames with the 2D thread drained
(`BananaRenderer::SetColor` → drain + install + `Recalc16` + `OutputTouchedAll`), the frames marked per slot
(`colored[s]` beside `gridded[s]`), the presenter skipping the pass for them
(`pass = shader_on && !gridded[s] && !is16[s] && !colored[s]`), the GPU clock floor released at the first
coloured frame, `kms.pace_phase` left with nothing to steer (`pl_pass` stays 0, its check reads 0 and skips),
and `kms.rgb565` re-engaging while no pass draws (`want16` gains `|| color_now`) — so the frames are RGB565 and
the colour's only extra difference is the truncation `kms.rgb565` already makes and documents. The in-game
shader switch behaves as the grid's does: any menu action clears `color_req` (the CPU path unloads), the new
program is made, and the proof runs again if the new shader is nds-color again. A quirk inherited from the grid:
re-picking the *same* shader in the menu does not re-run `shader_init`, so the CPU path stays off until the
shader is re-made (switch to None and back).

## 2. What changed and why (the mechanism)

### 2.1 The colour pipeline in the 2D engine (`gpu2d/GPU_Banana.cpp`, `GPU2D_Banana.h`)

The shader's math per output channel is
`out = round(255 * pow(clamp(sum_j m_oj * L_j, 0, 1), 1/1.91))` with
`L_j = clamp(pow(byte_j/255, 1.91) * 0.89, 0, 1)` (lcd1x-nds-color: gamma 1.91, lum 0.89, the 3x3 mix with rows
summing to 1 and the one column-negative pair −0.125; its clamp never bites, pow(≤1)·0.89 ≤ 0.89). The
engine applies it where `kms.grid_cpu` applies the grid — in the output writers, as three tables seeded from
double precision:

- **Linearise** `ColorLin[64]`: Q16 of `pow(Expand6(v)/255, 1.91)`, one table for all channels (the lum lives in
  the mix, applied once as the shader does). Q16 because the darkest nonzero level is ~23 Q16 units — Q8 would
  round it to 0 and cost 3–4 output levels in the dark end (the report's trap).
- **Mix** `ColorMix[3][3]`: `0.89 * m_oj` in Q14. Q14 is the ceiling for `vmlal_s16` into s32: Q15's
  white-corner product (0.87·0.89·2^15·65535) overruns s32 and wraps the brightest colours to black. The
  accumulation is `+8192` before the `>>14` — rounded, not floor; the negative coefficient's underflow is
  clamped with the same saturating shift the NEON uses (`vqshrun`), and the mix's overshoot over 1.0 (row 0
  reaches 0.89·1.125 with blue 0) saturates at 65535 the same way.
- **Encode, exact.** The first design (a 256-segment slope/offset chord per channel, the report's P1(a) shape)
  turned out to be *wrong by construction*: `f(v16) = round(255·(v16/65536)^(1/1.91))` cannot be reproduced by
  a linear chord in fixed point — the fit's best error is ±1 for most segments and lands on the wrong side of
  rounding boundaries for 15% of all v16 values, which alone would blow the `near` budget before Mali's own pow
  noise is even counted. The encode now reproduces `f` **exactly for every v16** (`BananaColorBuild` verifies
  all 65536 per channel and refuses the colour otherwise):
  - v16 < 256 (the dark toe, where the curve bends like sqrt and chords are hopeless): a direct byte table
    `ColorDark`, indexed by v16 itself.
  - v16 ≥ 256: `ColorSeg[seg]` (the segment's start byte) plus the segment's **rounding boundaries** — the fracs
    where `f` steps — as a list of ≤6 bytes per segment (`ColorBnd`, measured maximum 6 across the whole curve;
    the build refuses deeper lists, so a changed formula can never turn this silently inexact). The output is
    the start byte plus one per boundary the frac passes: a compare chain, no multiply.

  Exactness of the encode is what makes `near` meaningful: the CPU's distance from the ideal formula is then
  only the fixed point's own v16 quantisation, i.e. colours whose ideal byte sits within the pipeline's ~±2 Q16
  units of a half-level boundary come out one level off — 2708 of 786432 channel-evaluations (0.34%), never
  more than one level (`tests/color_test.cpp` prints the count). This is the "fixed-point CPU pipeline can't
  follow it across rounding boundaries" the task anticipated; the task's "0 or a handful" for this count is not
  achievable at any fixed-point precision (it would need δ = 0), and the honest number is printed instead. On
  the device the proof against the GPU's own bytes decides, and `near` is the expected verdict there.

**The writers** (NEON, aarch64; beside `Load16GP`/`Load16P`): `Color16` does the whole per-16-pixel pipeline in
registers — Bright6 (the existing master brightness, before the colour exactly as the frame the GPU pass would
read is brightened first), mask to 6 bits, two `vqtbl4q` linearise byte-planes zipped to lanes, the Q14 mix as
`vmlal_s16` into s32, one saturating `vqshrun`, then the encode (the dark table, the segment byte, six boundary
compares, the dark/light `vbsl`). The 256-entry tables are indexed by an 8-bit segment as four 64-entry lookups
and an OR each (out-of-range indexes read 0). `Load16C`/`Load16CP` wrap it into the writers' shapes and
`WriteZip4CNeon`/`WriteRep4CNeon`/`WriteZip4CPNeon`/`WriteRep4CPNeon` are `WriteZipN<4>`/`WriteRepN<4>` and
their RGB565 forms with the colour in place of `Expand6` — no extra memory traffic, the stores unchanged.

The portable paths (x86 hosts, and the device's reference paths for display modes 2/3) get the colour as
`ColorPx6`/`ColorPx8` — the scalar form on a pixel — in `ZipNLine`/`RepLine` (fed the reference paths' expanded
bytes; `byte >> 2` is the 6-bit channel again, exactly), and `Fill` colours its constant once. `EmitAN`,
`EmitA`, `EmitB`, `EmitB32` dispatch to the colour writers beside the grid branches (colour and grid are
mutually exclusive by construction: one is armed only for ds-grid-2x, the other only for nds-color).

**Self-tests**: `BananaSetColor` runs `ColorSelfTest` — every one of the 64³ triples through the writers
(NEON's on aarch64, the portable `ZipNLine`/`RepLine` on any host) against the reference pixel coloured a pixel
at a time by the scalar form, the RGB565 writers against the 32-bit ones packed (`PackRow565`, as
`Rgb565SelfTest` does), and the brightness modes on lines of their own (the reference built from
`ColorBrightnessUp/Down` + `Expand`, which also cross-checks the NEON `Bright6` against the scalar). Any
mismatch leaves the colour off with a logged warning. `render.2d_verify` covers the new writers the way it
covers `kms.rgb565`'s: check 4 compares the RGB565 line in the buffer against the 32-bit writers' line packed —
both sides are the colour writers once the colour is on, so the P writers are checked against the 32-bit ones
on every line, exactly as before.

### 2.2 The proof (`src/shader.c`, `src/frontend_kms.cpp`)

`shader_color_proof(in, a, b, w, h)` (shader.c, beside `shader_grid4_lut`): uploads the test picture
(1024x768 RGBA), draws it through the file's program (`&slow` — never a fast twin), reads it back into `a`,
draws and reads again into `b`, and returns 0 only when both passes agree byte for byte (the GPU's colour is
deterministic). The frontend (in `shader_settings`, where the program is made, presenter thread) builds the
picture — pixel i < 64³ is the triple `(i & 63, (i >> 6) & 63, (i >> 12) & 63)` in 6-bit channels expanded as
the frame's bytes are (every value a frame can hold: 2D palettes, blending, brightness and the 3D layer are all
6-bit channels — the report's §2 P1(b) superset argument), the rest black; RGBA upload order, red first, as the
shader sees the frame's red byte — then compares the readback with `melonDS::BananaColorPx` over the same
picture and logs, e.g.:

    [kms] color_cpu: nds-color on the 2D thread: 262144 colours checked, 0 bytes differ (worst ±0)
    [kms] color_cpu: 214 of 262144 colours differ (worst ±1): the GPU pass stays      (when `on` fails)
    [kms] color_cpu: nds-color on the 2D thread: 262144 colours checked, 1231 bytes differ (worst ±1), within a level (near)

and the emulator thread installs on `color_req` (`[kms] color in the 2D engine: on (its writers checked against
the scalar pipeline over every colour)`), beside the grid's `[kms] grid in the 2D engine: on`.

### 2.3 The frontend wiring (`src/frontend_kms.cpp`, `src/emu.cpp/.h`)

`Emu::set_color_cpu(bool)` beside `set_grid4` (scale-4 guarded). In the frame loop: `color_req` handled beside
`grid_req` (installing with the 2D thread drained), `color_now` feeds `want16` (RGB565 re-engages), and every
taken slot is marked `dp.colored[s]`. In the presenter: `colored[s]` frames skip the pass, take/commit without
the draw-ahead path, release the GPU floor, and leave `pl_pass` 0 so `kms.pace_phase` has nothing to steer
around. F + L2 screenshots and the menu's picture contain the colour — the known difference, the same one
`kms.grid_cpu` has with its grid. The host builds have no KMS; `video_headless.cpp` logs
`[headless] kms.color_cpu: not here (no KMS, no GL): nothing changes` when the setting is on, so an A/B run on
the PC is plainly the same.

Costs: the writers' ALU grows (~9x the old Expand6 store-bound stage; much of it fills the store stalls); the
tables are ~9 KB (L1-resident: 2×64 B linearise planes + 3×(256 B dark + 256 B segment + 6×256 B boundaries) +
the scalar copies). The proof is ~a frame of GPU time and 9 MB of buffers once per `shader_init`; the engine
self-test is ~20 ms once at install (262144 triples × zip + rep + the scalar references), with the 2D thread
drained.

## 3. The exactness argument

- **Emulation is untouched.** The colour lives in the output stage of the Banana 2D engine (the writers), which
  the emulated machine never reads; nothing outside `kms.color_cpu`'s enabled path changed. With the setting
  off, all added code sits behind a false flag. Checked on the PC: audio dump and RAM hashes byte-identical to
  the baseline's over the Pokémon White headless scene (§5), screen dumps identical.
- **Pictures: a setting that says what it changes** (rule 2/3), default off. When enabled:
  - the encode is exact against the formula by construction (`BananaColorBuild` refuses otherwise),
  - the writers are exact against the scalar form over the whole reachable input space (the 64³ triples, all
    brightness modes, both output formats — `ColorSelfTest`),
  - the scalar form sits within ±1 of the ideal double formula everywhere (2708/786432 evaluations off by one,
    never more — the fixed point's rounding boundaries),
  - and the frontend proof makes the GPU the arbiter on the device: `on` engages only byte-identical, `near`
    only within a level, with the count logged. `near` is the expected verdict on this GPU (Mali's pow is not
    correctly rounded); `on` additionally requires the GPU's bytes to coincide with the ideal formula's.
- The RGB565 sub-mode adds the documented r/b lowest-bit truncation `kms.rgb565` already makes and documents.
- Nothing in emulation (JIT, scheduler, memory, GPU3D, SPU, DMA, melonDS tree) changed; MELONDS is built as is.

## 4. What was NOT checked

- The NEON writers' generated code and the proof's GL side run only on the device; on the PC they are compile-
  checked (the cross build) and logic-checked (the engine self-test covers the same table reads the NEON path
  makes, on the portable side). The device runs below close this.
- The proof's verdict on the actual Mali (which of `on`/`near` passes, with what count) is a device fact; the
  coordinator's runs decide.
- The 2D thread's cost of the colour writers at 4x (estimated ≤0.3 core in fast-forward) — device measurement
  (`top -H bananads-2d`, `kms.stats`).

## 5. What was run

- Host build `host-cpushader` (`perf/host-build.sh cpushader`, SRC = this worktree, BANANADS_KMS=OFF): green.
- `bananads-color-test` (new, `tests/color_test.cpp`, ctest name `color`):
  - `color: the writers passed their self-test against the scalar form` — the engine's writers over all 262144
    triples (on x86 the portable ZipNLine/RepLine colour paths, the same code the device's reference paths run).
  - `color: 262144 colours against the formula in double precision: 2708 off by one (0.34%, the fixed point's
    rounding boundaries), 0 worse (worst 0 levels)` — exit 0.
- `ctest` (both builds): all tests pass except `cpugov`, which fails identically on the PRISTINE baseline build
  under this box's load (other rounds' qemu/build jobs were running) — environmental, not this change; and the
  font-dependent `menu-cjk` skip that predates it. The colour test passes.
- Cross build `cpushader` (`perf/build.sh cpushader auto 12`, aarch64, Gengis, KMS, LTO, PGO): BUILD_OK; the
  binary is `perf/push/cpushader` (the aarch64 NEON compile of Color16 needed two narrowing-intrinsic fixes:
  `vqshrun_high_n_s32` and the `vqmovn_high_u16` high-half forms).
- Headless A/B (the brief's scene, 1500 frames, `render.renderer=soft`, `render.threaded=off`,
  `core.arm9_mhz=133`, the device's resume state), three runs of the same command — baseline `host-cpubase`
  (built from a `git archive` of HEAD = pristine 5245a84, isolating this part exactly), this worktree with
  `kms.color_cpu` off, and with it `on`:
  - `audio base vs mine: identical`; `audio mine off vs on: identical` (the raw SPU output, byte for byte)
  - `ram base vs mine: identical`; `ram mine off vs on: identical` (main RAM hash after every frame)
  - `dumps base vs mine: identical`; `dumps mine off vs on: identical` (both screens every 50 frames, pixel
    for pixel)
  - the `on` run logs `[headless] kms.color_cpu: not here (no KMS, no GL): nothing changes` and is identical
    to the off run.
- A host-link quirk worth knowing: on x64, melonDS's `jit.tsreg` branch (ARM_DispatchTs, defined only in the
  AArch64 linkage) is usually pruned by LTO; an incremental relink of this tree's `bananads` kept it once and
  failed with `undefined reference to ARM_DispatchTs`. A clean rebuild links (and the pristine tree relinked
  with these exact gpu2d files also links, so the sources are not the trigger). The colour-test target carries
  a guarded no-op (`tests/color_jitstub.cpp`, `!__aarch64__`) so its link never hits it.

## 6. The device runs that would confirm the gain

PIN=1 (`core.pinned_hz=1608`? — as the round's other A/Bs), Pokémon White from the player's resume state,
`render.scale=4`, `kms.shader=lcd1x-nds-color`, `kms.ff_speed=2`, `kms.fps=on`:

1. `kms.color_cpu=off` (the current path) vs `=on` and `=near`, one run each, `kms.stats` windows and
   `top -H` for `bananads-2d` and the presenter: the gain is the pass's disappearance — the `[kms] shader:
   %.1f ms a frame` line gone, presenter ~11.7% → ~6.4% (the M4 numbers for the grid; nds-color's pass is
   heavier), the GPU's clock floor released (`[kms] GPU at least ...` put back), and with rgb565 re-engaged the
   2D thread −10..16% and the scanout halved — the same levers the RGB565 round measured. Watch the SoC
   temperature and the time to 70 C (the trip that caps FF today), and the emulated fps (the emulator's thread
   is the bottleneck after the coordinator's `ff_render=idle`; the render threads' share decides how hot it
   gets). The verdict lines to look for: `[kms] color_cpu: nds-color on the 2D thread: 262144 colours checked,
   N bytes differ (worst ±d)` and `[kms] color in the 2D engine: on`.
2. Picture identity: F + L2 screenshots with `kms.color_cpu=off` (the GPU pass's output) vs `=on` —
   byte-identical expected if the proof passes `on`; with `near`, differences ≤1 level on the boundary colours
   (the log's count says how many). With `kms.rgb565` engaged (the default), compare against `off` +
   `kms.rgb565=off` for the colour alone, and against `off` + rgb565 for the whole shipping configuration —
   the 565 truncation is the second, documented difference.
3. If `on` passes the proof, prefer it; if only `near` passes, its log line is the record (count, worst ±1).
   If neither passes, the GPU pass stays and the log says so — the fallback is automatic.
4. `render.2d_verify=on` for a run: the rgb565 check now exercises the colour writers against the 32-bit
   colour writers packed; `[2d-verify] rgb565: ... differ` must stay 0.

## 7. Commits

Branch `perf-cpushader` (the worktree), nothing pushed. `perf/host-build.sh` (the shared harness repo, uncommitted)
gained the colour-test target additively, guarded so trees without the target build as before; the A/B and check
scripts are `perf/push/cpushader-ab.sh` and `perf/push/cpushader-checks.sh`.
