# P2 implemented: unit A's split-composite line cache (`render.2d_skip_a`), P3 assessed
> **Status (the coordinator, after the handheld's runs): `render.2d_skip_a` on by default.** On the RG DS Plus:
> `render.2d_verify` redrew the cache's 65,536 lines of a 30 s run the reference way, 0 differ; the 3D layer's checksums
> (33 windows) and the sound tap of a fast-forward run (45 emulated seconds) are the baseline's with it on. In
> `.ref/bds-perf` `rel` (0019 of the Buildroot patches; on by default in a later commit of that branch).

Worktree `E:\bananaos\.ref\bds-2dcache\bananads`, branch `perf-2dcache` (at 5245a84, the commit the device's
0.8.0.4 was built from). Builds `dcache` (cross, aarch64, PGO+LTO) and `host-dcache` (x86-64). Nothing is pushed.

## What was built

The setting **`render.2d_skip_a`** (default **off**: the old behaviour), in `docs/SETTINGS.md` next to
`render.2d_skip`. With it on and `render.2d_thread` on at `render.scale` 3/4 (and `render.2d_fast` on — the raw-3D
split compositing is the fast path's), unit A's lines that composite against the 3D layer are drawn from a line
cache of the split products, keyed exactly the way unit B's `DrawBCached` is, so a line whose 2D inputs are
unchanged since it was cached skips every `DrawBG_*`, `ApplyWindow`, `ResolveSprites` and both `PrepareSplit`
composites, and only the 16 `CompositeSplit` quarter composites, the effects passes and `EmitAN` run — the parts
that need the new 3D pixels.

What changed, in the code's own terms:

- `gpu2d/GPU2D_Banana.h:129-144`: `BananaRenderer2D::SplitSave` — one cached line's products (`BelowTop`,
  `BelowSec`, `AboveTop`, `AboveSec`, `Win3D`, `WindowMask`); `SplitCapture`/`SplitRestore`/`SplitQuarters`;
  `SplitWas` — the line `DrawScanlineFrom` just drew classified (1 split, 2 3D drawn without a split, 0 no 3D
  step), set at the three tails of `DrawScanlineFrom` (`gpu2d/GPU2D_Banana.cpp:2957, 3075, 3093, 3115`).
- `gpu2d/GPU2D_Banana.cpp:3141-3191`: `SplitCapture` (the products out), `SplitRestore` (the products back plus
  the split state: `SplitReady`, `SplitSecond` and `SplitWin` recomputed from the key's registers, which is where
  `PrepareSplit` derives them), `SplitQuarters` (the tail of the split path: quarter 0 into `Output2D`, quarters
  1.. into `HiOut`, each against its own 3D rows).
- `gpu2d/GPU_Banana.cpp:1646-1710`: `BananaRenderer::DrawACached` — `DrawBCached`'s counterpart for unit A: the
  same `LineKey` (registers with what `Prepare*` found changed, the sprite line, the memory generation, the
  epoch) built from job.Regs[0] over unit A's own copies; on a hit `SplitRestore` + `ScanlineState` +
  `SplitQuarters`; on a miss the normal `DrawScanlineFrom`, then the products kept if the line had a split
  (`SplitWas 1`). Lines without a split are never cached (`k.Valid = 0`) and counted (`StatANo3D` — no 3D step,
  `StatAPlain` — 3D step without split products); OBJ-mosaic lines are always drawn, as unit B's.
- `gpu2d/GPU_Banana.cpp:2101-2120`: `ApplyLog` counts `GenA`/`GenANoObj` — the copy log's records that change
  unit A's copies, byte for byte (`memcmp`, exactly like `GenB`), with the region counters
  (`StatGenRegionA`); the OBJ-VRAM/OAM records are excluded from `GenANoObj` the way `GenBNoObj`'s are, because
  the sprite line is compared by what it drew (`SnapKeys` mode, shared with unit B).
- `gpu2d/GPU_Banana.cpp:1592-1598`: `SprKeyA` — the sprite line's key, kept after `a.DrawSpritesFrom` like
  `SprKeyB` after unit B's.
- `gpu2d/GPU_Banana.cpp:1396-1403`: `SetAInPlace(false)` bumps `GenA`/`GenANoObj` — while display capture draws
  unit A on the emulator's thread, the capture writes unit A's copies directly without log records, so the
  generation must move or a line cached before the capture could hit after it.
- `gpu2d/GPU_Banana.cpp:1825-1828` (the insertion point, `ExecuteScanline`'s unit-A call), `:1955-1969` (the
  thread start: `SkipAing` latched at `SkipA && Sc >= 3 && Banana2DFast`, the arrays made), `:2025-2035` (the
  `[2d]` exit line: cache hits, misses by reason with the overlap convention, the no-3D/no-split lines, the
  memory changes by region).
- `gpu2d/GPU2D_Banana.cpp:134-139`: `render.2d_verify`'s sixth check, `a-cache` (`Banana2DVerifyCount(5, …)`).
  On every cache hit, `DrawACached` snapshots the cached pictures (quarter 0 and `HiOut`), draws the line again
  the reference way (`DrawScanlineFrom` into a scratch line) and compares every quarter — counted in a
  `[2d-verify] a-cache:` line.
- `src/emu.cpp:1287-1292`: the setting's plumbing in the `render.2d_*` block; `docs/SETTINGS.md` rows for
  `render.2d_skip_a` and the extended `render.2d_verify`.

Memory, measured (`sizeof` on the host): `SplitSave` 5376 B a line (4x1 KB split + 1 KB `Win3D` + 256 B
`WindowMask`) — 1,008 KB for the 192 lines, the report's ~5.3 KB/~1 MB. With it the keys (`LineKey` 224 B x192,
43 KB) and, in snap mode, the sprite snaps (`SprSnap` 1552 B x192, 291 KB): **~1.34 MB** total, allocated when
the 2D thread starts with the setting on.

