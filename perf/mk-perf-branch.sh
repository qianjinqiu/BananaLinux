#!/bin/bash
# .ref/perf/mk-perf-branch.sh : this round's tooling and reports on a branch of their own (perf/ff-round) of the BananaOS
# clone: a temporary worktree under .ref/, the scripts under perf/, the kit under perf/kit/, the reports under
# perf/notes/. Not taken: the binaries (push/), the device runs (runs/), the generated patch sets (*-patches/).
set -eu
R=/e/bananaos/.ref
cd /e/bananaos
W=$R/bananaos-perf
git worktree remove --force "$W" 2>/dev/null || true
git branch -D perf/ff-round 2>/dev/null || true
git worktree add -q -b perf/ff-round "$W" ff-sound
mkdir -p "$W/perf/kit" "$W/perf/notes/checks"
cp "$R"/perf/*.sh "$R"/perf/*.py "$R"/perf/qemu-ref.txt "$W/perf/"
cp "$R"/perf/kit/dev-run.sh "$R"/perf/kit/keyin.c "$R"/perf/kit/walk.txt "$W/perf/kit/"
cp "$R"/notes/perf/*.md "$W/perf/notes/"
cp -r "$R"/notes/perf/checks/. "$W/perf/notes/checks/"
# the notes' links among themselves and to the workspace trees stay as they were written (paths under E:\bananaos\.ref)
cat > "$W/perf/README.md" <<'EOF'
# BananaDS's fast-forward at 4x: the round's tooling and reports (2026-12-19)

The measurements and the analysis behind buildroot's BananaDS patches 0018+ (`kms.ff_render=idle`: in fast-forward the
emulator's thread never waits for the render threads). Written for one workspace (`E:\bananaos\.ref`, a WSL distro, and
an Anbernic RG DS Plus on the local network); the paths in the scripts are that workspace's.

- `notes/BRIEF.md`, `notes/ff-pipeline.md`, `notes/gengis.md`, `notes/2d-shader.md`, `notes/jit.md`, `notes/core.md`:
  where the time goes (the device's profile, the render pipeline, the JIT, the emulator's thread), and what each lever
  was worth on paper.
- `notes/impl-*.md`: what was implemented for the render threads, the JIT and the core, with the exactness proofs — and
  what the handheld then measured (the ones that made no gain on it are not in the patches; see the reports' status
  notes at their top). `notes/perf-section.md`: the text added to BananaDS's docs/PERF.md. `notes/SUMMARY.md`: the
  round's summary in Chinese.
- `build.sh`, `build-incr.sh`, `integ-check.sh`: the cross build of BananaDS (PGO, as Buildroot configures it) and the
  exactness check of a build under qemu-user against `qemu-ref.txt`; `qemu-run.sh`, `qsettings.sh`.
- `dev.sh` + `kit/dev-run.sh`: a run on the handheld from a restored state; `validate.sh`: a build's sound tap and 3D
  checksums against the baseline's; `ffsum.sh`: a fast-forward run's numbers; `queue*.sh`: the runs of each stage.
- `queue7b.sh` (six games at 3x), `queue11.sh` (the shader), `queue12.sh` (the FPS counter, with `kms.frame_dump`), `sum1.py`
  (a run on a line), `xrgb2png.py`/`fpscard-pair.py` (pictures of what the panel got), `ratefit-test.sh`/`menu-fps-test.sh`/
  `host-tests.sh` (the FPS counter's tests), `perf-doc.py` (PERF.md's section from the notes), `package-run.sh` (the update package).
- `mk-bds-patches.sh`, `mk-melonds-patches.sh`, `install-patches.sh`: the Buildroot patch sets, checked to apply.
- `crccmp.py`, `pick-roms.py`, `tsreg-gdb.sh`, `tq.sh`, `fftest.sh`, `resolve-nobudget.py`, `defaults-on.sh`.
EOF
cd "$W"
git add perf
git -c user.name=qianjinqiu -c user.email=37774042+qianjinqiu@users.noreply.github.com commit -q -m "perf: the fast-forward round's tooling and reports (2026-12-19)

The scripts that measured BananaDS on the RG DS Plus and under qemu-user, and the reports written from them: the
analysis of where the emulator's thread and the render threads spend a frame at render.scale=4, what was implemented,
and what the handheld measured. See perf/README.md."
git log --oneline -2 | cut -c1-100
git ls-files perf | wc -l
du -sh perf | cut -f1
