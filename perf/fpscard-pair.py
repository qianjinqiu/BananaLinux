#!/usr/bin/env python
# perf/fpscard-pair.py <run> [<run> ...]: the FPS counter's card before and after, the top-left 560 x 110 of each panel
# picture at 2x, side by side (perf/fpscard-before.sh drew the "before" ones; queue12's kms.frame_dump captures are the
# "after"): perf/host-shots/fpscard-<run>.png
import os, sys
from PIL import Image, ImageDraw
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'runs')
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'host-shots')
for run in sys.argv[1:]:
    pics = []
    for which in ('before', run):
        p = os.path.join(R, run, which + '.xrgb' if which == 'before' else run + '.xrgb')
        d = open(p, 'rb').read()
        im = Image.frombytes('RGB', (1024, 768), d[:1024 * 768 * 4], 'raw', 'BGRX')
        pics.append(im.crop((0, 0, 560, 110)).resize((1120, 220), Image.NEAREST))
    out = Image.new('RGB', (1120, 220 * 2 + 24 * 2), (24, 24, 28))
    dr = ImageDraw.Draw(out)
    dr.text((8, 5), 'before (0.8.0.4 and the first 0.8.0.5 build)', fill=(230, 230, 230))
    out.paste(pics[0], (0, 24))
    dr.text((8, 24 + 220 + 5), 'after (the card is as long as its words)', fill=(230, 230, 230))
    out.paste(pics[1], (0, 24 + 220 + 24))
    name = os.path.join(OUT, 'fpscard-' + run + '.png')
    os.makedirs(OUT, exist_ok=True)
    out.save(name)
    print(name, out.size)
