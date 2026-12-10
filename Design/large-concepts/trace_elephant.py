"""Traces elephants/user-elephant-source.png into elephants/user-elephant.svg (needs: pip install potracer)."""
import os
import numpy as np, potrace
from PIL import Image, ImageFilter
here = os.path.dirname(os.path.abspath(__file__))
im = Image.open(os.path.join(here, 'elephants', 'user-elephant-source.png')).convert('RGBA')
bg = Image.new('RGBA', im.size, (255, 255, 255, 255)); bg.alpha_composite(im)
g = bg.convert('L')
S = 4  # trace at 4× with a slight blur, for smooth curves
g = g.resize((g.width * S, g.height * S), Image.LANCZOS).filter(ImageFilter.GaussianBlur(2))
mask = np.array(g) < 128
path = potrace.Bitmap(mask).trace(turdsize=40, alphamax=1.0, opticurve=True, opttolerance=0.3)
def pt(p): return f'{p.x / S:.2f} {p.y / S:.2f}'
d = []
for curve in path:
    pts = [curve.start_point] + [s.end_point for s in curve.segments]
    if min(q.x for q in pts) <= 1 and min(q.y for q in pts) <= 1:
        continue  # the image's own edge, not part of the elephant
    d.append('M' + pt(curve.start_point))
    for seg in curve.segments:
        d.append(('C' + pt(seg.c1) + ' ' + pt(seg.c2) + ' ' + pt(seg.end_point)) if not seg.is_corner
                 else ('L' + pt(seg.c) + ' L' + pt(seg.end_point)))
    d.append('Z')
mask[:2, :] = mask[-2:, :] = False; mask[:, :2] = mask[:, -2:] = False
ys, xs = np.nonzero(mask)
x0, y0, x1, y1 = xs.min() / S, ys.min() / S, xs.max() / S, ys.max() / S
pad = 4
vb = f'{x0 - pad:.1f} {y0 - pad:.1f} {x1 - x0 + 2 * pad:.1f} {y1 - y0 + 2 * pad:.1f}'
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="{vb}"><path fill="currentColor" fill-rule="evenodd" d="{" ".join(d)}"/></svg>'
open(os.path.join(here, 'elephants', 'user-elephant.svg'), 'w').write(svg)
print(len(path), 'curves; viewBox', vb, '; bytes', len(svg))
