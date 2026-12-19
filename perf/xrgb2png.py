#!/usr/bin/env python
# perf/xrgb2png.py <in.xrgb> <out.png> <width> <height>: a panel's picture as kms.frame_dump wrote it (XRGB8888, a row
# of <width> pixels a line) as a PNG, and its top-left corner 560 x 110 at 2x beside it (<out>-corner.png): to look at
# what was drawn over the game (the FPS counter)
import sys
from PIL import Image
src, out, w, h = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
d = open(src, 'rb').read()
im = Image.frombytes('RGB', (w, h), d[:w * h * 4], 'raw', 'BGRX')
im.save(out)
c = im.crop((0, 0, min(560, w), min(110, h)))
c = c.resize((c.width * 2, c.height * 2), Image.NEAREST)
c.save(out[:-4] + '-corner.png')
print(out, im.size, c.size)
