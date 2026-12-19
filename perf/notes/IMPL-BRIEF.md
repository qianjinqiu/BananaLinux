# IMPL-BRIEF: implementing one optimization in BananaDS (2026-12-19, the fast-forward round)

You are implementing one proposal from the analysis round. Read `E:\bananaos\.ref\notes\perf\BRIEF.md` (the goal,
the device, the user's settings, the rules) and the analysis report your prompt names (it has the design). This file
is the common part: where to work, how to build, how to check, what to hand back.

## What the device has shown since the analysis (facts, measured on the RG DS Plus, Pokémon White from the player's
own resume state: a snowy town at night with a full-screen dark tint, the character standing still; 4x, shader
`nds-color`, fast-forward 3x, the clock pinned at 1608 MHz, the SoC below 62 C)

- 57 emulated frames a second; the four cores together 289% busy: Gengis's three threads 68% + 53% + 52%, the 2D
  thread 50%, the emulator's thread 47%, the presenter 11%, the sound thread 6%.
- Per emulated frame the emulator's thread is busy 8.1 ms. That alone caps fast-forward at 123 frames a second.
- Gengis: 59 ms of CPU per drawn frame (one frame in two is drawn), 96 units; the slowest unit 1.1 ms; 274
  polygons (236 opaque, 38 translucent); **4.09 M span pixels a frame: 1.58 M opaque and 2.51 M translucent** (the
  translucent tint covers the screen: 0.79 M pixels; the rest is trees and snow drawn translucent). `d3 0019`.
- The 2D thread: 17.7 ms of CPU per drawn frame (the top screen is composited against the 3D rows; the bottom
  screen comes from its cache). The presenter: 3.7 ms of CPU and the GPU pass 9.3 ms per drawn frame.
- The cause of the 57: in the frames between the drawn ones the emulator's thread waits at two fences for the
  drawn frame before to finish being rasterized and composited (`Start3DRendering`'s `WaitFence(FenceCur)` and
  `SwapBuffers`'s `WaitFence(FencePrev)`), so it idles half the time while the Gengis threads are half idle too.
  The coordinator is fixing that in `kms.ff_render=idle` (not your part): the emulator's thread will then run flat
  out and the render threads follow it. After that fix the emulator's thread is the bottleneck of fast-forward, and
  the renderers' cost decides how many frames a second can be shown and how hot the SoC gets (it is capped at 70 C,
  which it reaches in about a minute at these loads).
- Waking all three Gengis threads (`render.gengis_wake=3`) balanced them but changed nothing (57.8): no gain there.
- No shader (`kms.shader=none`, RGB565 frames straight into the scanout buffers): 61.7 (+8%), the GPU at 200 MHz.
- 1992 MHz: the SoC sits at 70.0 C and the kernel holds it at 1416 MHz. Heat is a real limit.

## Where to work (yours alone)

Your prompt names a git worktree (a folder of its own, on a branch of its own). Change files only there. Other
agents work in other worktrees at the same time; the coordinator merges the branches afterwards, so keep your
changes to the files your part needs, and don't reformat unrelated code. Commit on your branch when the build is
green and the checks you can run pass (several small commits are fine). Nothing is pushed anywhere.

## How to build (WSL, from Windows)

