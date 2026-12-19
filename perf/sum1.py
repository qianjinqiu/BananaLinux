#!/usr/bin/env python
# perf/sum1.py <run> [<run> ...]: a line on each of the kit's runs (E:\bananaos\.ref\perf\runs\<run>): every window's
# emulated frames a second and, in brackets, the frames the panels got (kms.stats), their means, what the threads cost
# over the window (ms/s: the emulator's, the 2D thread's, the presenter's, the three Gengis threads' sum), the shader
# and what its pass cost on the GPU, and the SoC's clock and temperature at the start and the end of the window and the
# hottest reading of it (the log's line: "N frames shown in T s (drawn/s), M emulated").
#   python sum1.py q9-ff3 s10-ff-none        env W=<characters per list of windows> (default 150)
import os, re, sys

R = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'runs')


def rd(*p):
    try:
        with open(os.path.join(*p), 'r', errors='replace') as f:
            return f.read()
    except OSError:
        return ''


def snap(d, run, which):
    s = rd(d, 'out', run, which + '.txt')
    clock = re.search(r'^_clock (\d+)', s, re.M)
    temp = re.search(r'^_temp cpu-thermal (\d+)', s, re.M)          # millidegrees
    cool = re.search(r'^_cooling cpufreq-cpu0 (\d+)', s, re.M)
    return ((int(clock.group(1)) // 1000 if clock else 0), (int(temp.group(1)) / 1e3 if temp else 0.0),
            (int(cool.group(1)) if cool else 0))


for run in sys.argv[1:]:
    d = os.path.join(R, run)
    log = rd(d, 'logs', run + '.log')
    rep = rd(d, 'report.txt')
    w = [(float(a), float(b)) for a, b in re.findall(r'frames shown in [\d.]+ s \(([\d.]+)/s\), ([\d.]+) emulated', log)]
    th = {}
    for v, name in re.findall(r'^\s*([\d.]+) ms/s\s+(\S+)\s*$', rep, re.M):
        if float(v) > 1:
            th[name] = th.get(name, 0.0) + float(v)
    found = re.findall(r'^\[kms\] (shader [a-z0-9-]+: (?:on|unavailable)[^\n]*|rgb565: frames[^\n]*)', log, re.M)
    sh = next((m for m in found if m.startswith('shader')), found[0] if found else None)
    gpu = re.findall(r'^\[kms\] shader: ([\d.]+) ms a frame on average, ([\d.]+) at most', log, re.M)
    ff = re.findall(r'^\[kms\] fast-forward ([\d.]+)x', log, re.M)
    b = snap(d, run, 'before')
    a = snap(d, run, 'after')
    tl = rd(d, 'out', run, 'timeline.txt')
    temps = [int(x) / 1e3 for x in re.findall(r'^\d\d:\d\d:\d\d \d+ (\d+) cooling', tl, re.M)]
    at = {}
    for c in [int(x) // 1000 for x in re.findall(r'^\d\d:\d\d:\d\d (\d+) \d+ cooling', tl, re.M)]:
        at[c] = at.get(c, 0) + 1
    emu = [b for _, b in w]
    drawn = [a for a, _ in w]
    print('%-14s emu %s' % (run, ' '.join('%.1f(%.0f)' % (b, a) for a, b in w)[:int(os.environ.get('W', '150'))]))
    print('%-14s   mean %.1f emu/s, %.1f drawn/s (%d windows); ff %s' % (
        '', sum(emu) / len(emu) if emu else 0, sum(drawn) / len(drawn) if drawn else 0, len(w), ','.join(ff[:1]) or '-'))
    print('%-14s   threads ms/s: emu %.0f, 2d %.0f, presenter %.0f, gengis %.0f, audio %.0f | %s%s' % (
        '', th.get('bds-emu', 0), th.get('bananads-2d', 0), th.get('bananads', 0), th.get('bds-gengis', 0),
        th.get('bds-audio', 0), sh or 'no shader line',
        ('; GPU %.1f ms a frame (max %.1f)' % (float(gpu[-1][0]), float(gpu[-1][1])) if gpu else '')))
    print('%-14s   window from %.1f C at %d MHz (cooling %d) to %.1f C at %d MHz (cooling %d); hottest %.1f C; seconds at %s MHz' % (
        '', b[1], b[0], b[2], a[1], a[0], a[2], max(temps) if temps else 0,
        '/'.join(str(c) for c in sorted(at, reverse=True))))
