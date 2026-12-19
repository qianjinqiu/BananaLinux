#!/bin/bash
# (Git Bash: the worktrees' .git files name Windows paths, which WSL's git cannot resolve)
# perf/mk-bds-patches.sh [first-number=18] : the commits of bds-perf's branch perf since 5245a84 on branch perf-lin (b735f96 + BananaLinux's
# patches 0002, 0010-0017 = the 0.8.0.4 handheld's source) as Buildroot patch files for
# BananaLinux-zjz/buildroot/patches/bananads/NNNN-*.patch, written to perf/bds-patches/, and checked: the whole series
# (0002, 0010-0017 + these) must apply in order to SuperDrastic b735f96 (git apply, as Buildroot does first) and
# leave exactly perf's tree
set -u
FIRST=${1:-18}; BR=${BR:-rel}
R=/e/bananaos/.ref
SRC=$R/bds-perf
P=$R/BananaLinux-zjz/buildroot/patches/bananads
OUT=$R/perf/bds-patches
rm -rf "$OUT"; mkdir -p "$OUT"
git -C "$SRC" format-patch -q 5245a84..$BR --start-number $FIRST -o "$OUT" --no-signature || exit 1
for f in "$OUT"/*.patch; do
    sed -i -E -e 's/^From: .*/From: BananaDS <bananads@localhost>/' -e 's/^Date: .*/Date: Sat, 19 Dec 2026 16:00:00 +0000/' "$f"
done
ls "$OUT" | cut -c1-110
# the check: b735f96 + every patch, in order
V=$R/bds-verify
git -C $R/SuperDrastic worktree remove --force "$V" 2>/dev/null
git -C $R/SuperDrastic worktree add -q --detach "$V" b735f96 || exit 1
cd "$V" || exit 1
bad=0; n=0
for p in $(ls $P/0[01][0-9][0-9]-*.patch | sort) $(ls "$OUT"/*.patch | sort); do
    # (the tree's own copies of this round's patches, put there by install-patches.sh, are not applied here: the new
    # ones from $OUT are — by their number, which the tree's and the new ones share)
    case "$p" in "$P"/*) [ "$(basename "$p" | cut -d- -f1)" -ge $FIRST ] && continue ;; esac
    n=$((n+1))
    if ! git apply --check "$p" 2>/tmp/mkb-apply.err; then echo "FAILS: $(basename "$p" | cut -c1-80): $(head -3 /tmp/mkb-apply.err | tr '\n' ' ')"; bad=$((bad+1)); else git apply "$p"; fi
done
echo "applied $n patches: $bad failures"
if [ $bad = 0 ]; then
    git add -A || exit 1   # the patches went to the working tree only: stage them so that write-tree sees them
    a=$(git -C "$SRC" rev-parse $BR^{tree}); b=$(git write-tree)
    [ "$a" = "$b" ] && echo "the patched tree is perf's tree ($a)" || { echo "TREES DIFFER: patched $b, perf $a"; git diff --stat $b $a | tail -8; }
fi
git -C $R/SuperDrastic worktree remove --force "$V" 2>/dev/null
