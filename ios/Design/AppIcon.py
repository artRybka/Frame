"""The app's icon: a paper F lying on a second F turned half round, their middle arms two petals bent up off their stems.

    python3 AppIcon.py out && node AppIcon-shoot.js out && python3 AppIcon.py out compose

writes out/AppIcon.png and out/AppIcon-dark.png (1024 px), to be copied into
Frame/Resources/Assets.xcassets/AppIcon.appiconset. The flat cut and the two petals are drawn as SVG
and photographed by Chromium (Playwright); the shadows are worked out here: each raised outline seen
from every point of a lamp and laid on the ground (Mateusz 2026-12-09: "Musi wyglądać idealnie. Jakby
faktycznie rzucany przez wycięte kawałki papieru.").
"""
import json, math, re, sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
CREAM, DARK, WHITE, GREY_D = "#EDE9DE", "#141311", "#F1EEE6", "#262422"
RED, RED_D = "#B8432F", "#D2573F"
AL, BE = 1.0, 0.0     # a petal bends along its stem: nothing of it is off the ground there
H0 = 24               # how high the paper lies over the turned letter
CUT = [693.0, 385.0]  # where the beak is cut straight across, as a serif's

DEFS = """<defs>
<filter id="grain" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="2" seed="4"/>
  <feColorMatrix type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 .9 -.28"/></filter>
<filter id="fibre" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency="0.012 0.02" numOctaves="3" seed="9"/>
  <feColorMatrix type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 .7 -.3"/></filter>
<filter id="cast" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="16"/></filter>
<filter id="near" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="4"/></filter>
<linearGradient id="lit" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".16"/><stop offset=".6" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".07"/></linearGradient>
</defs>"""


def cut(frag, dark, red=None):
    """Cream paper with a window cut in it, lying on red. frag(on, off) draws the window in mask colours."""
    paper, under = (DARK, red or RED_D) if dark else (CREAM, red or RED)
    hole, sheet = frag("#fff", "#000"), frag("#000", "#fff")
    g = (f'<mask id="mh" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#000"/>{hole}</mask>'
         f'<mask id="ms" maskUnits="userSpaceOnUse" x="-100" y="-100" width="1300" height="1300"><rect x="-100" y="-100" width="1300" height="1300" fill="#fff"/>{sheet}</mask>'
         f'<mask id="ml" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#000"/><g transform="translate(4 4)">{hole}</g></mask>')
    g += f'<rect width="1024" height="1024" fill="{under}"/><rect width="1024" height="1024" filter="url(#grain)" opacity=".09"/>'
    g += (f'<g mask="url(#mh)"><g filter="url(#cast)" transform="translate(12 18)" opacity="{.5 if not dark else .7}"><rect x="-100" y="-100" width="1300" height="1300" mask="url(#ms)"/></g>'
          f'<g filter="url(#near)" transform="translate(3 4)" opacity=".4"><rect x="-100" y="-100" width="1300" height="1300" mask="url(#ms)"/></g></g>')
    g += (f'<g mask="url(#ms)"><rect width="1024" height="1024" fill="{paper}"/><rect width="1024" height="1024" fill="url(#lit)"/>'
          f'<rect width="1024" height="1024" filter="url(#grain)" opacity=".11"/>'
          f'<rect width="1024" height="1024" fill="#fff" opacity="{.85 if not dark else .3}" mask="url(#ml)"/></g>')
    return g

def path(d, tr=""): return lambda on, off: f'<path d="{d}" fill="{on}" transform="{tr}"/>'

def d_of(segs, turn=False):
    f = (lambda x, y: (1024 - x, 1024 - y)) if turn else (lambda x, y: (x, y))
    out = []
    for g in segs:
        if g[0] == "A": x, y = f(g[4], g[5]); out.append(f"A{g[1]} {g[2]} 0 0 {g[3]} {x} {y}")
        else: x, y = f(g[1], g[2]); out.append(f"{g[0]}{x} {y}")
    return " ".join(out) + " Z"

def set_cut(H, c):
    th = math.asin((c - 256 - H) / H)
    CUT[0], CUT[1] = round(488 + 236 * math.cos(th), 1), c
    return th

def cutform(H):
    xc, c = CUT
    return (f"M724 -50 H1100 V1100 H300 V{1024 - c} H{1024 - xc} A236 {H} 0 0 0 536 768 H724 V512 H300 V256 "
            f"H488 A236 {H} 0 0 1 {xc} {c} H724 Z")

