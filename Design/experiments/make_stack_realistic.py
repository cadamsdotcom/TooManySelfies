"""EXPERIMENT (not used): a more realistic take on the "Stack" app icon as SVG, with configurable colours.

    python3 make_stack.py            # writes variants/*.svg and icon-a-stack.svg (the chosen one)
"""
import os

SKINS = {
    #          light      mid        shade      ear        nose/line
    "light":  ("#FFE6CC", "#FFD0A6", "#E3A274", "#F0B88C", "#C98358"),
    "medium": ("#F3C9A0", "#DDA272", "#B9784B", "#CB8D5F", "#9A5E36"),
    "deep":   ("#B67A52", "#8D5534", "#653A21", "#7A4A2C", "#4E2A15"),
}
LIPS = {"light": "#C9675D", "medium": "#A8564A", "deep": "#6E3329"}
HAIRS = {"brown": ("#6A4130", "#3A231B"), "black": ("#3A3A44", "#141418"),
         "blonde": ("#F2CF7A", "#C6943E"), "auburn": ("#B5532C", "#6E2A14")}


HEAD = ("M170 78 C222 78 248 116 248 164 C248 206 228 240 200 256 C190 262 180 266 170 266 "
        "C160 266 150 262 140 256 C112 240 92 206 92 164 C92 116 118 78 170 78 Z")
HAIR = ("M86 176 C76 112 102 64 158 56 C210 49 250 76 256 126 C259 148 254 168 251 180 "
        "C247 152 238 130 224 118 C200 132 164 128 138 112 C120 124 104 146 97 178 Z")


