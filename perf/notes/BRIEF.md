# BRIEF: BananaDS fast-forward performance in Pokémon White at 4x (2026-12-19)

You are one of several agents working in parallel on one goal. Read this whole file first, then do only your own
part (the task at the end of your prompt). Your report is read by the coordinator, not by the user.

## The goal

Pokémon White (game code IRAJ) at `render.scale = 4` (1024x768 screens) on the Anbernic RG DS Plus, **fast-forward at
3x = 180 emulated frames a second**, with sound on. Today, on the user's device with BananaOS 0.8.0.4:

- normal speed: **30 fps** (a drawn frame takes 17-20 ms; the log: "a frame takes 20.5 / 17.4, the shader's pass ends
  16.2 / 13.1 after it");
- fast-forward: **emu 70** (70 emulated frames a second), shown fps under 60;
- the same game at 2x: "a frame takes 6.9" ms.

So the emulation thread alone could run ~145 frames a second (at 2x), and at 4x everything is lost in the drawing
pipeline (Gengis raster + 2D compositing + the shader pass) and in the memory contention it causes. To reach 180
frames a second at 4x the total work per emulated frame has to fall about 2.6x.

## The device

- RG DS Plus: Rockchip RK3568: 4x Cortex-A55 (two up to 1.8 GHz, two up to 2.0 GHz; in-order, 32 KB L1I + 32 KB L1D
  each, a private L2 each, a 512 KB shared L3 in the DSU), **1 GB RAM**, LPDDR4. Mali-G52 with **one shader core**
  (`shader_present=0x1`), Panfrost (Mesa), GPU 200-800 MHz.
- The kernel caps the CPU when the SoC reaches 70 C (it does, after ~40-80 s of a 4x game). BananaDS's cpugov holds
  the clock at 1608 MHz at 4x (`cpugov.cap_4x_khz`): above that the clock buys almost nothing in 4x games that are
  memory bound, and it only makes heat.
- The emulator runs the JIT, the scheduler and the geometry on one thread (the emulator's thread, on a core of its
  own, `sched.emu_excl`); Gengis's 3D on 3 render threads (only one is woken per frame unless bins are late,
  `render.gengis_wake=1`); the 2D engine on `bananads-2d`; the presenter and a commit thread; the sound thread.
- Four cores for all of that. In 4x games the threads are oversubscribed and the shared L3/DRAM is the limit:
  "the same emulation runs ~1.5x slower at 4x than at 2x" from contention with the render threads.

## The user's settings for this game (from the card)

```
core.arm9_mhz = 133            # the "DSi" timing: Fast (core.slice = auto), core.card_fast = 3
render.scale = 4
kms.shader = nds-color         # per game (the global one is 4xlcd-subpixel-warm); a GPU pass per displayed frame
kms.ff_speed = 2               # the menu offers Off, 2x, 3x, 4x, Max
kms.fps = on
render.edge_marking = off
render.fog = off
mic.source = none for this game
```
Fast-forward draws only the frame about to be shown (`kms.ff_draw = refresh`, `bananads/src/ffdraw.h`): a frame is
drawn when it starts at least 0.9 refresh after the last drawn one; at 70 emulated fps that is every second frame.
The emulation, the sound and the saves are the same in drawn and undrawn frames.

## Where the code is