def layers(dark, S, H, und, pap, tone=1.0):
    """The flat cut and the two petals as pictures of their own; the shadows between them are worked out, not drawn."""
    T = f"translate(512 512) scale({S}) translate(-512 -512)"
    segs = [("M", 300, 512), ("L", 300, 256), ("L", 488, 256), ("A", 236, H, 1, CUT[0], CUT[1]), ("L", 724, CUT[1]), ("L", 724, 512)]
    r, c = d_of(segs), d_of(segs, True)
    g = cut(path(cutform(H), T), dark, red=und)
    if not dark: g = g.replace(f'fill="{CREAM}"', f'fill="{pap}"', 1)
    hi, lo = ((.15, .16) if dark else (.5, .1))
    lit2 = (f'<linearGradient id="lit2" x1="1" y1="1" x2="0" y2="0"><stop offset="0" stop-color="#fff" stop-opacity="{hi * tone}"/><stop offset=".6" stop-color="#fff" stop-opacity="0"/>'
            f'<stop offset="1" stop-color="#000" stop-opacity="{lo * tone}"/></linearGradient>')
    ur = f'<rect width="1024" height="1024" fill="{und}"/>'
    base = g.replace(ur, f'<defs>{lit2}</defs>{ur}<rect width="1024" height="1024" fill="url(#lit2)"/>', 1)
    A, B = AL / 424, BE / 256
    n2 = A * A + B * B
    def grad(i, turn, stops):
        x1, y1, sx = (724, 512, -1) if turn else (300, 512, 1)
        return (f'<linearGradient id="{i}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" x2="{x1 + sx * A / n2}" y2="{y1 + sx * B / n2}">' +
                "".join(f'<stop offset="{o}" stop-color="{col}" stop-opacity="{op}"/>' for o, col, op in stops) + '</linearGradient>')
    out = {"base": base}
    for p, n, turn, col, light in ((r, "r", True, und, "lit2"), (c, "c", False, pap, "lit")):
        shade = ([(0, "#000", 0), (.15, "#000", 0), (.6, "#000", .09 if dark else .04), (1, "#000", .3 if dark else .13)] if turn else
                 [(0, "#fff", 0), (.15, "#fff", 0), (.6, "#fff", .035 if dark else .2), (1, "#fff", .11 if dark else .6)])
        d = (f'<defs>{lit2}{grad("gs", turn, shade)}{grad("ge", turn, [(0, "#fff", 0), (.12, "#fff", 0), (.45, "#fff", 1)])}'
             f'<mask id="ke" maskUnits="userSpaceOnUse" x="-400" y="-400" width="1900" height="1900"><rect x="-400" y="-400" width="1900" height="1900" fill="url(#ge)"/></mask>'
             f'<clipPath id="cp"><path d="{p}"/></clipPath><clipPath id="sp"><path d="{p}" transform="{T}"/></clipPath></defs>')
        out[n] = (d + f'<g clip-path="url(#sp)"><rect width="1024" height="1024" fill="{col}"/><rect width="1024" height="1024" fill="url(#{light})"/>'
                  f'<rect width="1024" height="1024" filter="url(#grain)" opacity=".1"/></g>'
                  f'<g transform="{T}"><g clip-path="url(#cp)"><rect x="-200" y="-200" width="1500" height="1500" fill="url(#gs)"/>'
                  f'<g mask="url(#ke)"><path d="{p}" fill="none" stroke="#fff" stroke-opacity="{.6 if not dark else .1}" stroke-width="2.5" transform="translate(1.2 1.2)"/></g></g></g>')
    return out

def sheet_h(y):
    """The paper comes down to the ground towards the icon's top and bottom edges."""
    d = np.abs(np.asarray(y, float) - 512)
    return H0 * np.clip(1 - (d - 300) / 212 * .9, .1, 1)

def dense(pts):
    out = []
    for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
        m = max(2, int(math.hypot(x1 - x0, y1 - y0) / 3))
        out += [(x0 + (x1 - x0) * i / m, y0 + (y1 - y0) * i / m) for i in range(m)]
    return np.array(out)