def person(blink, s_line, lip):
    """One portrait, in the card's 340×420 coordinates."""
    if blink:
        eyes = f"""
      <path d="M122 168 Q140 178 158 168" stroke="#2A1810" stroke-width="3.4" fill="none" stroke-linecap="round"/>
      <path d="M182 168 Q200 178 218 168" stroke="#2A1810" stroke-width="3.4" fill="none" stroke-linecap="round"/>
      <path d="M127 172 L124 177 M134 175 L132 180 M141 176 L141 181 M199 176 L199 181 M206 175 L208 180 M213 172 L216 177"
            stroke="#2A1810" stroke-width="1.8" stroke-linecap="round"/>
      <path d="M122 166 Q140 158 158 166 M182 166 Q200 158 218 166" stroke="{s_line}" stroke-width="2" fill="none" opacity="0.45"/>"""
        mouth = f"""
      <path d="M146 228 Q170 242 194 228 Q170 236 146 228 Z" fill="{lip}"/>
      <path d="M146 228 Q170 238 194 228" stroke="#7A2E2A" stroke-width="2.4" fill="none" stroke-linecap="round"/>"""
    else:
        eye = lambda cx: f"""
      <ellipse cx="{cx}" cy="164" rx="20" ry="9" fill="{s_line}" opacity="0.22" filter="url(#soft)"/>
      <path d="M{cx-17} 168 Q{cx} 155 {cx+17} 168 Q{cx} 177 {cx-17} 168 Z" fill="#FBF8F4"/>
      <g clip-path="url(#eye{cx})">
        <circle cx="{cx+1}" cy="167" r="8" fill="url(#iris)"/>
        <circle cx="{cx+1}" cy="167" r="3.8" fill="#120A06"/>
        <circle cx="{cx+3.6}" cy="164.2" r="2.1" fill="#FFFFFF"/>
        <path d="M{cx-17} 168 Q{cx} 155 {cx+17} 168" stroke="#000" stroke-width="5" fill="none" opacity="0.18"/>
      </g>
      <path d="M{cx-18} 167.5 Q{cx} 152 {cx+18} 166.5" stroke="#24150E" stroke-width="3.2" fill="none" stroke-linecap="round"/>
      <path d="M{cx-13} 173 Q{cx} 178 {cx+13} 173" stroke="{s_line}" stroke-width="1.4" fill="none" opacity="0.5"/>"""
        eyes = eye(140) + eye(200)
        mouth = f"""
      <path d="M137 210 Q131 222 138 232" stroke="{s_line}" stroke-width="3" fill="none" opacity="0.28" filter="url(#soft)"/>
      <path d="M203 210 Q209 222 202 232" stroke="{s_line}" stroke-width="3" fill="none" opacity="0.28" filter="url(#soft)"/>
      <path d="M145 223 Q170 256 195 223" stroke="{lip}" stroke-width="6" fill="none" stroke-linecap="round"/>
      <path d="M143 221 Q170 254 197 221 Q170 229 143 221 Z" fill="#5E1A1C"/>
      <path d="M149 224 Q170 231 191 224 L188.5 231 Q170 237 151.5 231 Z" fill="#F7F3EC"/>
      <path d="M151.5 231 Q170 237 188.5 231" stroke="#D8CFC2" stroke-width="1.2" fill="none"/>
      <path d="M140 221 Q155 214 170 218.5 Q185 214 200 221 Q170 227 140 221 Z" fill="{lip}"/>
      <path d="M156 248 Q170 253 184 248" stroke="#FFFFFF" stroke-width="2.5" fill="none" opacity="0.25" stroke-linecap="round"/>
      <ellipse cx="170" cy="258" rx="14" ry="4" fill="{s_line}" opacity="0.25" filter="url(#soft)"/>"""

    return f"""
    <g clip-path="url(#photo)">
      <rect x="22" y="22" width="296" height="376" fill="url(#scene)"/>
      <g filter="url(#bokeh)" opacity="0.75">
        <circle cx="60" cy="300" r="70" fill="#8CCB7E"/><circle cx="290" cy="290" r="80" fill="#79B970"/>
        <circle cx="250" cy="80" r="46" fill="#FFF4C8"/><circle cx="70" cy="110" r="36" fill="#BFE3B0"/>
        <circle cx="300" cy="170" r="30" fill="#A6D896"/>
      </g>
      <!-- torso -->
      <path d="M26 400 C36 330 88 312 132 302 L208 302 C252 312 304 330 314 400 Z" fill="url(#shirt)"/>
      <path d="M70 340 C90 360 96 380 98 400 M270 340 C250 360 244 380 242 400" stroke="#000" stroke-width="10"
            fill="none" opacity="0.10" filter="url(#soft)"/>
      <!-- neck -->
      <path d="M146 230 L146 300 Q170 318 194 300 L194 230 Z" fill="url(#neck)"/>
      <path d="M140 300 Q170 330 200 300" stroke="url(#shirtDark)" stroke-width="9" fill="none" stroke-linecap="round"/>
      <!-- ears -->
      <ellipse cx="94" cy="176" rx="12" ry="22" fill="url(#ear)"/><ellipse cx="246" cy="176" rx="12" ry="22" fill="url(#ear)"/>
      <path d="M92 166 Q86 176 93 188 M248 166 Q254 176 247 188" stroke="{s_line}" stroke-width="2.4" fill="none" opacity="0.5"/>
      <!-- head -->
      <path d="{HEAD}" fill="url(#skin)"/>
      <g clip-path="url(#head)">
        <ellipse cx="250" cy="185" rx="46" ry="100" fill="{s_line}" opacity="0.32" filter="url(#softer)"/>
        <ellipse cx="170" cy="282" rx="80" ry="26" fill="{s_line}" opacity="0.30" filter="url(#softer)"/>
        <ellipse cx="124" cy="196" rx="20" ry="12" fill="#FFFFFF" opacity="0.22" filter="url(#soft)"/>
        <ellipse cx="128" cy="204" rx="17" ry="9" fill="#FF6E6E" opacity="0.20" filter="url(#soft)"/>
        <ellipse cx="212" cy="204" rx="17" ry="9" fill="#FF6E6E" opacity="0.20" filter="url(#soft)"/>
        <path d="M96 176 C104 146 120 124 138 112 C164 128 200 132 224 118 C238 130 247 152 251 180 L251 196
                 C244 166 232 146 220 136 C196 148 162 146 138 132 C122 146 108 166 100 196 Z"
              fill="{s_line}" opacity="0.30" filter="url(#soft)"/>
      </g>
      <!-- brows -->
      <path d="M120 150 Q138 139 158 145 Q140 144.5 122 154 Z" fill="url(#hair)"/>
      <path d="M220 150 Q202 139 182 145 Q200 144.5 218 154 Z" fill="url(#hair)"/>
      {eyes}
      <!-- nose -->
      <path d="M176 170 Q182 194 184 204" stroke="{s_line}" stroke-width="7" fill="none" opacity="0.28" filter="url(#soft)"/>
      <path d="M165 178 Q164 194 163 200" stroke="#FFFFFF" stroke-width="4" fill="none" opacity="0.25" filter="url(#soft)"/>
      <path d="M158 207 Q170 216 184 207" stroke="{s_line}" stroke-width="2.6" fill="none" stroke-linecap="round" opacity="0.85"/>
      <ellipse cx="163" cy="209" rx="3.6" ry="2.2" fill="{s_line}" opacity="0.6"/>
      <ellipse cx="179" cy="209" rx="3.6" ry="2.2" fill="{s_line}" opacity="0.6"/>
      {mouth}
      <!-- hair -->
      <path d="{HAIR}" fill="url(#hair)"/>
      <path d="M110 120 C130 84 176 70 222 84 M124 100 C156 78 200 76 238 104 M150 70 C190 60 230 76 248 116
               M106 150 C112 132 124 120 136 114" stroke="#FFFFFF" stroke-width="4" fill="none" stroke-linecap="round" opacity="0.09"/>
      <path d="M112 146 C126 126 140 118 160 116" stroke="#000" stroke-width="4" fill="none" opacity="0.18" filter="url(#soft)"/>
      <!-- a little glare on the print -->
      <path d="M22 22 L190 22 L22 230 Z" fill="#FFFFFF" opacity="0.07"/>
    </g>"""


