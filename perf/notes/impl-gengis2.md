# impl-gengis2: P3 (gengis_skipid), P4 (gengis_trimtrl), P2 (sharewalk: designed, stopped) — 2026-12-19
> **Status (the coordinator, after the handheld's runs): `render.gengis_skipid` on by default, `render.gengis_trimtrl`
> opt-in.** On the RG DS Plus, at normal speed with every frame drawn: `render.gengis_skipid=1` leaves all 30 checksum
> windows of the owner's scene the baseline's, and `render.gengis_verify` finds 0 differing units in 29,160 (with it
> on); it does nothing in that scene (0 units a frame: the translucent tint reaches every unit).
> `render.gengis_trimtrl=1` changes the picture by design: all 34 checksum windows differ from the baseline's, so it
> stays off by default. Neither moves fast-forward, which is bound by the emulator's thread (`kms.ff_render=idle`).
> In `.ref/bds-perf`: both on `rel` (0020 of the Buildroot patches).

Branch `perf-gengis2` in `E:\bananaos\.ref\bds-gengis2\bananads` (at 5245a84, the commit the device's 0.8.0.4 was
built from). Cross build name `gengis2` (`BUILD_OK`, no errors; the generated kernels and `kerngen.py` untouched).
Commits: `a21a0e7` (P3), `8605338` (P4). Files touched: `gengis/gx.c`, `gengis/gx.h`, `src/gengis_renderer.cpp/.h`,
`src/emu.cpp` (one `cfg_.num` line per setting, in the existing `GengisRenderer3D::` block — the only sane place to
read config; it sits ~320 lines from the coordinator's uncommitted `emu.cpp` work at `set_lazy_3d`/`render_idle`),
`docs/SETTINGS.md` (two rows).

Both settings default to the old behaviour. `src/gengis_renderer.cpp` also gained two counters on the
`[gengis-stats]` line: `skipid` (units/frame whose id memset is skipped or would be) and `px ... trl (N on the
context lines)` (translucent span pixels on a unit's two context lines — what P4 saves).

---

## P3 — `render.gengis_skipid` (default 0 = off): skip the translucent-id memset of units no translucent polygon reaches

### What changed (`gengis/gx.c`, `gx_render_sub`)

Today every unit whose frame has any translucent polygon memsets its whole id plane to 0xff
(`memset(ctx + GX_ID, 0xff, GX_CL * GX_W)` — 10,240 B at gx4e's 10-line context, ≤ 0.94 MiB/frame over 96 units)
before rasterizing the translucent polygons. The memset exists because the id bytes are read without being written
by every translucent batch: the kernels' "same id" test (`did = id_l[i]; if (did == P->pid ...) m = 0`, fused.c:159,
hrneon.c:318/331, and the generated kernels' translucent variants) suppresses a pixel of a translucent polygon whose
id equals the one a previous translucent polygon left in that pixel, and `tail_id` (fused.c:234) reads the same plane
one pixel past a batch-ending line's span. The `yr` overlap test that the translucent loop itself uses
(`(y >> 16) <= bin_top || (y & 0xffff) >= bin_bot` → skip; `yr[i] = ytop | ybot << 16`) decides which units have
translucent polygons. With `render.gengis_skipid=1`, a unit where the test skips *all* of them skips the memset (and
the loop, which would do nothing); the counter `gx_idskip` is per unit, summed into the stats line as `skipid` per
frame — counted with the setting off too, so the device shows where it *would* fire.

### Exactness argument

*Exact by construction.* The id plane's only readers are the translucent batches themselves (above), and they run
only inside the guarded loop, after the memset, within the same unit render. If no translucent polygon reaches the
unit, no batch runs, so no id byte is loaded: whatever a previous unit or frame left there cannot reach a pixel. The
resolve (`gx_resolve`) reads only the colour and attribute planes, the output pass reads only colour, and the quirk's
write (`ctx[P.id_off + ...] = id`, fused.c:458) is a write. The next unit that does have translucent polygons
memsets first, as before. Shadow polygons (mode 3) sit in the translucent list (melonDS marks mode 3 translucent) and
are covered by the same test. Nothing with the setting off changes: `hastrl` is only computed when the setting or the
stats are on, and the old memset+loop path runs verbatim otherwise.

### What I ran (qemu-user on this PC, aarch64 binary, the Pokémon White scenes)

The Gengis checks cannot run on this PC natively; I ran the aarch64 binary under `qemu-aarch64 -cpu cortex-a55`
(perf/qemu-run.sh's harness, my scratch runner around it) with `render.renderer=gengis`, the device's
`render.edge_marking=off` (so `d3 0019`, the device's value), on the final binary (both commits):

- **3x, units (`render.gengis_units_low=2`), `render.gengis_verify=1`, `render.gengis_skipid=1`,
  `render.gengis_trimtrl=1`, state `white.1`, 400 frames**: `[gengis] verify: 312 bins rendered again on the
  reference paths, 0 differ` — every rendered unit equal to its whole-bin reference render with the skip active
  (`skipid 0.8` units/frame in the same run's stats line, i.e. the skipped units are inside the verified set; the
  differing stale-id patterns of the unit's and the reference's own context buffers would have shown as differences
  if a skipped memset leaked anywhere).
- **1x, 600 frames, dumps every 50 (`headless.dump_dir`), both settings off vs both on** (state `white.1`, where
  the skip fires): **dumps identical** (both screens, byte for byte at 12 points over 600 frames), **audio
  identical**, **ram hash identical**. `[gengis-stats]`: `skipid 0.4` of 12 bins/frame with the setting on.
- On the device's own Pokémon White scene (`white.resume`), the qemu preview shows **`skipid 0.0`**: the scene's
  full-screen translucent tint reaches every one of the units, so P3 has nothing to skip *in this game* — its
  saving here is 0 and the setting is free. It fires on scenes whose translucent polygons don't cover every unit
  (white.1: 0.4 of 12 bins/frame at 1x, 0.8 of 48 at 3x; MKDS-like scenes per the analysis report's 30-60%
  estimate).
- With the setting off, the off path is the old code verbatim (the only added work is the `gx_skipid || gx_stats`
  guard, which is false with both off).

On the device's own Pokémon White scene (`white.resume`), the qemu preview shows **`skipid 0.0`**: the scene's
full-screen translucent tint reaches every one of the units, so P3 has nothing to skip *in this game* — its saving
here is 0 and the setting is free. It fires on scenes whose translucent polygons don't cover every unit (white.1:
0.4-0.8 of 12 bins/frame at 1x; MKDS-like scenes per the analysis report's 30-60% estimate).

### The device run that proves it

`--set render.gengis_skipid=1 --set render.gengis_verify=1` with the user's settings, one run: read
`[gengis] verify: N bins rendered again on the reference paths, 0 differ` at exit. The saving: the same run's
`[gengis-stats]` `skipid` count (units/frame × 10,240 B of memset skipped) and `bins ms/frame` A/B'd against a run
with the setting off. On this game expect `skipid 0.0` — measure it on a scene with partial translucent coverage.

---

## P4 — `render.gengis_trimtrl` (default 0 = off): translucent batches end at unit tops at 4x, context lines trimmed

### The mechanism (what the 3x change did, at 4x)

At 4x (`gx_brk = 0`, gx.c), a translucent polygon's hi-res batches (up to 4096 px, `fused.c`'s `f_run`) run freely
across the 8-line units' boundaries, so:

- each unit rasterizes a translucent polygon's pixels on its two context lines (a unit's bottom context line is the
  next unit's first output line, its top context line the previous unit's last) — about 2 of 10 lines per
  polygon-unit, the ~20% of translucent span pixels the analysis report names (§1.4). Opaque polygons stopped doing
  this when `render.gengis_trim` landed (gx.c's trim), but translucent ones cannot: the 5-mod-8 id quirk
  (fused.c:446-459) of the bin's last line takes its value from *the next line's first new id* (`id0[l+1]`) when the
  batch continues onto the context line below, and that value depends on that line's depths — so the below line must
  be rasterized;
- a unit's translucent batches are not a prefix of its 32-line bin's batches (the batch that crosses the unit top
  starts at different lines in the unit and in the bin), which is exactly why `render.gengis_verify` counts a few
  differing units between the 8-line units and the 32-line bins today (docs/SETTINGS.md's `render.gengis_units` row:
  "2 of 43K units differ ... the translucent id quirk at a unit's edge").

`render.gengis_trimtrl=1` sets `gx_brk = 8` at 4x (with `gx_brk_lb = lb`, exactly `gx_brk3`'s 3x wiring at gx.c's
`gx_render_sub`): `f_run` clamps every translucent batch at the next frame line ≡ 0 (mod 8) — the unit tops (96
units of 8 lines; the 32-line bins and the 16-line units break at the same lines, all their boundaries are multiples
of 8, so every unit size's batches break alike and the unit sizes stay picture-identical to each other with the
setting on). With the batches unit-bounded, a bin's last line is always a batch *end*, so the quirk takes `tail_id`
(line-local: the line's own depths and id, fused.c:195-237) and never the below line's `id0`. The two context lines
become dead for translucent polygons exactly as for opaque ones, and the translucent `gx_polygon` call now takes the
same `trim` (above and below; `gx.c`'s "keep the line below when a translucent polygon reaches it" exception is
dropped with the setting on, since its reason is gone).

### Exactness argument (per pixel, unit vs reference)

*Not exact as-is (a setting)*, in the same sense as the 3x `render.gengis_units_low` change (docs/SETTINGS.md:
"Exact: a translucent batch ends at every unit's top line, in the units and in the whole-bin reference alike"):

- **Unit vs 32-line reference (what `render.gengis_verify` compares): exact by construction.** With the setting on,
  both paths rasterize a translucent polygon on exactly the same frame lines (the trim removes only each path's own
  context lines, and every output line of the unit is an interior line of the reference bin); batches start at the
  same lines in both (polygon tops, zero-count lines, 4096-px overflows and the ≡0 mod 8 break lines all coincide),
  so `bs` (the batch's first line — flat colour, `first_white`) is the same or bit-equal, and the quirk's `id0[l+1]`
  reads never cross a break line in either path. Every cross-line value flows only inside a batch, and no batch
  crosses a unit top. So per output line, the same polygons rasterize in the same order with the same batch
  structure over the same line-local state ⇒ the same pixels.
- **vs the old picture (setting off): differs only where the quirk fired at a batch crossing a unit top** — a
  batch-ending line with pixel count 5 mod 8 whose id byte is then read by a *later* translucent polygon of the same
  id on the same line. That is the same rare class the `render.gengis_units=2` vs `1` difference was measured on
  ("~1 pixel in 35K units", MKDS; the byte can change one blend). The 3x change shipped with exactly this trade and
  a 0-differ verify over 50-89K units on three scenes (docs/PERF.md:1465-1471).
- `tail_id` reads one pixel past a batch-ending line's span (att/col/id at index C): that pixel is on the bin's own
  last line, still fully rasterized, and the lazy-clear margin already covers it ("the translucent quirk's pixel one
  past the end", gx.c's `gx_lazy_spans`).
- With the setting off, the code is the old behaviour verbatim (`gx_brk = 0`, the trim exception restored, the
  translucent call passes trim 0). The setting is 4x only (`GX_TRLTRIM` is compiled 0 at 1x/2x/3x, so 3x's proven
  `gx_brk3` behaviour is untouched).

### The counter

`gx_px_trlov` (per thread, in `gx_polygon`'s stats block): the translucent span pixels rasterized on a context line
(`line0 == 0` and/or `line0 + nl == GX_CL`, the counts the kernels will rasterize). On the stats line as
`px ... trl (N on the context lines)`: with the setting off it is today's cost — what P4 saves; with it on it is 0.
Measured below on this game's scene: **618,835 px/frame with the setting off, 0 with it on** — plus a second,
unplanned saving the same A/B shows in the opaque count (below).

### What I ran

qemu-user on this PC (`qemu-aarch64 -cpu cortex-a55`, the aarch64 binary, the Pokémon White resume state), 4x,
`render.gengis_units=3`, `render.gengis_reuse=0` (every bin rendered, so every bin is verified), 120 frames, the
device's `render.edge_marking=off` — **trim requires it: the first 4x A/B I ran without it had trim inert and only
measured the batch-break overhead** (the user's settings already have it off; `d3 0019` in these runs, the
device's value):

- **`render.gengis_verify=1 render.gengis_trimtrl=1 render.gengis_skipid=1`**:
  `[gengis] verify: 9792 bins rendered again on the reference paths, 0 differ` — every 8-line unit of 102 frames
  equal to its 32-line whole-bin reference render with the batch breaks and the translucent trim on. This is the
  run that proves a unit's pixels are the reference's with the setting on (the 3x row's "in the units and in their
  whole bins alike", at 4x).
- Control, same but `render.gengis_trimtrl=0`: also `9792 bins, 0 differ` — and the stats lines show what the
  setting changes between them, exactly and nothing else: off = `px 19093584 opa 6972175 trl (618835 on the
  context lines)`, on = `px 18202150 opa 6353340 trl (0 on the context lines)`. The differences are exactly
  **618,835 translucent context pixels + 891,434 opaque pixels per frame** — the second number is the opaque
  polygons' "keep the line below for a reaching translucent polygon" pixels, whose reason the setting removes
  (the trim exception it drops), so P4 saves ~1.51 M of the 20.4 M span px a frame here (~7.4%) on this scene, at
  these frames. The scene builds up over the first frames after a resume (poly-bins 4124 → 8859 over the first
  two windows), so absolute px counts belong to their own frame range; the device's own numbers come from its run.
  On this scene the quirk case doesn't fire at all today (the full-screen tint's lines are 1024 px ≡ 0 mod 8, so
  the 5-mod-8 quirk never runs for it) — the setting is picture-neutral here beyond the trim, and the dump
  comparison of a run with it on vs off (same frames) is the check for that.
- Multi-thread smoke: same 4x verify with `render.gengis_threads=2`: `3072 bins, 0 differ`.
- **Timing under TCG is not a preview**: window-to-window noise inside one run is ~±5% (959 → 1002 ms/frame), the
  on-vs-off difference (1002 vs 940 ms with verify doubling) is inside that band, and the interpreter charges
  serial per-batch overhead disproportionately. The device A/B (`bins ms/frame` in `[gengis-stats]`, or
  `kms.stats` windows, with `render.edge_marking=off` and everything else as the user runs it) decides; the
  arithmetic on the measured pixels (1.51 M px at the kernels' ~11-20 c/px ≈ 17-30 M cycles ≈ 11-19 ms of the
  ~59 ms per drawn frame at 1.6 GHz) says it should win clearly if the device's per-pixel cost is like the
  analysis round's.

### The device run that proves it

`--set render.gengis_trimtrl=1 --set render.gengis_verify=1 --set render.gengis_reuse=0` with the user's settings
(`render.gengis_units=3`, `render.edge_marking=off`), one run: `[gengis] verify: N bins rendered again on the
reference paths, 0 differ` — **this run is the proof that a unit's pixels are the same with the setting on**: the
reference is the whole-32-line-bin path (`gx_ref` → `gx4_render_unit`, RenderBin's `Sub == 8` branch), i.e. the
whole-bin reference, exactly as the 3x row says ("in the units and in the whole-bin reference alike"). (Without
`render.gengis_reuse=0`, a still scene reuses most bins and only the first frames' bins are verified — on the
device's own run that may be enough, but `=0` verifies everything.) The saving: the same run pair's
`[gengis-stats]` `px ... trl (N on the context lines)` with the setting off (measured here at 618,835 trl px plus
891,434 opaque px a frame) vs 0 with it on, and `bins ms/frame` A/B'd; fps / ff emulated fps via `kms.stats`.

---

## What was not checked, plainly

- **The device.** Everything above is qemu-user on this PC (single-threaded rasterization, TCG). The device runs
  that confirm the gains and the 0-differ verifies are listed per setting; they are the coordinator's to run.
- **Multi-threaded rendering under qemu** — one smoke ran (4x, `render.gengis_threads=2`, verify on, both
  settings: `3072 bins, 0 differ`); the long runs were single-threaded for determinism. The new code has no
  cross-thread state beyond the existing atomic-counter/`Done[gen]` patterns: the skip and trim decisions read
  per-frame data (`Frame.yr`, settings globals), the counters are `__thread` and summed through the existing
  relaxed atomics, and `gx_brk`/`gx_brk_lb` are `__thread` — each render thread sets its own per unit. No locking
  was added or removed.
- **The generated kernels and `kerngen.py` are untouched** (the batch break is in `f_run`'s loop, which feeds the
  kernels unchanged spans); the AArch64 JIT and melonDS are untouched, so the PC's x86-JIT sound/RAM exactness
  checks are the wrong tool here — the renderer reads GPU3D state and writes only the 3D layer rows; the audio and
  ram-hash equalities in the 1x runs confirm the run is deterministic, not that rendering feeds back (it doesn't).
- A 3x/2x/1x effect of `render.gengis_trimtrl` is deliberately compiled out (`GX_TRLTRIM` is 0 off 4x), so the 3x
  `render.gengis_units_low` proof stands untouched.

---

## P2 — `render.gengis_sharewalk`: designed, then stopped (risk outweighs the gain here)

The design, worked out against the code (gx.c's `gx_polygon`/`gx_render_sub`, walk_impl.h, gengis_renderer.cpp's
claim paths), race-free as specified:

- 24 walk windows a frame at 4x (12 bins × two 32-line subs; window = [whys0-1, whys0+33), the same for the 4 units
  of a window). Per frame, an arena of one slot per (window, polygon reaching the window), each slot the 10 span
  arrays × 4 B × up-to-34 walked lines ≈ 1.36 KB + a ready flag. Sized in `Convert` (it has `yr`); the arena is
  frame-private — `StartPending`'s `WaitAll` drains the last frame's units before `Convert` runs, so no slot is read
  while being (re)written for the next frame.
- Protocol: slot state 0 = empty, 2 = ready. The first unit needing (window, polygon) claims by CAS 0→1, walks into
  its own thread-local `H->spans`, copies the walked lines into the slot (40 B/line), stores 2 with release. Any
  other unit loads with acquire: 2 → point `sp` at the slot (`f_run` only reads spans); otherwise walk locally and
  never write the slot and never wait — walking twice is bit-identical, so the fallback is exact by construction.
  The claimer of the window's first unit (unit 4k; in practice the first claimed at `render.gengis_wake=1`) can
  pre-walk the window's polygons after the conversion so the other three units find everything ready.
- Verification: `gx_ref` would have to *bypass* the sharing (always walk), so that `render.gengis_verify` compares
  a walked reference against a shared-unit render — otherwise both sides would read the same slot and verify could
  not catch a corrupt slot at all.

Why I stopped, on the code's and the device's own numbers — with one honest correction: the qemu stats (`poly-bins`,
which counts one walked polygon-unit pair per `gx_polygon`) measured **8859-8928 pairs a frame at 4x** on this
scene's frames, about 4x my first guess, so the walk's share is at the top of the analysis report's band, not under
it:

1. **The gain is real but modest, and I have not earned it yet.** 8928 pairs × the polygon's walked lines (~15-30,
   scene-dependent) × ≈26 modeled cycles ≈ **3.5-6.5 M cycles a frame ≈ 2-4 ms ≈ 3.5-7% of one render thread's
   time**, of which sharing across the four units of a window removes ~3/4 *when the claim order cooperates* — i.e.
   under `render.gengis_wake=1` (the user's setting, one thread claiming units in order: the first unit of a window
   pre-walks, the next three find the slots) but largely **not** under `wake=3`, where the four units of a window
   are claimed concurrently and mostly walk locally before the first one's slots are ready. The saving that
   survives every configuration is closer to ~1.5-2 ms.
2. **The cost lands on the device's binding resource.** The arena is ~1-2 MB written + ~3 MB read per frame
   through the shared L3 — the report's own conclusion is that this SoC is bandwidth-bound at 4x (§2/§6: "above
   1608 MHz buys ~nothing", `render.gengis_lazy` neutral, the software prefetch of kernel spans measured negative
   for exactly this reason: "the prefetch traffic costs the emulator's thread more than the raster saves"). Part
   of the saved compute would come back as L3 traffic shared with the 2D and emulation threads.
3. **The risk class is the worst one this codebase has.** Concurrent publication of pixel inputs across *five* claim
   contexts (three workers, the 2D thread's `WaitRows` help, the emulator's `WaitBin`/`FinishRendering` help) with
   acquire/release on ~2200 slots a frame; a bug corrupts pictures nondeterministically and — because unit and
   reference would share a corrupt slot — `render.gengis_verify` only catches it if the reference path bypasses the
   sharing, i.e. the safety of the change depends on remembering to keep that bypass forever.

P4's measured saving (1.51 M px/frame, a straight setting with a per-unit verify) dominates P2's (~1.5-2 ms best
case, protocol work + a verify bypass + L3 traffic for it). The coordinator can revisit: the design above is the
whole plan, and the stats line now carries the counter (`poly-bins`) that says whether the device's frames sustain
it.

---

## Dead ends hit while implementing (so nobody re-derives them)

- Making P3's skip use the *trimmed* translucent overlap when `render.gengis_trimtrl` is on (a translucent polygon
  that reaches only a context line rasterizes nothing then, so even the loop's test could be narrowed): not worth
  it — the loop's own test is the conservative exact one, and on this game both are moot (the tint reaches every
  unit).
- Applying `gx_trimtrl` at 3x (where `gx_brk3` already exists): the same proof shape would carry, but the 3x
  behaviour is proven as-is (`render.gengis_units_low`, 0/50-89K units) and the prompt scopes P4 at 4x — the
  mechanism is compiled 0 at 1x/2x/3x (`GX_TRLTRIM`).
