"""The Large Items icon: the elephant (elephants/user-elephant.svg, traced from
elephants/user-elephant-source.png by trace_elephant.py) in a 16:9 video frame styled like the
app icon's photo cards (white border, sky, drop shadow), with a play button.

Writes large-items-icon.svg. To update the app: `node render.js` renders it to large-items-icon.png
(and a preview on the Home cards, large-concepts-sheet.png); then save that PNG, as RGB at
512×512, over TooManySelfies/Assets.xcassets/LargeItemsIcon.imageset/LargeItemsIcon.png."""
import os, re
here = os.path.dirname(os.path.abspath(__file__))
defs = '''<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FF9A5A"/><stop offset="1" stop-color="#FF3D7F"/></linearGradient>
  <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#BFE4FF"/><stop offset="1" stop-color="#EEF7FF"/></linearGradient>
  <filter id="shadow" x="-30%" y="-30%" width="160%" height="160%">
    <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#000" flood-opacity="0.28"/></filter>
  <radialGradient id="eleShade" cx="0.4" cy="0.3" r="0.8">
    <stop offset="0" stop-color="#B4B9C4"/><stop offset="0.6" stop-color="#9599A6"/><stop offset="1" stop-color="#737886"/></radialGradient>
  <clipPath id="win"><rect x="22" y="22" width="592" height="333" rx="24"/></clipPath>
</defs><rect width="1024" height="1024" fill="url(#bg)"/>'''

# The frame: 636×377, a 16:9 window inside a white border, the same border and corners as the photo cards.
W, H = 636, 377
SCALE = 1.6

def elephant(file, box, cx, cy, color):
    svg = open(os.path.join(here, 'elephants', file)).read()
    if color and color.startswith('url('):
        svg = svg.replace('fill="currentColor"', f'fill="{color}"')
    svg = re.sub(r'<svg ([^>]*?)width="\d+" height="\d+"', lambda m: f'<svg {m.group(1)}x="{cx - box/2}" y="{cy - box/2}" width="{box}" height="{box}"', svg, count=1)
    return f'<g style="color:{color}">{svg}</g>'

def play(x, y, r=74):
    k = r / 118
    return f'''<g transform="translate({x} {y}) scale({k:.3f})" filter="url(#shadow)"><circle r="118" fill="#FFFFFF" opacity="0.95"/>
  <path d="M-34 -58 L62 0 L-34 58 Z" fill="#FF5A6E" stroke="#FF5A6E" stroke-width="14" stroke-linejoin="round"/></g>'''

def icon(file, box, ex, ey, color):
    return f'''<g transform="translate(512 512) scale({SCALE}) translate({-W/2} {-H/2})">
  <g filter="url(#shadow)"><rect width="{W}" height="{H}" rx="40" fill="#FFFFFF"/></g>
  <rect x="22" y="22" width="592" height="333" rx="24" fill="url(#sky)"/>
  <g clip-path="url(#win)">{elephant(file, box, ex, ey, color)}</g>
  {play(W/2, H/2)}
</g>'''

# The elephant is 360 across, left of center so the play button sits between his front and back legs.
concepts = {
  'large-items-icon': icon('user-elephant.svg', 360, 280, 192, 'url(#eleShade)'),
}
for name, body in concepts.items():
    open(os.path.join(here, name + '.svg'), 'w').write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{defs}{body}</svg>')
print('\n'.join(concepts))