def petal(H, S, turn):
    pts = [(300, 512), (300, 256), (488, 256)]
    pts += [(488 + 236 * math.cos(a), 256 + H + H * math.sin(a)) for a in np.linspace(-math.pi / 2, math.asin((CUT[1] - 256 - H) / H), 80)] + [(724, CUT[1]), (724, 512)]
    P = dense(pts)
    t = np.clip(AL * (724 - P[:, 0]) / 424 + BE * (512 - P[:, 1]) / 256, 0, 1)
    if not turn: P = 1024 - P
    return 512 + (P - 512) * S, t

def window(H, S):
    """What the paper leaves open, with the lower arm's place (the petal stands for that arm)."""
    pts = [(724, -60), (1100, -60), (1100, 1100), (300, 1100), (300, 256), (488, 256)]
    pts += [(488 + 236 * math.cos(a), 256 + H + H * math.sin(a)) for a in np.linspace(-math.pi / 2, math.asin((CUT[1] - 256 - H) / H), 80)] + [(724, CUT[1])]
    return 512 + (dense(pts) - 512) * S

def cast(P, h, L, soft, n=64, Q=2):
    """The outline P, each point h high, seen from every point of the lamp and laid on the ground."""
    acc = np.zeros((1024 * Q, 1024 * Q), np.float32)
    for i in range(n):
        rr, th = soft * math.sqrt((i + .5) / n), i * 2.39996
        lx, ly = L[0] + rr * math.cos(th), L[1] + rr * math.sin(th)
        im = Image.new("L", (1024 * Q, 1024 * Q), 0)
        ImageDraw.Draw(im).polygon([(float((x + lx * hh) * Q), float((y + ly * hh) * Q)) for (x, y), hh in zip(P, h)], fill=255)
        acc += np.asarray(im, np.float32)
    return np.asarray(Image.fromarray(acc / n).resize((1024, 1024), Image.LANCZOS), np.float32) / 255

def lights(P, h, o):
    L = o["L"]
    key = cast(P, h, L, o["soft"])
    wide = cast(P, h, (L[0] * .8, L[1] * .8), o["wide"], n=90)
    return o["mix"] * key + (1 - o["mix"]) * wide

def sample(img, X, Y):
    x0 = np.clip(np.floor(X).astype(int), 0, 1022); y0 = np.clip(np.floor(Y).astype(int), 0, 1022)
    fx = np.clip(X - x0, 0, 1)[..., None]; fy = np.clip(Y - y0, 0, 1)[..., None]
    return (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy) + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)

def lifted(layer, S, turn, o):
    """A raised petal is nearer the eye: it is seen a little larger, away from the icon's middle. Gives it and how high each point is."""
    Y, X = np.mgrid[0:1024, 0:1024].astype(np.float32)
    def t_of(px, py):
        ux, uy = 512 + (px - 512) / S, 512 + (py - 512) / S
        if not turn: ux, uy = 1024 - ux, 1024 - uy
        return np.clip(AL * (724 - ux) / 424 + BE * (512 - uy) / 256, 0, 1)
    px, py = X.copy(), Y.copy()
    for _ in range(6):
        k = o["high"] * S * t_of(px, py) ** o["curl"] / o["eye"]
        px, py = (X + 512 * k) / (1 + k), (Y + 512 * k) / (1 + k)
    pm = np.concatenate([layer[..., :3] * layer[..., 3:], layer[..., 3:]], -1)      # colour weighed by cover: no dark rim where the petal ends
    out = sample(pm, px, py)
    out[..., :3] /= np.maximum(out[..., 3:], 1e-4)
    return out, t_of(px, py)