def svg(bg, shirt, skin="light", hair="brown", star="#FFC83D"):
    s_light, s_mid, s_shade, s_ear, s_line = SKINS[skin]
    h_top, h_bottom = HAIRS[hair]
    shirt_light, shirt_dark = shirt
    lip = LIPS[skin]

    def card(id_, blink):
        return f"""
  <symbol id="{id_}" viewBox="0 0 340 420">
    <rect width="340" height="420" rx="40" fill="#FFFFFF"/>{person(blink, s_line, lip)}
  </symbol>"""

    star_path = ("M0 -34 L8.23 -11.33 L32.34 -10.51 L13.31 4.33 L19.98 27.51 L0 14 "
                 "L-19.98 27.51 L-13.31 4.33 L-32.34 -10.51 L-8.23 -11.33 Z")
    eye_clip = lambda cx: (f'<clipPath id="eye{cx}"><path d="M{cx-17} 168 Q{cx} 155 {cx+17} 168 '
                           f'Q{cx} 177 {cx-17} 168 Z"/></clipPath>')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="{bg[0]}"/><stop offset="1" stop-color="{bg[1]}"/></linearGradient>
  <linearGradient id="scene" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#BFE2FF"/><stop offset="0.55" stop-color="#E4F3FF"/><stop offset="1" stop-color="#CFE9C4"/></linearGradient>
  <radialGradient id="skin" cx="0.36" cy="0.36" r="0.8">
    <stop offset="0" stop-color="{s_light}"/><stop offset="0.55" stop-color="{s_mid}"/><stop offset="1" stop-color="{s_shade}"/></radialGradient>
  <radialGradient id="ear" cx="0.4" cy="0.4" r="0.8">
    <stop offset="0" stop-color="{s_mid}"/><stop offset="1" stop-color="{s_ear}"/></radialGradient>
  <linearGradient id="neck" x1="0" y1="0" x2="1" y2="0">
    <stop offset="0" stop-color="{s_mid}"/><stop offset="1" stop-color="{s_shade}"/></linearGradient>
  <radialGradient id="iris" cx="0.45" cy="0.4" r="0.7">
    <stop offset="0" stop-color="#9A6A3E"/><stop offset="1" stop-color="#3E2414"/></radialGradient>
  <linearGradient id="hair" x1="0" y1="0" x2="0.4" y2="1">
    <stop offset="0" stop-color="{h_top}"/><stop offset="1" stop-color="{h_bottom}"/></linearGradient>
  <linearGradient id="shirt" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="{shirt_light}"/><stop offset="1" stop-color="{shirt_dark}"/></linearGradient>
  <linearGradient id="shirtDark" x1="0" y1="0" x2="1" y2="0">
    <stop offset="0" stop-color="{shirt_dark}"/><stop offset="1" stop-color="{shirt_dark}"/></linearGradient>
  <filter id="shadow" x="-30%" y="-30%" width="160%" height="160%">
    <feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#000" flood-opacity="0.28"/></filter>
  <filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="3"/></filter>
  <filter id="softer" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="14"/></filter>
  <filter id="bokeh" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="16"/></filter>
  <clipPath id="photo"><rect x="22" y="22" width="296" height="376" rx="24"/></clipPath>
  <clipPath id="head"><path d="{HEAD}"/></clipPath>
  {eye_clip(140)}{eye_clip(200)}
{card("card-happy", False)}
{card("card-blink", True)}
</defs>
<rect width="1024" height="1024" fill="url(#bg)"/>
<g transform="translate(512 500) scale(1.55)">
  <g filter="url(#shadow)">
    <g transform="translate(0 35) rotate(-6) translate(-218 0)"><use href="#card-blink" x="-170" y="-210" width="340" height="420"/></g>
    <g transform="translate(0 35) rotate(6) translate(218 0)"><use href="#card-blink" x="-170" y="-210" width="340" height="420"/></g>
    <use href="#card-happy" x="-170" y="-210" width="340" height="420"/>
  </g>
