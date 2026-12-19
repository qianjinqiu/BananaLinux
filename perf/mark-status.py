# .ref/perf/mark-status.py : the status notes at the top of this round's implementation reports, after the handheld
# had measured them (2026-12-19 evening)
import io

R = r'E:\bananaos\.ref\notes\perf'
NOTES = {
    'impl-core.md': """> **Status (the coordinator, after the handheld's runs): exact, and left out of the release — no gain measured on the
> RG DS Plus.** The four settings passed everything here and on the handheld (the sound tap of a fast-forward run and 30
> windows of the 3D checksums are the baseline's with them on), and moved nothing: 40 s of fast-forward from 50 °C with
> only `kms.ff_render=idle` on ran 134.2 emulated frames a second (mean of the first six windows), with the four on top
> 131.0 — inside the ±1.5% the same build shows from run to run. The emulator's thread costs 7.4-7.5 ms a frame either
> way. A likely reason: this build's 168 PGO profiles trained the old paths and know nothing of the new ones. The
> commits are on `melonDS-core` `perf-core` (33197d3d..df9d2061) and `bds-core` `perf-core-b`, and carried by
> `.ref/melonDS-perf` `perf-lin` and `.ref/bds-perf` `perf-lin-full` with the JIT's settings. `core.rtc_lazy` (§5)
> stays uncommitted: not exact. What shipped is in `SUMMARY.md`.
""",
    'impl-jit.md': None,  # has its status note already
    'impl-gengis2.md': """> **Status (the coordinator, after the handheld's runs): `render.gengis_skipid` on by default, `render.gengis_trimtrl`
> opt-in.** On the RG DS Plus, at normal speed with every frame drawn: `render.gengis_skipid=1` leaves all 30 checksum
> windows of the owner's scene the baseline's, and `render.gengis_verify` finds 0 differing units in 29,160 (with it
> on); it does nothing in that scene (0 units a frame: the translucent tint reaches every unit).
> `render.gengis_trimtrl=1` changes the picture by design: all 34 checksum windows differ from the baseline's, so it
> stays off by default. Neither moves fast-forward, which is bound by the emulator's thread (`kms.ff_render=idle`).
> In `.ref/bds-perf`: both on `rel` (0020 of the Buildroot patches).
""",
    'impl-2dcache.md': """> **Status (the coordinator, after the handheld's runs): `render.2d_skip_a` on by default.** On the RG DS Plus:
> `render.2d_verify` redrew the cache's 65,536 lines of a 30 s run the reference way, 0 differ; the 3D layer's checksums
> (33 windows) and the sound tap of a fast-forward run (45 emulated seconds) are the baseline's with it on. In
> `.ref/bds-perf` `rel` (0019 of the Buildroot patches; on by default in a later commit of that branch).
""",
    'impl-cpushader.md': """> **Status (the coordinator): not finished, not in the release.** The work stopped at a colour bug the agent had just
> found (the linearised luminance in Q16 overflows s16 in `vmlal_s16`, bright pixels come out black) and did not get to
> fix; nothing is committed (12 files in `.ref/bds-cpushader`). The GPU pass it would replace is not on fast-forward's
> path once `kms.ff_render=idle` is on: fast-forward is bound by the emulator's thread.
""",
}
for name, note in NOTES.items():
    if note is None:
        continue
    p = R + '\\' + name
    with io.open(p, encoding='utf-8', newline='') as f:
        s = f.read()
    nl = '\r\n' if '\r\n' in s else '\n'
    if 'Status (the coordinator' in s[:600]:
        print(name, 'already marked')
        continue
    i = s.index(nl) + len(nl)
    s = s[:i] + note.replace('\n', nl) + s[i:]
    with io.open(p, 'w', encoding='utf-8', newline='') as f:
        f.write(s)
    print(name, 'marked')
