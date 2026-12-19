#!/bin/bash
# (Git Bash: the worktrees' .git files name Windows paths, which WSL's git cannot resolve)
# perf/mk-melonds-patches.sh <melonDS-worktree-name> <branch> <first-number> : the commits of a melonDS worktree's
# branch since "all BananaDS patches applied" (a8a01274), as patch files in BananaDS's patches/melonds style
# (From: BananaDS, a fixed date, "Subject: [PATCH NNNN] ..."), written into
# E:\bananaos\.ref\perf\melonds-patches\<worktree>\NNNN-<subject>.patch, and checked: the whole series (the 75 that
# BananaDS ships + these) must apply in order to pristine melonDS (906e9ebb), in a worktree of its own
set -u
WT=$1; BR=$2; FIRST=$3
R=/e/bananaos/.ref
SRC=$R/melonDS-$WT
OUT=$R/perf/melonds-patches/$WT
rm -rf "$OUT"; mkdir -p "$OUT"
cd "$SRC" || exit 1
git format-patch -q a8a01274..$BR --start-number $FIRST -o "$OUT" --no-signature || exit 1
for f in "$OUT"/*.patch; do
    n=$(basename "$f" | cut -d- -f1)
    sed -i -E -e 's/^From: .*/From: BananaDS <bananads@localhost>/' -e 's/^Date: .*/Date: Sat, 19 Dec 2026 16:00:00 +0000/' \
           -E -e "s/^Subject: \[PATCH [0-9]+\/[0-9]+\]/Subject: [PATCH $n]/" "$f"
done
ls "$OUT" | cut -c1-110
# the check: pristine melonDS + BananaDS's 75 + these, in order, with git apply (as BananaDS's CMake and Buildroot do)
V=$R/melonDS-verify
git -C $R/melonDS worktree remove --force "$V" 2>/dev/null
git -C $R/melonDS worktree add -q --detach "$V" 906e9ebb || exit 1
cd "$V" || exit 1
bad=0
for p in $(ls $R/bds-perf/bananads/patches/melonds/*.patch | sort) $(ls "$OUT"/*.patch | sort); do
    # (bds-perf's tree may already hold an earlier copy of this round's patches: only the ones before FIRST are the base)
    [ "$(basename "$p" | cut -d- -f1)" -ge $FIRST ] && case "$p" in *bds-perf*) continue;; esac
    if ! git apply --check "$p" 2>/tmp/mk-apply.err; then echo "FAILS: $(basename "$p" | cut -c1-80): $(head -2 /tmp/mk-apply.err | tr '\n' ' ')"; bad=$((bad+1)); git apply --exclude='*.md' "$p" 2>/dev/null; else git apply "$p"; fi
done
echo "applied the series: $bad failures"
if [ $bad = 0 ]; then
    # the result must be the worktree's tree
    git add -A || exit 1   # the patches went to the working tree only: stage them so that write-tree sees them
    a=$(git -C "$SRC" rev-parse $BR^{tree}); b=$(git write-tree)
    [ "$a" = "$b" ] && echo "the patched tree is the worktree's tree ($a)" || { echo "TREES DIFFER: patched $b, worktree $a"; git diff --stat $b $a | tail -5; }
fi
git -C $R/melonDS worktree remove --force "$V" 2>/dev/null
