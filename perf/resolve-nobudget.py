#!/usr/bin/env python3
"""perf/resolve-nobudget.py <file>...   (env DROP="budget": the settings to leave out; default "tsreg|budget")

Resolve a cherry-pick conflict of this round's setting commits on the linear branch (perf-lin): both sides of every
conflict, ours first (the settings already there) and the picked commit's after them, without the paragraphs and rows of
the settings in DROP. jit.budget is not shipped (it crashed in the integrated tree); jit.tsreg ships once its two fixes
are in (ARM_DispatchTs set w25 after a call that clobbers x3; the register cache's second loader counted the reserved
register)."""
import os
import re
import sys

DROP = os.environ.get("DROP", "tsreg|budget")
assert all(w in ("tsreg", "budget") for w in DROP.split("|")), DROP
DROP_RE = "|".join(DROP.split("|"))

for path in sys.argv[1:]:
    with open(path, encoding="utf-8", newline="") as f:
        text = f.read()
    crlf = "\r\n" in text
    text = text.replace("\r\n", "\n")

    def both(m):
        return m.group(1) + m.group(2)

    text, n = re.subn(r"^<<<<<<< [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n", both, text, flags=re.S | re.M)
    # emu.cpp: a setting's paragraph, from its comment to the closing brace and the blank line after it
    text, a = re.subn(r"    // jit\.(?:" + DROP_RE + r")=.*?\n    \}\n\n", "", text, flags=re.S)
    # SETTINGS.md: the row
    text, b = re.subn(r"^\| `jit\.(?:" + DROP_RE + r")` \|[^\n]*\n", "", text, flags=re.M)
    assert "<<<<<<<" not in text and ">>>>>>>" not in text and "=======" not in text, path
    for w in DROP.split("|"):
        assert "jit." + w not in text, (path, w)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text.replace("\n", "\r\n") if crlf else text)
    print(f"{path}: {n} conflict(s) with both sides kept, {a} paragraph(s) and {b} row(s) left out")
