#!/usr/bin/env python
# perf/perf-doc.py: BananaDS's docs/PERF.md gets the fast-forward section again from the round's notes
# (.ref/notes/perf/perf-section.md): the section is the end of PERF.md, from its heading ("## Fast-forward at 4x: ...").
# The notes are where it is edited; a change there is copied here and committed (a Buildroot patch by mk-bds-patches.sh).
import io, sys

notes = r'E:/bananaos/.ref/notes/perf/perf-section.md'
doc = r'E:/bananaos/.ref/bds-perf/bananads/docs/PERF.md'
heading = '## Fast-forward at 4x: the emulator'
section = io.open(notes, encoding='utf-8', newline='').read().replace('\r\n', '\n').rstrip('\n') + '\n'
text = io.open(doc, encoding='utf-8', newline='').read().replace('\r\n', '\n')
i = text.index(heading)
# the heading starts its line, and is the last section: what follows it to the end of the file is the section
assert i == 0 or text[i - 1] == '\n', 'the heading does not start a line'
assert text.count(heading) == 1, 'the heading is not unique'
before = text[:i].rstrip('\n') + '\n\n'
new = before + section
if '--check' in sys.argv:
    print('the same' if new == text else 'DIFFERS: %d -> %d bytes' % (len(text), len(new)))
else:
    io.open(doc, 'w', encoding='utf-8', newline='\n').write(new)
    print('PERF.md: the section replaced (%d bytes of section)' % len(section))