## The exactness argument: the key's fields against every input the cached buffers depend on

The cached products are produced by `PrepareSplit`, `CalcWindowMask` and `MakeWin3D` from, and only from:

| Input of the products | Where the key covers it |
|---|---|
| The registers as of the line's own time (`LayerEnable`, `BGCnt` priorities, `BlendCnt`/EVA/EVB/EVY, window bits/coords/`WinCnt` and the carried `Win0Active`/`Win1Active` bit 1, mosaic sizes **and the mosaic line counters**, `DispCnt`, the prepare flags `PalBG`/`PalOBJ`/`PalBGStale`/`BGExtChanged`/`OBJExtChanged`/`OAMRebuild`) | `LineKey.Regs` — the whole `Banana2DRegs` compared byte for byte. The per-line register writes games make in HBlank (scrolls, window edges) land in that line's own job snapshot, and each line index has its own key |
| The BG/OBJ memory the layer lines were drawn from (VRAM flats, BG/OBJ extended palettes, the palette halves) and the OAM behind the sprite table | `LineKey.GenScan` — `GenA` counts the copy-log records that change unit A's copies **only when their bytes differ** (`ApplyLog`'s `memcmp`, `GPU_Banana.cpp:2112`); a record with identical bytes leaves the generation, and identical bytes need no redraw. In snap mode (the 3x/4x default with `render.2d_out_skip`, `SnapKeys`) it is `GenANoObj`, which leaves out the OBJ-VRAM and OAM records because the sprite line is covered by content, below |
| The sprite line drawn before the scanline (`OBJColor`, `OBJLine`'s priority bits, `OBJWindow`, `OBJPrioPresent`, the extent, `NumSprites` — `PrepareSplit`'s OBJ steps read exactly these) | Non-snap: `LineKey.Spr` (`SprKeyA`: the sprite line's index, `GenA` at its time, its registers). Snap: `SprSnapSame` over `SnapA[line]` — the sprite line's drawn content (`OBJLine`, `OBJWindow`, attributes, extent, count), so OAM/OBJ-VRAM churn that draws the same pixels doesn't invalidate (`OBJColor`/`OBJPrioPresent` are functions of that content and of the OBJ palettes, which `GenANoObj` still counts) |
| The engine state made anew (reset, savestates, the copies rebuilt) | `LineKey.Epoch` — `BananaRenderer2D::CacheEpoch`, bumped by `Reset`, `UseCopies`, `Resync`; a resync's whole-copy records go through the log (`GenA`) and its `ExtPalsResynced` lands in the next line's `Regs` flags |
| Windows (`WindowMask`, `Win3D`) | `CalcWindowMask` is a pure function of the key's `Regs` (bits 13-15, coords, counts, the active state) plus `OBJWindow` (the sprite line: snap). Both are restored from the save on a hit; `SplitWin` is `WindowsOn ? Win3D : nullptr`, recomputed |
| Mosaic | BG mosaic is deterministic from `Regs` (`BGMosaicSize`, `BGMosaicLine`) and the BG memory — both in the key; OBJ X-mosaic rewrites the sprite line in place as it is drawn, so such lines are always drawn (`!Regs.OBJMosaicSize[0]`, as `DrawBCached`) |
| The palette conversions the products were built from (`PalBG256`/`PalBG16`/`ObjTable`/`BackdropLine`) | A prepare flag that orders a reconversion implies a copy-log record since the cached line, which moves `GenA` — unless the record's bytes were identical, in which case the tables are already what a redraw would convert. On the hit path `ScanlineState` applies the flags as unit B's does, so the engine's conversion state advances the same way |

What the key deliberately does not carry, and must not: **the 3D rows** — `PrepareSplit` never reads them (the
3D step is excluded from both `CompositeAny` composites; only its mask pointer, `SplitWin`, is kept, and it
points into the restored `Win3D`). And the inputs of the line's **emit**, which are not part of the products:
master brightness (`job.BrightnessA`), the display-FIFO/VRAM display line (`job.Display`), the emit's
display-mode bits and `ScreenSwap` — all fresh in the job every line; `EmitAN` runs on every line, hit or not.

So a hit's final line = the cached products + the 16 quarter composites against that line's own 3D rows + the
effects over the restored `WindowMask` with the key's own effect constants + the fresh emit: the same pixels the
reference path would produce from the same inputs. The one invalidation outside the log — display capture
writing unit A's copies directly while `AInPlace` — bumps the generations at `SetAInPlace(false)`.

Exactness class: *exact by construction* (the cached buffers are a pure function of the key's inputs, the same
argument as `DrawBCached`, docs/PERF.md P7), and checked: `render.2d_verify`'s `a-cache` redraws every hit line
the reference way and compares all 16 quarters — 0 differing lines on the PC (below); the coordinator's device
run does the same on the SoC.

## What was actually run, and what it gave

- Cross build `dcache` green (`build.sh dcache auto 12`, PGO+LTO, `BUILD_OK`, no warnings in the changed files);
  host build `host-dcache` green (`host-build.sh dcache`), `ctest` 9/9 passed (menu-cjk skipped — its CJK font
  isn't in this environment; nothing to do with the tree). Both rebuilt after the last edit; all runs below are
  the final binaries. The device binary is at `E:\bananaos\.ref\perf\push\dcache`.
- **The 4x pixel proof under qemu** (the aarch64 cross binary runs the device's own NEON paths under TCG;
  Pokémon White from the resume state, Gengis at `render.scale=4`, `render.2d_thread=on`, headless, 1500
  frames, both screens dumped every 50):
  - `render.2d_skip_a=off` vs `=on`: **audio byte-identical** (`cmp` of the sound dumps), **main RAM
    identical** (the per-frame hashes `diff` clean — the emulation did not change), **all 30 dump pairs
    identical** (`cmp`, 1024x768 x2 each — the pixels did not change).
  - `=on` + `render.2d_verify=on`: `[2d-verify] a-cache: … 0 differ` — every cache hit (287,807 lines) was
    redrawn the reference way and compared across all 16 quarters; the counter logs at 64k multiples, the last
    line reads `a-cache: 262144 lines checked, 0 differ`, and there is no `DIFFERS` line in the whole log.
    `raw3d-win` and `b-cache` likewise 0 differ at the same counts, and this run's audio/RAM/dumps are also
    identical to the `off` run's (the verify machinery doesn't disturb the output).
  - The counters (`[2d]` at exit): **287,807 of 288,000 unit-A 3D lines from the split cache (99.93%)** — the
    misses are the first frame's 192 `new/epoch` and 1 `registers`; `without a 3D step 0, 3D without a split 0`
    (every line of this scene is a split line); unit B's cache hit the same 287,807/288,000. The scene's 2D
    inputs are almost perfectly static (5.1 MB through the copy log over 1500 frames, ~3.4 KB a frame).
- **The PC headless runs** (x86-64, melonDS's software 3D at 1x, the IMPL-BRIEF scene, 1500 frames, both
  screens dumped every 50) — at 1x the split cache is disengaged (`SkipAing` needs `Sc >= 3`), so these prove
  the build and the plumbing change nothing, both 2D-thread ways:
  - my build with `render.2d_skip_a=off` vs the baseline tree (`bds-perf`, built as `host-base`): audio
    identical, RAM identical, 30/30 dumps identical;
  - `off` vs `on` (2D thread off, its 1x default): audio, RAM and 30/30 dumps identical; the `[2d]` exit lines
    correctly show no unit-A line (the cache is off at 1x);
  - `off` vs `render.2d_thread=on`: audio, RAM and 30/30 dumps identical;
  - `on` vs `on` + `render.2d_thread=on` + `render.2d_verify=on`: audio, RAM and 30/30 dumps identical
    (at 1x the a-cache and b-cache verify checks don't run — fewer than 64k checks, nothing printed).
- Not checked here, said plainly: the device itself (the coordinator's runs below give the hit rate, the
  `top -H` gain and the verify on the SoC); ds2dtest does not exercise this path (its ROM never enables the 3D
  layer on BG0, and on the PC the split path needs Gengis, which is aarch64-only) — the White scene at 4x under
  qemu is the split-path cover; the AArch64 JIT's generated code is untouched (no melonDS changes at all).

## P3 (`OutSkipA`, static top screens): assessed, not built

The run's counters answer the prompt's question directly: in this game's field scene **not one line** lacked a
3D step (`without a 3D step 0`) and every line's output includes quarter composites that change with every drawn
frame — the top screen's rows are rewritten every drawn frame because the 3D moves. An `OutSkipA` on top of P2
would need to know the 16 quarter rows are unchanged to skip the 16 KB `EmitAN` store, and there is no cheap
key for that: hashing/comparing 16 KB a line costs what it saves. Where a top screen really is static (menus,
pause screens, 2D-only tops), the win is not P2-plus-out-skip but a **B-style whole-line cache for unit A's
no-3D lines** (`SplitWas == 0`, and the `sp == 2` lines whose 3D step is under a full layer — the output
doesn't read the 3D rows there either): cache `Output2D[0]`, keep a per-line version, and reuse `OutSkipB`'s
mechanism verbatim for `BaseA`. That is a small, self-contained follow-up — worth doing only if a device
`[2d]` counter shows a game whose unit A spends its frames with `without a 3D step` high (this scene: 0).

## The device runs that would confirm the gain

- The A/B: `--set render.2d_skip_a=on` against off (PIN=1, the White resume scene, `kms.stats`), watching
  `top -H`'s `bananads-2d` line and the SoC temperature; the drawn-frame path is the one measured (the 2D
  thread's 17.7 ms per drawn frame). Expected from the mechanism (M3's 4x profile: the skippable part ≈ 20% of
  the 2D engine's own work at unit-B-like hit rates; this scene hit 99.9% under qemu, but MKDS's 66k
  register-miss lesson stands: read the device's `[2d]` line, don't assume): on the order of 0.05-0.15 of a
  core off `bananads-2d` in fast-forward, which the freed time flows into Gengis's bins (the M3 pattern:
  2D down, fps up a little, less heat).
- The proof: `--set render.2d_skip_a=on --set render.2d_verify=on` (minutes of play) — `[2d-verify] a-cache`
  lines must show `0 differ`; any `DIFFERS` line is a bug, not a setting. The `[2d]` exit line gives the hit
  rate and the miss reasons for this game.
- With the coordinator's merge, the picture gate is the same as the user's own settings on/off.

## Commits

`perf-2dcache` @ **7177f0b** — "2D engine: unit A's 3D lines drawn from a cache of their split products
(render.2d_skip_a, draft: no issue number yet)", 6 files, +214/-5: `gpu2d/GPU2D_Banana.{h,cpp}`,
`gpu2d/GPU_Banana.{h,cpp}`, `src/emu.cpp`, `docs/SETTINGS.md`. Builds: `dcache` (cross,
`/home/qianj/ffwork/perf/dcache/bananads`, copied to `E:\bananaos\.ref\perf\push\dcache`) and `host-dcache`.

Post-merge (2026-12-19, the branch merged into `perf` as b4569e1; the `/tmp` wipe touched nothing of this —
all checks above had finished by 15:16): the merged binary (`push/dcache`, regenerated from the untouched
sources) against the verified White reference, `perf/qemu-run.sh` defaults, 600 frames — audio sha256
`f4a1e365…110b9` and ram sha256 `190842fd…06eaf3`, **both identical to the reference, with
`render.2d_skip_a` off and with it on**.

## The commands, for rerunning the checks

- Cross build: `SRC=/mnt/e/bananaos/.ref/bds-2dcache/bananads MELONDS=/mnt/e/bananaos/.ref/melonDS-perf bash
  /mnt/e/bananaos/.ref/perf/build.sh dcache auto 12`; host: `… host-build.sh dcache` (runs `ctest`).
- The qemu 4x runs (the split-path proof; the runner keeps the Pokémon White resume state and save per run, then:
  `qemu-aarch64 -L /home/qianj/ffwork/rootfs -cpu cortex-a55 <dcache>/bananads --frontend headless --set
  save.dir=… --set state.dir=… --set resume.on_start=on --set resume.on_quit=off --set wifi.dns=off --set
  core.arm9_mhz=133 --set headless.frames=1500 --set headless.audio_dump=… --set headless.ram_hash=… --set
  render.renderer=gengis --set render.scale=4 --set render.2d_thread=on --set headless.dump_dir=… --set
  headless.dump_every=50 --set log.file=… [--set render.2d_skip_a=off|on] [--set render.2d_verify=on]
  white.nds`; compare two runs with `cmp` (audio), `diff` (ram) and `cmp` per dump.
- The host runs: the IMPL-BRIEF headless scene with `--set headless.dump_dir=… --set headless.dump_every=50`
  and the `render.2d_skip_a` / `render.2d_thread` / `render.2d_verify` variations above. (Caveat learned here:
  compare two runs only after both have exited — a mid-run `cmp` sees a half-written dump and reports a
  difference that isn't one.)
