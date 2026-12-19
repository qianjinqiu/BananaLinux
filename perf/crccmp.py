# .ref/perf/crccmp.py <baseline log> <new log> : the 3D layer's checksum windows of two runs, frame range by frame range
# (render.gengis_crc=1 at normal speed, where every frame is drawn): how many of the new run's windows have the
# baseline's checksum, which differ. Also counted: lines that say a line or a unit differs (render.2d_verify,
# render.gengis_verify).
import re
import sys


def windows(path):
    out = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            m = re.search(r'\[gengis\] crc frames (\S+): (\w+)', line)
            if m:
                out.append((m.group(1), m.group(2)))
    return out


def differing_lines(path):
    n = 0
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            if re.search(r'differ', line, re.I) and not re.search(r'0 differ|no line differs|differ 0|with 0 ', line, re.I):
                n += 1
    return n


b = dict(windows(sys.argv[1]))
new = windows(sys.argv[2])
same = sum(1 for f, c in new if b.get(f) == c)
other = [(f, c, b.get(f)) for f, c in new if f in b and b[f] != c]
print(f'3D checksums: {same} of {len(new)} windows like the baseline ({len(other)} differ, '
      f'{sum(1 for f, c in new if f not in b)} not in it); lines saying "differ": {differing_lines(sys.argv[2])}')
for f, c, bc in other[:3]:
    print(f'   first differences: frames {f}: new {c}, baseline {bc}')