The cross build (aarch64, the device's configuration: melonDS's JIT, KMS, ALSA, Banana 2D, Gengis, LTO, PGO with the
profiles the device's binary was built with):

```
wsl.exe -d Ubuntu -- bash -lc 'SRC=<your bananads dir on /mnt/e> MELONDS=<your melonDS dir on /mnt/e> bash /mnt/e/bananaos/.ref/perf/build.sh <build name> auto 12 2>&1 | tail -15'
```
- Windows path `E:\bananaos\.ref\bds-xxx\bananads` is `/mnt/e/bananaos/.ref/bds-xxx/bananads` in WSL. Keep the
  paths inside the single quotes (Git Bash rewrites a `/mnt/e/...` given as a separate argument into a Windows path).
- The first build of a new build directory takes 5-8 minutes (a PGO build can hit GCC 14.3's internal error on a
  file with profiles; the script then drops that file's profile and builds on, as the project's own script does).
  Run it with the Bash tool's `run_in_background`, and do something else meanwhile. Later builds of the same name
  are incremental: rerun the same command (it only rebuilds what changed and links).
- The binary comes out at `/home/qianj/ffwork/perf/<build name>/bananads` and is copied to
  `E:\bananaos\.ref\perf\push\<build name>`. Look at the end of the output: `BUILD_OK` and no lines with `error`.
- If your part changes melonDS's side, `MELONDS` is your melonDS worktree; BananaDS's build uses it as is (its
  patches are not applied again).

The host build (x86-64, this PC, no Gengis: for the unit tests, the difference harness and headless runs):

```
wsl.exe -d Ubuntu -- bash -lc 'SRC=<bananads dir> MELONDS=<melonDS dir> bash /mnt/e/bananaos/.ref/perf/host-build.sh <build name> 2>&1 | tail -25'
```
builds `/home/qianj/ffwork/perf/host-<build name>/`: `bananads` (the headless frontend works on the PC),
`bananads-tests`, `bananads-difftest`, and the small test programs, and runs `ctest`.

## How to check exactness without the device

- The unit tests: `ctest` in the host build directory (the script runs it).
- An emulation change must leave the emulated machine unchanged. On the PC: build the baseline and your change (two
  build names, the baseline with `SRC`/`MELONDS` = `E:\bananaos\.ref\bds-perf\bananads` /
  `E:\bananaos\.ref\melonDS-perf`... those trees are the coordinator's: read them, build them under a build name of
  your own, don't edit them), and run the same headless scene with both:
  ```
  /home/qianj/ffwork/perf/host-<name>/bananads --frontend headless --set save.dir=/tmp/<name> --set state.dir=/mnt/e/bananaos/.ref/roms/states \
      --set resume.on_start=on --set resume.on_quit=off --set wifi.dns=off --set core.arm9_mhz=133 --set headless.frames=1500 \
      --set headless.audio_dump=/tmp/<name>.audio --set headless.ram_hash=/tmp/<name>.ram --set render.renderer=soft --set render.threaded=off \
      '/mnt/e/bananaos/.ref/roms/nds/white.nds'
  ```
  The state (`white.resume.mst`, the scene the device numbers are from) loads itself at the start. Then `cmp` the
  two `.audio` files (the emulated sound, byte for byte) and `diff` the two `.ram` files (a hash of main RAM after
  every frame). Both identical = the emulation is exact for those 1500 frames of this game. Then add the test ROMs
  that cover what you touched (`E:\bananaos\.ref\bds-perf\bananads\tests\<rom>\*.nds`, `tools/difftest.cpp`'s
  `--every --regs --timing`). The x86-64 build runs melonDS's x86 JIT, so this checks everything but the AArch64
  JIT's generated code itself: for a change in `ARMJIT_A64/` or the linkage assembly, say so in your report, and
  make the generated code comparable another way if you can (`MELONDS_JIT_PERFMAP=1` dumps the blocks; the
  `tests/jit_encodings.sh` target).
- A rendering change must leave the pixels unchanged: on the PC the Banana 2D engine runs (at 1x, with melonDS's
  software 3D): `--set headless.dump_dir=/tmp/<name> --set headless.dump_every=50` writes both screens every 50
  frames; compare the two builds' dumps with `cmp`. Gengis itself runs only on the device: its checks are the
  device's `render.gengis_verify=1` (every unit rendered twice, the reference way too, and compared) and
  `render.2d_verify=on`; the coordinator runs those, so make sure your change is reachable by a setting and say
  which run proves it.
- Nothing may change with its setting off: build with your toggle off and compare with the baseline the same way.

## What to hand back

When done, write `E:\bananaos\.ref\notes\perf\impl-<part>.md`: the setting(s) you added and their defaults (the
default is the old behaviour until the device has measured yours, unless your prompt says otherwise), what changed
and why (the mechanism, in the code's own terms), the exactness argument and what you actually ran to check it (the
commands and their results: say plainly what was not checked), the build name(s) and the commit(s) on your branch,
and the device runs that would confirm the gain (the settings to pass, what to look at). Then stop: the coordinator
merges and measures on the device.

## Style

Match the surrounding code: dense comments that say *why* (look at the file you are changing), names like the
neighbours', settings documented in `docs/SETTINGS.md` in its table's voice. Keep diffs small and local.