</g>
<g transform="translate(768 188)" filter="url(#shadow)">
  <circle r="80" fill="{star}"/><circle r="80" fill="none" stroke="#FFFFFF" stroke-width="12"/>
  <path transform="scale(1.25)" d="{star_path}" fill="#FFFFFF"/>
</g>
</svg>
"""


VARIANTS = [
    # name,              background gradient,      shirt (light, dark),     skin,     hair
    ("1-coral-teal",     ("#FF9A5A", "#FF3D7F"),   ("#2DD4BF", "#0F8F80"),  "light",  "brown"),
    ("2-sunset-denim",   ("#FF8A4C", "#8E44FF"),   ("#5B8DEF", "#2B4FA8"),  "light",  "brown"),
    ("3-mint-coral",     ("#3EE6B0", "#2F7BEF"),   ("#FF7A6B", "#D9433A"),  "medium", "black"),
    ("4-night-pink",     ("#2A2672", "#7C3AED"),   ("#FF6B9A", "#D6336C"),  "light",  "auburn"),
    ("5-lemon-navy",     ("#FFE066", "#FF9E45"),   ("#3B5BDB", "#1C2F80"),  "deep",   "black"),
    ("6-lilac-green",    ("#C08BFF", "#FFB27A"),   ("#34D27B", "#178A4C"),  "light",  "blonde"),
]
CHOSEN = "1-coral-teal"

if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    os.makedirs(os.path.join(here, "realistic-variants"), exist_ok=True)
    for name, bg, shirt, skin, hair in VARIANTS:
        doc = svg(bg, shirt, skin, hair)
        open(os.path.join(here, "realistic-variants", f"stack-{name}.svg"), "w").write(doc)
        # Experiments only: never overwrite the real icon (../icon-a-stack.svg).
    print("wrote", len(VARIANTS), "variants; chosen:", CHOSEN)