- BananaDS (frontend, renderers, docs): `E:\bananaos\.ref\bds-perf\bananads\` (a git worktree of SuperDrastic, branch
  `perf`, at the commit the device's 0.8.0.4 was built from: 5245a84).
  - `src/frontend_kms.cpp` (the KMS frontend: the frame loop, pacing, fast-forward, the display slots, the presenter,
    the shader pass), `src/emu.cpp` (the Emu class around melonDS's NDS), `src/ffdraw.h`, `src/cpugov.cpp`,
    `src/alsa.cpp`, `src/stretch.{h,cpp}`, `src/companion.cpp`, `src/compoverlay.cpp`, `src/ra.c`, `src/mic.cpp`,
    `src/gengis_renderer.{h,cpp}` (Gengis as melonDS's Renderer3D), `src/shader.c` (the GL shader pass),
    `src/prof.cpp`.
  - `gengis/`: SuperDrastic's rasterizer (`gx.c`, `gx2*.c gx3*.c gx4*.c` per scale, `gx.h`, `gx_resolve.h`,
    `walk_impl.h`, `fused*.c`, `hrneon.c`, `defer.c`, `kerngen.py` + `kernsched.py` which generate
    `rast_kern.S`: 174,000 generated lines, don't read it whole, grep it).
  - `gpu2d/`: the Banana 2D engine (`GPU_Banana.cpp`, `GPU2D_Banana.cpp`).
  - `docs/PERF.md`: **read the parts about your area before proposing anything**: 1476 lines of what was measured,
    done, tried and dropped on this device, with numbers. Do not propose what is already done or listed as dropped
    unless you have a new argument. `docs/SETTINGS.md` lists every setting with what it does and its measured effect.
    `docs/GENGIS.md`, `docs/JIT.md`, `docs/mk4x/*.md` (a 4x round on Mario Kart DS: Gengis at 4x, the 2D engine at
    4x, threads/thermal, a GPU 3D renderer that was too slow).
- melonDS, with BananaDS's 75 patches applied (the tree the device's binary was built from):
  `E:\bananaos\.ref\melonDS-perf\src\` (git worktree, branch `perf`; the commit `a8a01274` is "all patches
  applied": `git diff a8a01274` in that tree shows only changes made during this round).
  - `NDS.cpp/h` (the scheduler, the slice loop, memory), `GPU3D.cpp/h` + `GPU3D_NEON.h` (the geometry engine),
    `GPU.cpp`, `GPU_Soft.h`, `SPU.cpp`, `DMA.cpp`, `NDS_IOFast.cpp/h`, `ARMJIT*.cpp/h`, `ARMJIT_A64/*`,
    `ARMJIT_Memory.cpp`, `dolphin/Arm64Emitter.*`, `NDSCart/`, `Wifi.cpp`, `SPU.cpp`.
  - The patches as files: `E:\bananaos\.ref\bds-perf\bananads\patches\melonds\*.patch` (each with a header saying
    what it does and why).

## The rules the code keeps (non-negotiable)

1. **Emulation is exact.** Nothing that changes what the emulated DS does: the same frames, the same main RAM, and
   the same emulated sound byte for byte (`audio.tap`). Anything that touches emulation (JIT, scheduler, memory,
   GPU3D's command engine, SPU, DMA) must be exact by construction, and be checked that way.
2. **Pictures are the same** unless it is an explicit setting that says otherwise: a rendering change must give the
   same pixels as before (per bin, per line), or be a setting that defaults to the old behaviour and says what it
   changes. The user has already chosen `render.edge_marking = off` and `render.fog = off` himself.
3. **Every change is behind a toggle** (a setting in `docs/SETTINGS.md`, or an environment variable) so it can be
   A/B'd on the device, with the default the old behaviour until it is measured.
4. The code's style: dense comments that say *why*, in the voice of the surrounding code (see any source file).
   Performance work here is evidence-driven: a proposal without a mechanism and a way to measure it is worth little.

## What the coordinator needs from you

A report at the path your prompt names (markdown, `E:\bananaos\.ref\notes\perf\<name>.md`), in this order:

1. **Where the time goes in your area for this scenario** (Pokémon White, 4x, fast-forward as the user has it), as
   far as the code shows without a device: the per-frame and per-pixel work, with `file:line` evidence. Say what is
   a fact from the code and what is an estimate. If a number can only come from the device, say exactly which
   setting or counter would give it (`render.gengis_stats`, `prof.hz`, `kms.stats`, `render.2d_verify`,
   `kms.lowlat_trace`, `MELONDS_IOSTATS`, ...).
2. **Proposals, ranked by expected gain per unit of risk**, each with: what to change and where (file, function, the
   idea in enough detail to implement), the exactness argument (emulation exact? pixels identical?), the mechanism of
   the saving (bytes, instructions, stalls, waits), an estimated gain with the arithmetic behind it, the risks, and
   the A/B on the device that would confirm it. Mark each as *exact by construction*, *needs a check*, or *not exact
   (a setting)*.
3. **Dead ends you considered** and why not (short), so nobody proposes them twice.

Do not modify any file outside your report (this round is analysis; implementation is assigned afterwards, per
proposal, with the device's profile in hand). Do not build. You may run read-only commands (grep, wc, git log/diff)
to find things out.