def compose(key, mode, o):
    d = OUT
    set_cut(o["H"], o["cut"])
    base = np.asarray(Image.open(d / f"_{key}-{mode}-base.png").convert("RGB"), np.float32)
    lay = {n: np.asarray(Image.open(d / f"_{key}-{mode}-{n}.png").convert("RGBA"), np.float32) / 255 for n in "rc"}
    dark = mode == "ciemna"
    S, H = o["S"], o["H"]
    dg, dp = o["dg"], o["dp"]                                 # how dark a shadow is on the ground, and on the paper
    W = window(H, S)
    im = Image.new("L", (2048, 2048), 0); ImageDraw.Draw(im).polygon([(float(x * 2), float(y * 2)) for x, y in W], fill=255)
    hole = np.asarray(im.resize((1024, 1024), Image.LANCZOS), np.float32) / 255
    sheet = hole * (1 - lights(W, sheet_h(W[:, 1]), o))          # the paper's own shadow in its window
    sh = {}
    for n, turn in (("r", True), ("c", False)):
        P, t = petal(H, S, turn)
        h = o["high"] * S * t ** o["curl"] + (0 if turn else sheet_h(P[:, 1]))
        sh[n] = lights(P, h, o)
        # where a petal has not left the ground it has no shadow, nor under its own soft rim
        Y, X = np.mgrid[0:1024, 0:1024].astype(np.float32)
        ux, uy = 512 + (X - 512) / S, 512 + (Y - 512) / S
        if not turn: ux, uy = 1024 - ux, 1024 - uy
        tt = np.clip(AL * (724 - ux) / 424 + BE * (512 - uy) / 256, 0, 1)
        foot = np.asarray(Image.fromarray((lay[n][..., 3] * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(5)), np.float32) / 255
        sh[n] = sh[n] * (1 - foot * np.clip(1 - tt / .3, 0, 1))
        if not turn: sh[n] = sh[n] * hole       # the lower petal leaves the paper at the paper's own height: its shadow is on the ground alone
        if not turn: sheet = sheet * (1 - foot)      # the lower petal is the paper itself: the paper has no shadow under it
    dens = (dp + (dg - dp) * hole)[..., None]
    img = base * (1 - dg * sheet[..., None]) * (1 - dens * (1 - (1 - sh["r"]) * (1 - sh["c"]))[..., None])
    low, _ = lifted(lay["c"], S, False, o)
    a = low[..., 3:]
    img = img * (1 - a) + low[..., :3] * 255 * (1 - dp * .9 * sh["r"][..., None]) * a   # the upper petal's shadow lies on the lower one too
    up, t = lifted(lay["r"], S, True, o)
    a = up[..., 3:]
    under = np.clip(1 - 2.5 * t, 0, 1)[..., None]                # where it has not left the ground yet, the paper's shadow is on it as on the ground
    img = img * (1 - a) + up[..., :3] * 255 * (1 - dg * sheet[..., None] * under) * a
    Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).save(d / f"{key}-{mode}.png")

def n(v): l = math.hypot(*v); return (v[0] / l, v[1] / l)

SUN = n((.55, .83))
SHAPE = dict(S=1.1, H=200, high=62, curl=1.5, L=(SUN[0] * .9, SUN[1] * .9), soft=.34, wide=.9, mix=.5, eye=1500, cut=385)
# Light: white paper on a dark turned F. Dark: graphite paper on black, the paper the lighter of the two as in the
# light icon (Mateusz 2026-12-14 23:59 UTC, of black paper on black: "Teraz jest nieczytelna."; 2026-12-15: "D5").
ICONS = {
    "jasna": ("AppIcon", dict(SHAPE, und=GREY_D, pap=WHITE, dg=.8, dp=.5)),
    "ciemna": ("AppIcon-dark", dict(SHAPE, und="#0C0B0A", pap="#45423E", dg=.85, dp=.7)),
}

if len(sys.argv) > 2:
    for mode, (name, o) in ICONS.items():
        compose("icon", mode, o)
        (OUT / f"icon-{mode}.png").rename(OUT / f"{name}.png")
    sys.exit()
set_cut(SHAPE["H"], SHAPE["cut"])
pages = {}
for mode, (_, o) in ICONS.items():
    dark = mode == "ciemna"
    for nm, g in layers(dark, o["S"], o["H"], o["und"], o["pap"]).items():
        if dark: g = g.replace(f'fill="{DARK}"', f'fill="{o["pap"]}"')
        if nm == "base": g = re.sub(r'<g mask="url\(#mh\)"><g .*?</g><g .*?</g></g>', '', g, count=1)   # the paper's shadow is worked out, not drawn
        if not dark: g = g.replace('stop-opacity="0.5"', 'stop-opacity="0.15"').replace('stop-opacity="0.1"/></linearGradient>', 'stop-opacity="0.16"/></linearGradient>')
        pages[f"icon-{mode}-{nm}"] = ('<html><head><style>body{margin:0}svg{display:block}</style></head><body>'
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{DEFS}{g}</svg></body></html>')
(OUT / "_layers.json").write_text(json.dumps(pages))
