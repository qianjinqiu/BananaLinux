## Fast-forward at 4x: the emulator's thread waits for nothing, the game keeps its speed (2026-12-19, the ff round; RG DS Plus)

The owner's scene: Pokémon White (IRAJ) resumed from the owner's save state (a snowy town at night: a full-screen
translucent tint over the map; 236 polygons a frame of which 198 translucent, 4.09M span pixels at 4x),
`render.scale=4`, the shader its page in the library gives it (`nds-color`) and the owner's settings otherwise (the clock
pinned at 1608 MHz, `kms.ff_speed` as the owner's file has it, 2, unless a line says). Every run restores the same state
first, settles 20 s and is read from
`kms.stats`' windows of 120 frames; the fast-forward runs start from at most 50 °C. "Emulated" is the frames the game
runs a second, "drawn" the frames the panels get.

**What was wrong.** At 55-60 emulated frames a second the emulator's thread was busy 564 ms/s and waited for the rest:
at every frame's end (`SwapBuffers`) and at line 215 (`Start3DRendering`) it waited for the 2D thread to finish the
frame before, and the 2D thread waits for Gengis's rows. `kms.ff_draw=refresh` already left the frames that are not
drawn without 2D or 3D work, but an undrawn frame still waited at its end for the drawn one before it (one sprite-line
job is handed over for the next drawn frame's first line, so the fences differed): 2 ms of kernel time a frame
(`libc+0x89eec` in `prof.hz`, 10.9% of the thread) on top of the 7.4-7.9 ms the emulation of a frame costs.
Latency-bound, not throughput-bound: three Gengis threads sat at half load while the emulator's thread slept. At
normal speed the same wait slowed the game itself down: the render threads can't draw 60 frames a second of this
scene at 4x, and the game waited for them.

**`kms.ff_render=idle` (default).** In fast-forward the emulator's thread waits for nothing: a frame that drew nothing
doesn't wait at its end, and the frontend lets a frame be drawn only once the 2D thread has finished the frame before
(`Emu::render_idle()`); a forced draw or one with a capture pending waits for it first (`Emu::wait_render()`). The drawn
frames stay in order and each is complete when it is shown. The emulation is the same code path: on the handheld the
sound tap of a fast-forward run is byte for byte the baseline's; under qemu-user the sound dump and every frame's
main-RAM hash are. `kms.ff_render=wait` is the old behaviour.

**`kms.autoskip` (default).** The same rule at normal speed: a frame is drawn only while the 2D thread has nothing left
to draw and the last drawn frame is 0.9 of a refresh old, so an emulator that keeps up draws every frame as before; one
that cannot is emulated without being drawn. The game keeps its speed where before it waited for its frames.

**`kms.ff_draw=<N>` (default 4).** While fast-forwarding and behind the speed asked for (the emulator's smoothed speed,
the one the sound's time stretch reads, under 85% of `kms.ff_speed`; back to a frame a refresh at 95%), one drawn frame
every N refreshes. The drawn frames no longer hold the emulator's thread back under `kms.ff_render=idle`, but the
render threads still draw them, and that is heat: with a frame a refresh (25 a second in this scene: 2.1 cores of
Gengis, the 2D thread and the presenter) a three-minute run from 50 °C spends half its time past the 70 °C trip. A
game that reaches its speed with a frame a refresh keeps that (Mario Kart DS at 2x); at normal speed the rule is
always a frame a refresh.

**Measured** (every line: every window's emulated frames a second, the drawn ones in brackets):

| | 0.8.0.4 | 0.8.0.5 |
|---|---|---|
| Pokémon White, fast-forward 3x, 40 s from 50 °C | 58.4 60.9 60.6 59.7 57.3 56.2 … 49.7 49.1 49.2 52.7 52.7 52.7 51.4 [25-30] | 143.8 152.3 150.6 151.8 150.9 151.9 150.6 [15-17] |
| Pokémon White, fast-forward 3x, three minutes | 55.1 over the run (50.1-57.4) [27.9] | one a refresh: 124.9 (133.3 / 122.9 / 118.6 by thirds) [25.3]; every three: 137.1 [21.0]; every four: 142.7 [16.3] |
| Pokémon White, fast-forward 2x (the owner's setting), 40 s | — | 120.0 120.1 120.0 119.8 120.1 120.2 [29]: the speed asked for, a frame a refresh |
| SoulSilver (J), the owner's state, fast-forward, 40 s | 91.5 92.4 93.0 92.2 … 87.5 84.2 89.2 84.7 88.9 [44-46] | 123.4 121.6 121.0 121.1 … 110.9 113.6 115.3 110.9 110.3 [40-44] |
| Pokémon White, normal speed, without autoskip | 53.5 53.3 53.0 (cool) [53] | 53.2 52.9 53.3 … 46.4 41.0 41.5 42.2 (the SoC throttles) [the same] |
| Pokémon White, normal speed, `kms.autoskip` | — | 61.1 60.2 60.0 59.8 60.0 60.2 59.8 … 60.1 60.0 59.9 [25-30] |

- Fast-forward in Pokémon White is 2.3 times what it was with a frame a refresh, 2.6 with the frames spaced; 180
  frames a second (3x) is not in reach: the emulator's thread costs 6.5-7.5 ms a frame, one thread doing the game's
  own work (0.5M ARM9 instructions a frame at a 64% halted ARM9, the 3D command stream, 547 SPU mixes, 263 lines of
  2D register latching). Past the first half minute of fast-forward the 70 °C trip takes the clock down under a
  3.3-core load: with a frame a refresh the three-minute run spent 66 s at 1608 MHz, 78 s at 1416 and 17 s at 1104 and
  peaked at 73.3 °C; with a frame every four refreshes 164 s at 1608 MHz and 70.0 °C at most. The baseline's own
  three minutes ran at 2.8 cores and hardly throttled: 55.1 frames a second from end to end.
- The threads with the defaults in fast-forward, spaced: the emulator's 978 ms/s, Gengis 372 + 287 + 277, the 2D
  thread 271, the presenter 65, sound 63 — 2.3 cores, against 3.4 before. In SoulSilver the emulator's thread went from
  791 to 991 ms/s: it had been waiting a fifth of its time.
- **Exactness on the handheld.** The defaults: the sound tap of 45 emulated seconds of fast-forward is byte for byte the
  baseline's (5,898,240 bytes) and the 3D layer's checksums of 31-33 windows at normal speed (`kms.autoskip=off` there:
  a frame not drawn has no checksum) are the baseline's. `render.gengis_skipid=1`: 30 of 30 windows.
  `render.2d_verify`: the unit-A cache's 65,536 lines redrawn the reference way, 0 differ; `render.gengis_verify`:
  29,160 bins, 0 differ. The final build, with the FPS counter's changes below, once more: the sound tap of 45 emulated seconds (5,898,240 bytes)
  and 34 checksum windows the baseline's. With `kms.autoskip=on` and off the sound tap of 30 emulated seconds at normal speed is the
  same (3,932,160 bytes). Six games of the owner's library, each from boot with no save, the baseline against this build from the same start every run: Mario Kart DS, New Super Mario Bros., Zelda: Phantom Hourglass, Castlevania: Portrait of Ruin, Professor Layton and the Curious Village, Metroid Prime Hunters. In each, the sound of the first 20-40 emulated seconds is the baseline's byte for byte in fast-forward and at normal speed, the 3D layer's checksums of every window at normal speed are the baseline's (101 windows over the six), and `render.2d_verify` finds no differing line.e. At normal speed with `kms.autoskip=off` the six run as the baseline does
  (60 → 60, 58 → 56, 43 → 43, 56 → 54, 60 → 60, 43 → 42). Their fast-forward is the table below.

**Six games of the owner's library in fast-forward 3x** (the final build against the baseline; each from boot with no
save and no state, the same start every run; the clock pinned at 1608 MHz, from 50 °C; fast-forward from the first
frame, 10 s to settle, then 30 s, the title and what follows it). A game runs under Pokémon White's path, as the
launcher starts only the games its library knows, so with that page's settings: 4x and its shader `nds-color`. In each
the sound of the first 25-40 emulated seconds is the baseline's byte for byte (5,242,880 bytes in four of them):

| | Mario Kart DS | New Super Mario Bros. | Zelda: Phantom Hourglass | Castlevania: Portrait of Ruin | Professor Layton | Metroid Prime Hunters |
|---|---|---|---|---|---|---|
| emulated frames a second, 0.8.0.4 | 82 | 68 | 40 | 126 | 178 | 44 |
| this build | 129 | 109 | 38 | 176 | 179 | 45 |
| with the owner's own shader (`4xlcd-subpixel-warm`) | 129 | 109 | — | 175 | — | — |
| drawn frames a second, 0.8.0.4 → this build | 46 → 32 | 49 → 22 | 36 → 35 | 49 → 48 | 60 → 59 | 43 → 43 |

Zelda: Phantom Hourglass and Metroid Prime Hunters gain nothing: they capture the display in every frame (255k and
328k lines of the 40 s drawn in place), so every frame is drawn and waited for as before — the next thing to take on.
Professor Layton is at the speed asked for (180) with a frame a refresh, as its 60 drawn frames a second say. (The
first run of this comparison, earlier on 2026-12-19, was at the owner's `kms.ff_speed=2` and from the boot frame — a
slip of its script, `dev.sh`'s settle argument left out and the first setting of each list taken for it: 82 → 109,
69 → 95, 43 → 43, 96 → 119, 119 → 119, 45 → 44 — and its normal-speed half without the clock's floor; both builds ran
the same way, so its sound comparisons stand.)

**What else shipped, exact, opt-in or default:**

- `render.2d_skip_a` (default on): at 3x/4x unit A's lines that show the 3D layer are drawn from a cache of their split
  compositing's products, keyed as `render.2d_skip` keys unit B's (99.93% hits in this scene; 111k lines of a 30 s
  run).
- `render.gengis_skipid=1` (default on): a unit no translucent polygon reaches skips the 0xff memset of its translucent-id
  plane. It does nothing in this scene (0 units a frame: the tint reaches every unit); elsewhere it is most of them.
- `render.gengis_trimtrl=1` (off): a translucent batch ends at every unit's top line, so the two context lines trim for
  translucent polygons as they do for opaque ones (7.4% fewer rasterized pixels here) — it changes pixels by design (every
  one of the 34 checksum windows of this scene differs from the baseline's), so it stays an opt-in.

**The shader** (`kms.shader`: the presenter draws each frame shown through it, a full-screen pass on the GPU). Measured
on the handheld in the owner's scene with the release build, each run from the same temperature (the reading cool for
30 s before the start, since one taken for cool right after another run climbs several degrees while it settles):

| | none (the display plane scales the frames) | `nds-color` (what the owner's page for this game says) | `4xlcd-subpixel-warm` (the owner's own, the file's default) |
|---|---|---|---|
| normal speed, `kms.autoskip=off` (every frame drawn), 30 s | 58.6 emulated a second | 52.5 | 52.3 |
| normal speed, `kms.autoskip` (the default) | 60.0 | 60.0 | 60.0 (28.8 drawn a second) |
| fast-forward 3x, 40 s from 50 °C, the windows after the first | 152.5 | 148.1 | 150.5 |
| the pass on the GPU | — | 9.8 ms a frame at normal speed, 8.2 fast-forwarding | 8.9 and 7.5 |

With every frame drawn the pass is in the chain of each (the game at nine tenths of its speed); under `kms.autoskip`
the game runs at 60 with any of them; fast-forward loses 1-3%. Every other measurement in this section was taken with
`nds-color`, the shader the owner's game gets.

**The FPS counter** (`kms.fps`), after the owner's report: the card too long, the numbers unsteady and above 60 at
normal speed. *The card* had a fixed length whatever the numbers: on the RG DS Plus's 1024-wide panel 189 pixels for
"60.0 FPS", 301 with both rates, 336 with the fast-forward's mark at its far end; it is as long as its words now: 137,
203 and 251 (`tests/menu_fps_test.c` measures it with the menu's font; `kms.frame_dump=<file>` writes the top panel's
picture with its overlay as it goes to the screen, to look at). *The numbers*: the frames of the last half second were
doubled, so 30 of them, a game at a steady 59.999, read 60.0 and 29 or 31, every other reading as the two clocks
drifted past each other, 58.0 and 62.0. Each is now the straight line through two seconds of readings (`src/ratefit.h`),
a reading the emulator's thread's own note of when the frame it last counted started; a tenth changes by two at a
time. On the handheld the emulator's number read 60.0 at all 23 two-second readings of a 30 s run (the lines: 60.00
every time), where the old reading swung 58-62. The game's own rate is in whole frames ("30 FPS  emu 60"): Pokémon
White's map swaps its 3D frame every other DS frame, and its rate moved from 29.7 to 30.2 from one reading to the next.
*Above 60*: at normal speed the emulator runs one DS frame a panel refresh (`kms.pace`; 59.999 Hz here), so its rate
is the panels' and there is nothing above 60 to cap.

**Measured on the handheld and left out: the emulator thread's own savings.** Each exact, each checked under qemu-user
byte for byte, each also on the handheld (sound tap, checksums): the Timestamp's address kept in a register across
linked blocks (`jit.tsreg`, three fixes before it ran), the ARM7's slice chain (`jit.slice_chain7`), the divider's and the
square root's block loads and their start's scheduling, the square root from the host's `sqrt`, an ADPCM channel's sample
window in registers. **Do they add up?** (The owner's question, 2026-12-19.) Measured once more: the release code with their switches on top
(bds-perf `exp-micro`, `rel` with the six setting commits; melonDS-perf `perf-lin`), Pokémon White, fast-forward 3x with
the release defaults (`kms.ff_draw=4`), the clock at 1608 MHz, every run 40 s from 50 °C after the reading had been cool
for 30 s, three settings interleaved (off, five, six; then six, five, off), five runs of each. The emulator's thread,
which fast-forward is bound by here, was busy 980 ms/s throughout; its time an emulated frame:

| | ms a frame (mean ± sd) | emulated frames a second | against off |
|---|---|---|---|
| off (what the package has) | 6.963 ± 0.048 | 140.7 ± 1.0 | — |
| the five: `jit.slice_chain7`, `jit.divread`, `core.fast_divsched`, `core.fast_sqrt`, `core.fast_adpcm` | 6.966 ± 0.021 | 140.6 ± 0.4 | +0.003 ± 0.024 ms: nothing |
| the five and `jit.tsreg` | 6.911 ± 0.034 | 141.7 ± 0.7 | −0.052 ± 0.026 ms: −0.8% |

(mean ± standard deviation over the five runs; a difference's error from the two spreads.) So all together they are worth
under a frame in a hundred. On paper the four core settings were 4-5.5% of the thread (other games' profiles, with
Pokémon White's counts assumed) and `jit.tsreg` one more; but the thread's time is not its instruction count: it runs at
IPC 0.2-0.46, bound by instruction fetch and memory latency, arithmetic off the critical path costs nothing to remove, and
this build's 168 PGO profiles trained the old paths and know nothing of the new ones. (The first measurement, one run
each with a frame a refresh, read 134.2 with only `kms.ff_render=idle` on, 135.3 with the five on top and 130.4 with
`jit.tsreg` too: within the spread, as the five runs show.) They stay in `.ref/bds-perf` (`exp-micro`, `perf-lin-full`)
and `.ref/melonDS-perf` (`perf-lin`) with their reports (`.ref/notes/perf/impl-*.md`). Not exact:
`core.rtc_lazy`. Crashed: `jit.budget`. Not finished: `kms.color_cpu`.

**Tooling**: `.ref/perf/` — `build.sh`/`integ-check.sh` (the cross build as Buildroot configures it, then the scene under
qemu-user against the reference hashes in `qemu-ref.txt`), `qsettings.sh`, `dev.sh` + `kit/dev-run.sh` (a run on the
handheld from a restored state, another game under a known game's path, the game's page's shader for a run), `validate.sh` (sound tap and 3D checksums
against the baseline's), `ffsum.sh`, `longsum.sh`, `sum1.py` (a run on a line), `queue6.sh`, `queue7.sh`/`queue7b.sh`
(other games), `queue9.sh`, `queue11.sh` (the shader), `queue12.sh` (the FPS counter), `queue13.sh` (the micro-optimizations, five runs each), `mk-bds-patches.sh`; the analysis
reports in `.ref/notes/perf/` (`BRIEF.md`, `gengis.md`, `2d-shader.md`, `jit.md`,
`core.md`, `ff-pipeline.md`).
