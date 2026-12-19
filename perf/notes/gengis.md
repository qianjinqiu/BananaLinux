# Gengis 3D rasterization at 4x (1024x768) — analysis round, 2026-12-19

Scenario: Pokémon White (IRAJ), `render.scale=4`, fast-forward 3x with the user's settings
(`render.gengis_units=3`, `render.gengis_wake=1`, `render.gengis_trim=1`, `render.gengis_reuse=1`,
`render.gengis_keyskip=1`, `render.gengis_hrneon=-1` (on at 4x), `render.gengis_vbwait=-1` (0 at 4x),
`render.gengis_zva=1`, `render.gengis_lazy=0`, `render.gengis_defer=off`, `render.gengis_texinval=1`,
`render.edge_marking=off`, `render.fog=off`, `kms.ff_draw=refresh`, 3 render threads).
Everything below is from the code (`E:\bananaos\.ref\bds-perf\bananads\gengis\`, `src/gengis_renderer.cpp`)
and from `docs/PERF.md` / `docs/SETTINGS.md` / `docs/mk4x/*` measurements, which are MKDS (mkbench) and
HeartGold-2x, not Pokémon White; the Pokémon-specific numbers are named as estimates and the counter that
would give them is named. `file:line` without a path is `gengis/` or `src/` as the text says.

---

## 1. One drawn frame at 4x, from RenderFrame to the rows the 2D thread reads

### 1.0 What a frame is at 4x, with ff_draw

- The emulator's thread reaches the renderer twice per emulated frame:
  - **line 215** (`GPU.cpp:1172` `Start3DRendering` → `GPU.h:1041` → `gengis_renderer.cpp:680` `RenderFrame`).
    With `kms.ff_draw=refresh` and FF on, `LazyStart` is set (`emu.cpp:1561`, armed at `frontend_kms.cpp:2411`),
    so `RenderFrame` only does `Pending = true` and **returns** (`gengis_renderer.cpp:682-689`). *No 3D work and
    no wait at line 215 at all.* Undrawn frames cost zero 3D: `RenderFrame` replaces the pending flag.
  - **VBlank** (`GPU.cpp:1299` `Finish3DRendering` → `gengis_renderer.cpp:784` `FinishRendering`). With
    `render.gengis_vbwait=-1` at 4x (`VbConvOnly`, `gengis_renderer.cpp:44`), this waits for the **conversion
    only** (786-791): it claims one unit if the conversion has not started (`RenderOne(true)` — which also
    *draws that unit*), else blocks on `ConvDone` with a 1 ms timeout until some thread sets `Converted=2`.
  - The real start of a frame is `StartPending` (`gengis_renderer.cpp:698`), run by **whoever first asks for a
    row of the frame the pending flag belongs to** — with ff_draw that is the **2D thread's first
    `QuarterRow`/`GetLine`** (`gengis_renderer.cpp:822`, `GPU_Banana.cpp:1431/1424`). StartPending: `WaitAll()`
    of the frame before (701), texture-VRAM coherence (716-719), identical-frame skip (749), swap the two 3 MiB
    row buffers (758-759), `Frame.gen = ++Gen` (760), `Converted=0` (765), `Next.store(0)` + wake (769-775).
- So the deadline for a drawn frame's 96 units is: from the 2D thread's first row request until it composites
  the last line — practically one display refresh of drawn-frame time, i.e. the ~2 emulated frames (~12 ms at
  the 180 emulated fps target) the brief quotes.

### 1.1 The conversion (polygon list, texture cache, reuse keys)

- **Who**: the first thread to claim a unit of the frame does it (`gengis_renderer.cpp:541-555`, CAS on
  `Converted`); with `render.gengis_wake=1` that is the single woken render thread in practice; the emulator's
  thread only if it reaches FinishRendering first. Others block on `ConvDone` (553-555, a condition variable,
  no spinning).
- **Reads**: `GPU3D.RenderPolygonRAM` (melonDS's latched polygon RAM: vertices, `Attr`, `TexParam`, `FinalZ/W`,
  `HiresPosition`), `RenderDispCnt`…`RenderToonTable`, and — only on a texture-cache miss — the VRAM flat copies
  (`GPU.VRAMFlat_Texture/TexPal`, `gengis_renderer.cpp:112-113`).
- **Writes**:
  - `Polys`/`Trl`: one `gx_poly` per polygon = 32 B record + 16 B x ≤10 vertices + 4 B ≈ **196 B/polygon**
    (`gx.h:17-24`, fill at `gengis_renderer.cpp:289-353`). MKDS 4x had 180-1200 opaque + translucent polygons
    (M2.md:11-12) → ~50-250 KB a frame; translucent ones are appended last (357), so `Frame.polys[0..nopa)` are
    opaque in draw order.
  - `YRange`: 4 B per polygon, `ytop | ybot << 16` — the bins' overlap test reads one u32 per polygon, one
    cache line per 16 polygons (`gengis_renderer.cpp:360-362`, test at `gx.c:434`).
  - Texture cache: per `(TexParam, TexPalette)` key, decoded once per VRAM change (`GetTexture`,
    `gengis_renderer.cpp:228-254`; `Decode` 111-226). Direct texture: 4 B decoded texel each (r6g6b6a5);
    paletted: 1 B index + palette (256 x 4 B); 4x4-compressed decoded to 4 B texels. A 256x256 direct texture
    is 256 KB of decode writes; decode cost measured tiny (HG 2x: 0.07 ms a rendered frame, PERF.md:1197;
    Convert 3.2-3.9% of thread time at MKDS 4x, M2.md:17/36). `render.gengis_texinval=1` drops only decodes
    whose 512 B VRAM blocks went dirty (`InvalidateTextures`, 258-273). At scale≥3 the decode also stores the
    texture's lowest alpha (`gx_tex_minalpha_store`, 250; `fused.c:276-281`) so the kernels can skip the alpha
    test (`P.noat`, `fused.c:391-397`).
  - `gx_begin_frame` (`gx.c:128-132`): DISP3DCNT (with bits 5 and 7 cleared by the user's settings —
    `DispMask`, `gengis_renderer.cpp:41-43, 277, 364`), alpha ref, toon table, into the fake DraStic blocks.
  - Reuse keys (`BinKeys`, `gengis_renderer.cpp:416-472`): per 64-line frame bin, the frame state (~100 B) plus
    one record+vertices per polygon reaching the bin window (~70-200 B each) ≈ 0.5-1.4 MB of key bytes built
    per rendered frame on the converting thread; a bin matching the last frame's key is later *copied* instead
    of rendered (558-561). `render.gengis_keyskip=1` builds keys on 2 of every 16 frames while nothing reuses
    (398-407).
- **Exactness note**: everything the raster later reads is copied here; the bins read only the frame's own
  copies (comment at 779-783), which is what makes `render.gengis_vbwait=0` safe.

### 1.2 Claiming and rendering a unit

- **Who**: any woken render thread, the 2D thread (`WaitRows`' help, `gengis_renderer.cpp:670`), or the
  emulator's thread (`WaitBin`'s help, 656-657 — with ff_draw the emulator's thread never gets here; the
  measured "emulator's thread drew 13-16% of the bins" at 4x, M2.md:13/M5.md:10, happens in the non-ff path
  where `StartPending`'s `WaitAll` runs on the emulator's thread at line 215 and helps). The per-frame log
  line `[gengis] %lu frames: the emulator's thread drew …` (761-763) and `EmuBins` tell which is true now.
- **Claim**: `Next.fetch_add(1, acq_rel)` (536) over `NU = 12 bins x 8 = 96` units (`gx.h:70-75`,
  `gengis_renderer.cpp:40, 45`); completion `Done[unit].store(Frame.gen, release)` + `BinDone.notify_all()`
  (608-610).
- `RenderBin` → `gx4e_render_unit` → `gx_render_sub` (`gengis_renderer.cpp:512`, `gx.c:522`, `gx.c:381`).

### 1.3 The per-unit context and its clear

- Per-thread context (`gx_get`, `gx.c:164-173`), layout at `gx.c:138-143`: colour 10 lines x 1024 px x 4 B =
  40 960 B, attribute words 40 960 B, translucent-id bytes 10 240 B, header 256 B → **92 672 B ≈ 90.5 KB**
  per render thread. This is the point of `render.gengis_units=3`: three contexts ≈ 272 KB sit inside the
  512 KB L3, where gx4.c's 32-line contexts (278 KB each) did not (M2.md:38-39).
- **Clear** (`gx_clear`, `gx.c:307-342`): unless the rear-plane bitmap is on (bit 14 — then it *reads* 2 x u16
  per pixel from texture slots 2-3), it **writes 81 920 B per unit** (colour then attribute, 64 B at a time,
  each 64 B line `dc zva`'d first when `render.gengis_zva`: allocated in L1 without a read). Per drawn frame:
  **96 x 81 920 B = 7.6 MiB of clear stores**. Values: `clear_color` (r6g6b6a5 + rear-fog bit 31) and
  `clear_attr` = depth key `(a2&0x7fff)*0x200+0x1ff` in bits 9-23 + the clear polygon id in bits 24-29
  (`gengis_renderer.cpp:367-368`). The depth key alone reaches **25 bits** — remember this for §2.
- The per-unit span block is 3 584 B (`GX_SPANS`, `gx.c:145`), the pass-mask stack frame ~1 040 B (kerngen.py:75).

### 1.4 The walk, per polygon per unit

- Selection: for each polygon, one `yr` load + two compares; a polygon that does not reach the unit's 8 lines
  [hy0, hy0+8) costs **nothing else** (`gx.c:432-434`) — one u32 in a shared cache line per 16 polygons.
- **The walk is redone per unit, over the 32-line bin's window.** The window is `[whys0-1, whys0+33)` with
  `whys0 = hy0/32*32` (`gx.c:399-405`, comment at 248-250); each of the 4 units of a 32-line bin walks every
  polygon it touches over that whole window (`walk_chain` twice, `gx.c:260-266`; `walk_spans` over the walked
  lines, 273-277), then rasterizes only its own lines (`sp += 4*(c_first - y_first)`, 278; `nl = c_end-c_first`,
  286). So a polygon taller than 8 lines is **walked 4x per frame** (2x at `units=1`, once per 64-line bin at
  1x). The spans are bit-identical between the units — that is why `render.gengis_verify` passes (gx4e.c:1-3).
- Walk cost (modeled A55 cycles, `walk_impl.h`): an edge's setup+first step 160, a continuing step 68 per 8
  lines (66-68); `walk_spans` 36 cycles per 4 lines in the no-swap case (230-231) → **≈ 26 modeled cycles per
  walked line** plus `gx_polygon`'s fixed ~40-60 cycles (vertex pointers, flags, clip bookkeeping). Measured:
  `gx_polygon` 4.1-4.3% of the Gengis threads at 4x (M2.md:17, 36) — of which ~3/4 is this ×4-duplicated walk.
- **Trim** (`gx.c:282-289`, set at 419-431): with edge marking off and no defer (the user's case), opaque
  polygons do not rasterize the context line above (always) and below (unless a translucent polygon reaches it)
  — up to 2 of 10 lines per polygon-unit saved. Translucent polygons are never trimmed (441-447): the id quirk
  of a unit's last line reads the line below's depths. Note the consequence in §2: **translucent pixels in the
  two overlap lines are rasterized twice per frame** (unit k's bottom context line = unit k+1's top), ≈ 20% of
  translucent span pixels.
- `render.gengis_stats` (`gx.c:291-297`) counts the span pixels rasterized per unit (`gx_px_opa/gx_px_trl`,
  summed at `gengis_renderer.cpp:596-599`).

### 1.5 The span kernels

- Per polygon, `f_run` (`fused.c:365-468`) fills `kargs_t` (336 B, `fused_asm.c:75-105`), classifies the
  texture's alpha test once per frame per thread or reads the stored min-alpha (391-397), then cuts the
  polygon's lines with pixels into **batches of up to 4096 px** (411, `one_batch` 343-363), and calls the
  assembly kernel of the polygon's variant.
- **Kernel for a plain opaque textured polygon, edge marking off, fog off, nearest filtering**: one of
  `rast_kern_h<D><T><R><F>0` with R=0, F = flat (GXF_FLAT) or interpolated, B=0, chosen in `batch_asm_poly`
  (`fused_asm.c:138-151`):
  - D=0 z DDA / D=1 w-buffer (`GXF_WBUFFER`) / D=2 constant depth;
  - T=1 direct texels, T=2 direct + wrap/wrap (mask-only texcoords), T=3 paletted, T=4 paletted + wrap/wrap.
  MKDS 4x's top kernels: `h11010` (w, direct, opaque, flat) ~30% and `h13110` (w, paletted, **translucent**,
  flat) ~24% of the Gengis threads (M2.md:35-36); HG 2x: `h04010` (z, paletted wrap/wrap, opaque, flat) 55%
  (PERF.md:1201). Decal/toon/highlight/shadow polygons go to `hrneon.c`'s NEON batches (8 px a step,
  lane-for-lane with the old scalar `line_px`: `hrneon.c:1-11`; MKDS's kart shadows made line_px 14% before).
- **What one pixel loads and stores** (from the generated group loop, `kerngen.py:446-458` test, 593-620
  gather, 912-948 store):
  - depth test: `ldp` of **8 attribute words (32 B) per 8-px group = 4 B/px read**;
  - texture: direct **4 B/px** (8 x `ldr w`); paletted **1 B index + 4 B palette entry = 5 B/px** (a ≤16-entry
    palette is held in registers, `tbl` only: `gather` 601-611);
  - a fully-passing group: `stp` **32 B colour + `stp` 32 B attributes = 8 B/px written, no loads**
    (926-936); a partially-passing group (kerngen.py:1432: ~20% of groups) adds 64 B of load-modify-store;
  - 8 B pass mask per group stored to the stack (939; consumed inside the kernel for the edge fix-up);
  - the colour word carries `r6|g6<<8|b6<<16|a5<<24|fog-flag<<31`; the attribute word carries the depth key
    (bits 9-23 + the +0x1ff clear bias in bits 0-8) | polygon id << 24 (+ edge key bit 30, stencil bit 31 —
    never set here: edge marking off, no shadow polygons).
  - the alpha test (`noat`) and the white-line/flat-white shortcuts (fused_asm.c:107-114) are already skipped
    when they cannot change the bits.
- Kernel cost is §3.

### 1.6 The resolve

`gx_resolve` (`gx.c:347-377`) is **empty work in the user's configuration**: `edges=(d3>>5)&1` and
`fog=(d3>>7)&1` are both 0 because `DispMask` cleared those bits of DISP3DCNT before the frame (364), so the
`for (l = 1; l <= GX_BL; l += 2)` loop body (370-373) executes nothing and the function returns `COL(1)`, the
context's first bin line. The fog and edge passes themselves (`gx_resolve.h`, fog_line16 20-122,
edge_lines 256-303) only run for games that use those effects (with the settings, they cannot run at all).

### 1.7 The output into the rows the 2D thread reads

- `gx.c:461-478` (GX_SCALE==4): for each of the unit's 8 lines, `vld4q_u32` de-interleaves 16 pixels at a time
  into the four quarter-lines (pixels 4k..4k+3), masks with `0x1f3f3f3f` (alpha → 5 bits, fog bit stripped;
  "alpha 5 bits, no flags", 456-457), and stores four 256-px quarter lines, `dc zva`'d first
  (`render.gengis_zva`). Reads 32 KB of context colour, writes **32 KB per unit**, u32 per pixel, format
  `r6|g6<<8|b6<<16|a5<<24`.
- Row layout (`QuarterRow`, `gengis_renderer.cpp:102-107`): DS line y of the drawn frame lives at
  `Out + (4y + q/4)*1024*4B + (q%4)*256*4B` — 16 quarter-lines of 256 px (16 KB) per DS line, 192 lines =
  **3.0 MiB per frame**, in one of two alternating 3 MiB buffers (a frame's rows stay readable through the
  next frame's rendering, 152-156).
- The 2D engine consumes them with **no copy** (`render.3d_share`, GPU_Banana.cpp:1435-1439) when screen A's
  BG0 is the 3D layer and enabled; the 2D thread waits for the unit of the line before compositing it
  (`WaitRows` at GPU_Banana.cpp:1746 → `gengis_renderer.cpp:664-674`, see §4). Display capture reads quarter 0
  only (`GetLine`, 814). Bottom screen: no 3D.

### 1.8 Stage summary for a drawn frame (fact unless marked estimate)

| stage | thread | reads | writes |
|---|---|---|---|
| conversion | 1 render thread | polygon RAM, registers, VRAM (on decode) | ~0.05-0.25 MB polys + keys 0.5-1.4 MB + decodes |
| per-unit clear, x96 | claiming threads | — (dc zva) | **7.6 MiB** |
| translucent id memset, x96 (when the frame has translucent polys) | claiming threads | — | ≤ **0.94 MiB** |
| walk | claiming threads | span/poly arrays (L1/L2) | span arrays 3.5 KB/unit |
| kernels | claiming threads | attr 4 B/px, texel 4-5 B/px | colour+attr 8 B/px pass, ids 1 B/px trl |
| resolve | — | — | — (nothing: edges/fog off) |
| output, x96 | claiming threads | 3 MiB context colour | **3.0 MiB** rows |
| 2D composite | 2D thread | 3.0 MiB rows | the 2D layer's own output |

---

## 2. Memory traffic per drawn frame, and what the attribute word still carries

### 2.1 Bytes per screen pixel (top screen 786 432 px at 4x)

For 2.5 layers (span pixels ≈ 1.97 M; MKDS measured 1.3-2.9 M opaque + ≤1.2 M translucent = ~2.8 layers,
M2.md:11; Pokémon White is unmeasured — `render.gengis_stats`' `px … opa … trl` gives it):

| item | arithmetic | bytes/frame | B/screen-px | where it lives |
|---|---|---|---|---|
| clear stores | 96 x 81 920 | **7.6 MiB** | 10.2 | L1→L3 (3 x 90.5 KB contexts; ~270 KB of 512 KB L3) |
| id memsets | 96 x 10 240 | ≤0.94 MiB | 1.3 | L3 |
| attr reads (depth tests) | 1.97 M x 4 | **7.5 MiB** | 10.2 | context, L1/L3 |
| colour+attr stores (passing ≈ 1.5 M px, est.) | 1.5 M x 8 | **11.4 MiB** | 15.5 | context, L1/L3 |
| texel reads | 1.97 M x 4-5 | 8-10 MiB | 11-13 | decoded textures, mostly L1/L2 (HG 2x's working set < 1 MB) |
| translucent id bytes | ~0.5 M trl x 1 + reads | ~1 MiB | 1.3 | context |
| output | 3 MiB read + 3 MiB written | **6.0 MiB** | 8.2 | context→rows; rows > L3 → **DRAM** |
| rows read again by 2D | 3 MiB | 3.0 MiB | 4.1 | **DRAM** |
| pass masks | 1.97 M/8 x 8 | ~2 MB | 2.6 | stack (L1) |
| **total** | | **~45 MiB** | **~62** | |
| **of which DRAM** | measured MKDS: 66 M L3 misses / 8 s ≈ **11-13 MB/frame** (M2.md:37-39) | | **~15** | |

The context churn (clear + attr/colour/id traffic, ~28 MiB) is mostly L3-resident — `render.gengis_lazy`
(chunked clear to keep it so) measured **nothing** at MKDS 4x (47.76 vs 47.58 fps, M2.md:56-57, PERF.md:1426),
so the cleared lines are being consumed before eviction. The DRAM items are the rows (6 MiB w+r), the
emulation's own streams, and context evictions.

### 2.2 What the attribute word still carries that is read afterwards

With `render.edge_marking=off` (DISP3DCNT bit 5 forced clear, `gengis_renderer.cpp:41-43`), `render.fog=off`
(bit 7 clear), and a frame with **no shadow polygon** (polygon mode bits 4-5 = 3 — detectable in `Convert`),
the consumers of a stored attribute word are:

- **The depth key — the only real consumer.** Every later polygon's depth test loads it (`ldp` in `test`,
  kerngen.py:450) and compares `attr & 0xffffff > dep` (z) or `|dep - attr| < 0x100` (depth-equal, 549-557).
  The clear's key is `(a2&0x7fff)*0x200+0x1ff` — **25 bits**; z-buffer keys are `z<<9` + edge fraction with
  z a u16 — also up to 25 bits; **w-buffer keys are the full u32 W** (the source side of the compare uses the
  unmasked `dep`, kerngen.py:453). Bits 0-8 of the key are *not* padding: the clear's `+0x1ff` is the
  hardware's initial-depth bias, and dropping it changes exactly which pixels of the first polygon pass.
- **Polygon id (bits 24-29): written, never read.** The translucent "same id" test reads the *separate u8 id
  buffer* (`did = id_l[i]`, `fused.c:159`; `hrneon.c:318`), not the attribute word. The attribute's id is read
  only by edge marking (`edge_gt` on the key planes incl. the top byte, gx_resolve.h:173-185) and by shadow
  polygons (`(da >> 24) & 63`, hrneon.c:215-216). Both off/absent → dead.
- **Stencil bit 31** (shadow masks): read only by shadow polygons (`da >> 31`, hrneon.c:215) → dead.
- **Edge key bit 30**: only ever set when edge marking is on (`gx.c:185`) → never set, never read.
- **The fog flag is not in the attribute word**: it is colour bit 31 (set at `fused.c:184` /
  kerngen bytes[2] at `fused_asm.c:79`), read only by the fog pass, which is off; the output mask strips it
  anyway (gx.c:457).

**Could the depth test run without an attribute word — a 2-byte depth word?** Only if every depth key of the
frame fits 16 bits. It does not, in general: the clear key alone is up to 25 bits, z keys up to 25 bits, and a
single W-buffer polygon puts u32 keys in the buffer. A per-frame qualification ("clear depth ≤ 0x7f, all
polygons z-buffered with z ≤ 0x7f, no W-buffer, no shadows, no rear-plane bitmap, edge+fog off") would admit
few real frames (games typically set the clear depth mid-range). A 4-byte *depth-only* word (id/stencil/edge
bits zeroed) is exactly equivalent under those conditions but saves **zero bytes** — the word is already the
minimum. The information actually needed per pixel is colour 22 bits + depth key 25 bits = 47 bits; the
context spends 64 + 64 + 8 = 136 bits. A packed 8-byte pixel (colour+key interleaved) is possible and is
P3 below; a 6-byte pixel would need 24-bit-depth arithmetic that kills the NEON word lanes.

**Where depth-only would not be exact, if it were narrower**: translucent polygons blend with the *colour*
word (which stays), test ids from the id buffer (which stays), and update depth per `attr` bit 11 — all
survive; the fog flag lives in colour — survives; what dies with a 16-bit key is any frame whose depth keys
exceed 16 bits (see above) — z-fighting outcomes change for depths past 0x1ff80, i.e. almost always at the
clear key itself. Verdict: the 2-byte attribute word is **not exact by construction** for DS scenes; the
4-byte word is already minimal. The cut must come from *not touching* the words, not from shrinking them.

---

## 3. Per-pixel cost from the kernel generator

- `kerngen.py` generates one AArch64 function per variant `rast_kern_<D><T><R><F><B>` (docstring 2-61),
  hand-laid-out for the A55's 32 + 32 vector registers (31-44), with out-of-line rare paths (45-52) so the
  common path has no taken branch but the loop's, and — for the hottest opaque kernels (`pipe_ok`, 1197) — a
  **software-pipelined group loop** (`pipe()`, 1313-1424) where each step stores one 8-px group while the next
  group's head (depth test + perspective weights) runs in the same block. The unit of work is the **8-pixel
  group** (the question's "64-pixel blocks" are two groups per pipelined step = 16 px; the span arrays hold 64
  lines; batches up to 4096 px).
- Modeled A55 cycles per group (llvm-mca's A55 model; kerngen.py:110-113 after the `keep_dep` change, and
  1321-1324 after `pipe()`): z/direct/interp 122 → **~93**, z/direct/flat 122 → ~90, z/paletted-wrap/flat
  (h04010) 133 → **~99** (16-colour palette ~91), w/paletted-wrap/flat (h14010) 142 → ~102, w/direct/interp
  133 → ~95, z/paletted-wrap/interp 136 → ~108, w/paletted-wrap/interp 145 → ~107. That is **11.6-13.5
  cycles per span pixel** in the steady loop; translucent paletted (h13110 class) has no pipelined form and
  sits at ~165/8 ≈ **20+ c/px** (the blend, the id buffer read-modify-write, the per-line id0/`tail_id`
  quirk pass, `fused.c:443-459`).
- Fixed per span/polygon, not in those numbers: `kargs_poly`'s ~336 B fill per polygon (fused_asm.c:75-105),
  `f_run`'s batch scan (`batch_end`, fused.c:317-334, ~40 modeled cycles per 8 lines; `one_batch` 343-363),
  the per-line head (pointer bumps + weights setup, part of the loop), partial groups (+~20 cycles on ~20% of
  groups, kerngen.py:1432), and the **walk ≈ 26 modeled c per walked line, ×4 per frame at units=3** (§1.4).
- All-in, measured: HG 2x **~36 cycles per opaque span pixel** including walk/clear/output/batches
  (8.0-8.7 ms bins, 442 K px, PERF.md:1196-1197); MKDS 4x ≈ **31 c/px all-in** (39.4 ms / ~2.5 M px at
  ~1.99 GHz, M2.md:78-79 numbers) — but with **IPC 0.41** and 24% of the hottest kernel's samples stalled
  right after the attribute/colour word loads (PERF.md:1203-1204): the kernels are memory-latency bound, not
  instruction bound.
- `kernsched.py` is the **instruction scheduler for the in-order dual-issue A55** (header 1-46): it reorders
  each basic block of the generated assembly tracking every register's RAW/WAW/WAR and latencies (3-cycle
  ALU, ldp holding the load pipe 6 cycles, 128-bit NEON ops holding an FP pipe 2 cycles and needing to open
  the issue group, in-order write-back), with a memory model (REGIONS: read-only vs distinct buffers vs
  stack) so loads pass loads and stores keep order only where they may alias; it tries several schedules per
  block and keeps the one whose branch issues soonest in the model; `join_copies` merges jump-back tails into
  one block; `climb_loop` orders the pipelined loops' steady path as a whole. It changes no semantics — the
  generated kernels are verified per pixel against DraStic's (RAST=diff).

---

## 4. Threads and waits

- **Wake policy** (`render.gengis_wake=1`): at a frame's start only thread 0 is woken (`Wake` vs `WakeLate`,
  Worker 614-636); the others join when a waiter finds a needed unit not drawn (`MarkLate`, 639-650), which
  also sets `LateHold=60` — the next 60 frames wake everyone at the start. Claiming is the **atomic counter
  `Next`** (fetch_add, 536); a unit is "done" when `Done[unit] == Frame.gen` (store release at 608).
- **Who waits where**:
  - the 2D thread: `WaitRows` (664-674) before compositing a 3D line (`GPU_Banana.cpp:1746`, with
    `render.3d_wait2d=on`); it spins `RenderOne()` (helps render) and blocks on `BinDone` 1 ms at a time.
  - the emulator's thread: only via `StartPending`'s `WaitAll` (non-ff path: at line 215) or `GetLine`'s
    `WaitBin` (652-662) — with help-drawing (`render.gengis_help=1`: only after the conversion, 656).
  - `render.gengis_vbwait`'s wait: with `-1` at 4x, VBlank's `FinishRendering` (784-792) waits for
    **`Converted==2` only** — the conversion, not the bins; the bins' real deadline is the *next* frame's
    start (the `WaitAll` inside `StartPending`), which at ff_draw runs on the 2D thread's first row request,
    else at the emulator's line 215. The counter `StWaitNs` ("emu wait" in `[gengis-stats]`, 701-702,
    796-805) measures that wait.
- **Is wake=1 right at 4x fast-forward?** Partly. At 2x HG, one thread kept up and wake=1 beat wake=3 by ~4%
  of the emulator's thread (PERF.md:1148-1168). At 4x MKDS the frame needs ~1.6 Gengis cores (159% of 3
  threads, M5.md:21-23) — **one thread cannot keep up**, so the late-wake path fires regularly (the emulator
  drew 13-16% of units in the non-ff runs). The measured total-demand picture (M5.md:37-39: every placement/
  worker-count variant within ±1%, 4 workers slightly worse; wake=3 worse through heat) says the policy is
  fine but irrelevant: at 4x the binding constraint is total CPU+bandwidth, not wake scheduling. The FF twist:
  with ff_draw the emulator's thread is *structurally* out of the 3D (§1.0) — the "emulator must not be
  slowed" requirement is already met; what remains is that ~1.6-2 cores of Gengis contend with 2D + emulation
  for 4 cores and the L3. Counter that decides per game: `LateFrames` / `EmuBins` in the `[gengis]` log line
  (761-763) and `kms.stats` under `render.gengis_ab=1,11,3` (an interleaved A/B of wake modes in one run,
  SETTINGS.md:94).

---

## 5. Proposals, ranked by expected gain per unit of risk

Every proposal keeps "same pixels, per bin, per line" or is a setting. Verification for all: a
`render.gengis_verify=1` run (memcmp per unit against the reference paths, plus ms/unit A/B,
`gengis_renderer.cpp:573-595`) + `render.gengis_crc=1` over a deterministic mkbench-style run + `kms.stats`
windows + `render.gengis_stats` for bins ms, px, reused.

**P1 — Interleave the context: one 8-byte pixel record (colour u32 + depth-key u32) instead of two parallel
u32 planes.** *Needs a check (big), exact by construction if the bytes compare.*
- Where: a new layout constant set in `gx.c:138-155` (`layout_gx`) + regenerated kernels (`kerngen.py` SP
  layout + `test()`/`store()` loads/stores: the depth-test `ldp q27,q28,[x2]` becomes an `ld2` of
  colour+attr together; the full-group store `stp` pair becomes two stores into the just-loaded line) +
  `hrneon.c` (125-127, 186, 312-315) + `line_px` (fused.c:46-48) + `gx_resolve.h` (attr addressing) + the
  output pass (gx.c:461-478) + the clear (one stream instead of two) + defer.c's owner pass. Behind a setting
  (`render.gengis_packed`, default off), `render.gengis_verify` gates it.
- Mechanism: today each span pixel streams through L1 twice (a 4 B word in the attribute plane, a 4 B word in
  the colour plane) from *different* 64 B lines; interleaved, the depth-test load and the passing store touch
  the same line. Context cache-line fills per passing pixel halve (2 → 1); the clear writes one 64 B line
  instead of two per 8 px; the output reads a strided 8 B/px stream instead of a 4 B plane (slightly worse
  for `vld4` — keep a de-interleaved *output staging* pass or load with `ld2`). 24% of h04010's samples are
  attribute/colour-load stalls (PERF.md:1203-1204); MKDS at 4x is at IPC 0.41 with 66 M L3 misses / 8 s
  (M2.md:37-39, 28).
- Arithmetic: ~19 MiB/frame of context reads+writes (§2.1) becomes ~10-11 MiB of line traffic; if that
  removes half the context-load stalls (~12% of kernel time) plus a slice of the L3 evictions, the kernels
  (≈ 60-70% of Gengis CPU, ~40 ms/frame of the ~85 ms total at 4x, HANDOFF.md:49-51) gain ~8-15% → **~3-5 ms
  CPU per 3D frame at MKDS-like load**, and DRAM (~13 MB/frame) drops some of its context-eviction share.
- Risk: the biggest rewrite on this list (the layout is baked into ~100 kernels + hrneon + line_px + resolve;
  M2.md:114-116 already flags it). Not exact by construction — it must pass verify per unit.
- Device A/B: `render.gengis_packed=1` + `render.gengis_verify=1` (0 differ, ms/bin both paths) + mkbench
  fps + `perf stat` L3 misses on the Gengis threads.

**P2 — Compute the walk once per 32-line bin, share it across the bin's 4 units.** *Exact by construction
(the spans are a pure function of the polygon and the window); medium risk (synchronization).*
- Where: `gx4e.c`/`gx.c`. There are 24 32-line walk windows a frame; the 4 units of one window walk identical
  spans. The first unit of a window to touch a polygon writes its span arrays (only the walked lines matter:
  ~40 B per walked line, arrays 0-9) into a shared arena behind a per-(window,polygon) ready flag; the other
  three units point `sp` at the shared arrays and skip `walk_chain`/`walk_spans`. Size the arena at Convert
  (it knows which polygons reach which window): ~40 B x walked lines x (polys x windows they touch) — MKDS-like
  1200-polygon frames land at ~0.3-1.5 MB, HG-like scenes far less. The claimer of a window's *first* unit can
  pre-walk all of the window's polygons right after the conversion (it has the lowest unit number in practice
  with wake=1).
- Mechanism: removes 3/4 of the walk work; `gx_polygon` is 4.1-4.3% of the Gengis threads (M2.md:17,36) and
  ~3/4 of it is the walk → **~2.5-3% of Gengis CPU** (~1 ms/frame at MKDS load), more for polygon-heavy
  scenes (MKDS up to 1200 polygons, M2.md:11).
- Risks: a unit arriving before its spans must wait or walk it itself (the fallback keeps exactness — walking
  twice is idempotent); cache effect of shared spans (they are read 4x — good). Counts visible with
  `render.gengis_stats`' `poly-bins` line counter.
- A/B: setting `render.gengis_sharewalk` + verify + `[gengis-stats]` bins ms.

**P3 — Skip the translucent-id memset (and the id-buffer writes) for units no translucent polygon reaches.**
*Exact by construction; trivial risk.*
- Where: `gx.c:441-443`. The `yr` array already tells which translucent polygons reach the unit
  (`gx.c:444-446`); compute a per-unit `hastrl` before the memset and skip `memset(ctx+GX_ID, 0xff, 10 KB)`
  when none does. The ids are read only by translucent batches of the same unit; if none reaches, the bytes
  are never read, and stale values from an earlier unit in the same buffer cannot leak.
- Arithmetic: in MKDS, translucent span pixels reach ≤1.2 M of 786 K screen px but spread unevenly; assume
  30-60% of units have none → **0.3-0.6 MiB/frame of memset** plus 2-3% of those units' clear time. Small but
  free and local to `gx_render_sub`.
- A/B: `render.gengis_stats` bins ms with/without; verify (same pixels).

**P4 — Cut the translucent double-rasterization on the overlap lines by making trim translucent-safe with
unit-bounded batches.** *Not exact as-is; needs the 3x `gx_brk` mechanism at 4x and a verify run.*
- Where: `gx.c` sets `gx_brk = 0` at 4x (394); `gx_brk3` already breaks translucent batches at unit tops at
  3x (439-442, proven exact at 3x by `render.gengis_verify`, PERF.md:1465-1471). Doing the same at 4x makes
  each unit's translucent batches self-contained, so the below-context line could be trimmed for translucent
  polygons too *if* the id quirk's `tail_id` reads stay inside the unit — they do, because a batch ending at
  the unit's top line computes its own id0 per line (`fused.c:449-459`). This needs the same proof the 3x
  change went through; the win is the ~20% of translucent span pixels currently rasterized twice (§1.4) —
  at ≤1.2 M trl px and ~20 c/px ≈ **up to 1-2 ms/frame at MKDS-like translucent load**, ~0 for scenes with
  few translucent pixels (Pokémon White: unknown; the stats' trl count decides).

**P5 — Retire the emulator's thread from rendering entirely at 4x (non-ff path): `render.gengis_help=0`.**
*Setting only, no code.* The 4x non-ff runs had the emulator's thread drawing 13-16% of units (M2.md:59,
M5.md:10); `gengis_help=0` moved that CPU to the workers with no fps change at 47 fps (M5.md:34), but under
FF 180 fps the emulator's thread is the frame-pacing bottleneck and its 13% is time the emulation cannot use.
Already exists as a setting; the FF A/B (`kms.stats` emulated fps with `render.gengis_help=0` vs `1` under
ff_draw — where help should never fire) is one run. Expected: small; ff_draw already shields it (§1.0).

**P6 — Row format: hand the 2D engine u16 rows when nothing blends against the 3D layer.** *Not exact (a
setting); cross-area.* The rows are u32 (r6g6b6a5) and 3 MiB w + 3 MiB r per drawn frame is the largest
*known* DRAM item of the raster (§2.1). The 2D compositor needs the a5 bits only when a colour effect
actually reads the 3D layer's alpha; on plain lines the u32 could be a u16 565. But the producer/consumer
contract spans the 2D engine (`GPU_Banana.cpp:1431`), display capture (`GetLine`), reuse-copies, and the CRC;
and at ff every drawn frame's rows are read exactly once — the saving is ≤2 MB/frame DRAM. The 2D/presenter
area's own levers (kms.rgb565 already done, AFBC in HANDOFF.md:78) are the better home for this; noted here
so nobody re-derives it inside Gengis.

---

## 6. Dead ends (do not propose twice)

- **Deferred shading at 4x** (`render.gengis_defer`): measured 37.7 vs 33.0 ns/span-pixel — worse (M2.md:33);
  also worse at 2x HG (PERF.md:1222-1223).
- **`render.gengis_lazy`** (chunked clear): neutral at MKDS 4x, 47.76 vs 47.58 fps (M2.md:56-57); off.
- **Software prefetch of the next span line in the kernels**: bins −4% but emulated/s −2% — the prefetch
  traffic costs the emulator's thread more than the raster saves (PERF.md:1221-1222).
- **A 2-byte depth-only attribute word**: not exact in general — depth keys are 25 bits (clear bias, z<<9)
  or 32 (W-buffer); §2.2. A 3-byte packing breaks the NEON word lanes for ~1 B/px.
- **Shrinking the colour word**: 22 of 32 bits used, and the modulate works in 6-bit channels — a u16 texel
  or row changes bits (not exact). The context is near its information-theoretic minimum; only P1's
  interleaving reduces *lines touched*, not bytes.
- **`render.gengis_units=2` / `=1`** (bigger units): measured slower at 4x than `=3` (59.35 vs 55.10 vs 51.4,
  SETTINGS.md:101) — the L3-residency of the small contexts and finer row waits win more than the ×4 walk
  costs; that trade is why P2 shares the walk instead of reverting.
- **wake=3 / 4 workers / sched.emu_share / nice**: all within ±1% or worse at 4x (M5.md:29-39); the demand
  (~436% > 400%) is total CPU, not placement.
- **Clocks**: above 1608 MHz buys ~nothing at 4x (−1.5% fps for −19% clock, M5.md:71-79) — bandwidth-bound;
  cpugov already caps at 1608 (`cpugov.cap_4x_khz`).
- **`render.gengis_keyskip=2`, `render.gengis_vbwait=0`, `render.gengis_hrneon=1` at 2x**: tried, no gain at
  2x (PERF.md:1473-1474).
- **`render.gengis_reuse` beyond its current form** is already the biggest single win when the camera stands
  still (7.2/12 bins copied at HG 2x, PERF.md:1207-1215); a moving camera changes every bin — nothing more to
  take there without changing what a bin is.
- **Skipping units whose rows the 2D never reads**: at ff_draw+FF with Pokémon White the top screen always
  composites the 3D layer, and display capture reads quarter 0 — no general win; also breaks reuse/CRC
  invariants.

## 7. What only the device can tell (counters)

- Pokémon White's actual span pixels, polygons, translucent share, bins ms, conversion ms, decode ms, reuse
  rate, late frames, emulator-drawn units: `render.gengis_stats=120` (one `[gengis-stats]` line per 120
  rendered frames, format at `gengis_renderer.cpp:799-805`) — every number in §2.1 marked estimate comes from
  here.
- Whether the kernels or the memory dominate on this game: `prof.hz=1000 prof.pmu` on a Gengis worker (IPC,
  L1D/L3 misses), or perf on the Gengis threads (M2 kit), and the no-raster bound `render.gengis_ab=0`
  (SETTINGS.md:94) for what the 3D costs the other threads through the caches.
- Exactness of any proposal: `render.gengis_verify=1` (per-unit memcmp + ms/bin A/B) and
  `render.gengis_crc=1` over a deterministic input run; frame-exact dumps via `rtc.fixed` +
  `headless.dump_every`.
