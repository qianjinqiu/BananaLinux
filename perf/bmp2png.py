#!/usr/bin/env python
# perf/bmp2png.py <in.bmp> <out.png> [<in.bmp> <out.png> ...]: a 24-bit BMP (tests/menu_fps_test.c's dump) as a PNG,
# each pixel made SCALE by SCALE (env, default 2) to look at
import os, sys
from PIL import Image
for i in range(1, len(sys.argv), 2):
    im = Image.open(sys.argv[i]).convert('RGB')
    k = int(os.environ.get('SCALE', '2'))
    im = im.resize((im.width * k, im.height * k), Image.NEAREST)
    im.save(sys.argv[i + 1])
    print(sys.argv[i + 1], im.size)
