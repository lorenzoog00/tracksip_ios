#!/usr/bin/env python3
"""Writes the pictures demo mode shows: 14 night photos and 6 friend avatars in Demo/Photos/.

Drawn from fixed seeds, so every run gives the same files: light (bokeh, neon, sparklers, fireworks,
a city) added up in floating point, glasses on top, then grain and a vignette so they read as phone
photos. No faces, people, text or logos. Run `python3 scripts/demo-images.py` (needs Pillow and numpy).
"""
import math
import pathlib

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = pathlib.Path(__file__).resolve().parent.parent / "Demo" / "Photos"
W, H = 1080, 1440
AMBER, MAGENTA, TEAL, VIOLET = (240, 168, 48), (235, 60, 170), (40, 200, 200), (140, 80, 240)
GOLD, WHITE, RED = (255, 200, 90), (255, 240, 220), (240, 70, 60)


def rgb(c, k=1.0):
    """A 0-255 colour as a float vector in linear light, scaled by k."""
    return (np.array(c, dtype=np.float32) / 255.0) ** 2.2 * k


def blur(a, r):
    """Near-Gaussian blur of a float HxWx3 layer: three box blurs per axis. Done in float, not with
    Pillow (8 bits only), so faint and very bright lights both keep their energy."""
    k = max(1, round(r))
    for axis in (0, 1) * 3:
        n, pad = a.shape[axis], [(k + 1, k) if ax == axis else (0, 0) for ax in range(3)]
        c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis, dtype=np.float32)
        a = (np.take(c, range(2 * k + 1, n + 2 * k + 1), axis=axis) - np.take(c, range(n), axis=axis)) / (2 * k + 1)
    return a


def disc(layer, cx, cy, r, c):
    """Adds one out-of-focus light: a disc with a soft edge, a slightly brighter rim and a faint halo."""
    x0, x1, y0, y1 = int(max(cx - 2 * r, 0)), int(min(cx + 2 * r, W)), int(max(cy - 2 * r, 0)), int(min(cy + 2 * r, H))
    d = np.hypot(np.arange(x0, x1)[None, :] - cx, np.arange(y0, y1)[:, None] - cy) / r
    shape = np.clip((1 - d) / 0.12, 0, 1) * (0.7 + 0.4 * np.clip(d, 0, 1) ** 6) + 0.12 * np.exp(-((d - 1) / 0.35) ** 2)
    layer[y0:y1, x0:x1] += shape[..., None] * c


def bokeh(img, rng, n, colours, rmin, rmax, k=0.5, bottom=H):
    """Scatters n bokeh discs above `bottom`; smaller ones are a little brighter, as on a real lens."""
    layer = np.zeros_like(img)
    for _ in range(n):
        r = rng.uniform(rmin, rmax)
        c = rgb(colours[rng.integers(len(colours))], k * rng.uniform(0.2, 0.9) * (30 / r) ** 0.3)
        disc(layer, rng.uniform(0, W), rng.uniform(0, bottom), r, c)
    img += blur(layer, 2)


def glow(draw_fn, k=1.0, spread=((0, 0.9), (6, 1.6), (28, 2.2))):
    """Shapes drawn by draw_fn, in linear light, as copies blurred and weighted by `spread`: core plus glow."""
    layer = Image.new("RGB", (W, H))
    draw_fn(ImageDraw.Draw(layer))
    core = (np.asarray(layer, dtype=np.float32) / 255.0) ** 2.2
    return k * sum((blur(core, r) if r else core) * weight for r, weight in spread)


def neon(img, rng, colours, count):
    """Neon tubes bent into open arcs: shapes, never letters."""
    def draw(d):
        for i in range(count):
            cx, cy, r, a0 = rng.uniform(150, 930), rng.uniform(180, 700), rng.uniform(120, 320), rng.uniform(0, 360)
            d.arc((cx - r, cy - r, cx + r, cy + r), a0, a0 + rng.uniform(120, 260), fill=colours[i % len(colours)], width=9)
    img += glow(draw, 0.9)


def city(img, rng, n=900, top=900):
    """A skyline below `top`: dark towers, a glow on the horizon, windows and streets out of focus."""
    sky = top + np.repeat(rng.uniform(-120, 160, 30), rng.integers(40, 130, 30))[:W]  # tower roofs
    yy = np.arange(H, dtype=np.float32)[:, None]
    img *= np.where(yy > sky[None, :], 0.35, 1.0)[..., None]
    img += np.exp(-((yy - top - 80) / 160) ** 2)[..., None] * rgb((120, 60, 70), 0.5)
    layer = np.zeros_like(img)
    for _ in range(n // 2):  # nearer lights (lower in the frame) are bigger discs
        x = int(rng.uniform(0, W))
        y = rng.uniform(sky[x], H)
        r = max(3, 3 + 9 * (y - top) / (H - top) * rng.uniform(0.5, 1))
        disc(layer, x, y, r, rgb((AMBER, WHITE, GOLD, AMBER, TEAL, AMBER)[rng.integers(6)], rng.uniform(0.3, 1.2)))
    img += blur(layer, 1.5) + blur(layer, 20) * 0.4


def sparklers(img, rng, count):
    """Golden sparkler trails waved through the air in long arcs, throwing short hot sparks."""
    def draw(d):
        for _ in range(count):
            bend = rng.choice([-1, 1]) * rng.uniform(0.008, 0.02)  # gentle sweeps: a tight curl could read as a digit
            ang = rng.uniform(0, 2 * math.pi) + np.cumsum(rng.normal(bend, 0.02, 110))
            xs, ys = rng.uniform(150, 930) + 7 * np.cumsum(np.cos(ang)), rng.uniform(300, 1000) + 7 * np.cumsum(np.sin(ang))
            pts = list(zip(xs, ys))
            d.line(pts, fill=GOLD, width=4, joint="curve")
            for px, py in pts[::4]:
                for a, L in zip(rng.uniform(0, 2 * math.pi, 4), rng.uniform(4, 18, 4)):
                    d.line((px, py, px + L * math.cos(a), py + L * math.sin(a)), fill=WHITE, width=1)
    img += glow(draw, 1.1)


def fireworks(img, rng, colours):
    """Three bursts of falling streaks, each with a hot dot at its tip."""
    def draw(d):
        for i, (cx, cy) in enumerate([(300, 300), (780, 470), (420, 720)]):
            R = rng.uniform(170, 260) * (1 - 0.25 * i)
            for a in np.linspace(0, 2 * math.pi, 48, endpoint=False) + rng.uniform(0, 1):
                L = R * rng.uniform(0.75, 1.0)
                pts = [(cx + L * t * math.cos(a), cy + L * t * math.sin(a) + 50 * t * t) for t in np.linspace(0.2, 1, 9)]
                d.line(pts, fill=colours[i % len(colours)], width=2)
                d.ellipse((pts[-1][0] - 3, pts[-1][1] - 3, pts[-1][0] + 3, pts[-1][1] + 3), fill=WHITE)
    img += glow(draw, 0.8)


def confetti(img, rng, colours, n=90):
    """Paper confetti, slightly out of focus, catching the light."""
    def draw(d):
        for _ in range(n):
            x, y, s, a = rng.uniform(0, W), rng.uniform(0, H), rng.uniform(8, 18), rng.uniform(0, 90)
            d.regular_polygon((x, y, s), 4, rotation=a, fill=colours[rng.integers(len(colours))])
    img += glow(draw, 1, ((2.5, 0.45), (12, 0.6)))


def beams(img, rng, colours, count=5):
    """Club light beams fanning down from the ceiling through haze."""
    def draw(d):
        for i in range(count):
            x0, a = rng.uniform(200, 880), rng.uniform(-0.6, 0.6)
            x1 = x0 + math.tan(a) * H
            d.polygon([(x0 - 4, -10), (x0 + 4, -10), (x1 + 90, H), (x1 - 90, H)], fill=colours[i % len(colours)])
    img += blur(glow(draw, 0.12), 20)


def string_lights(img, rng):
    """Bulbs on three sagging strings across a rooftop; nearer strings hang lower with bigger bulbs."""
    layer = np.zeros_like(img)
    for row in range(3):
        y0, sag, x0 = 120 + row * 260 + rng.uniform(-30, 30), rng.uniform(80, 160), rng.uniform(0, 60)
        for x in np.arange(x0, W, 70 + 25 * row):
            y = y0 + sag * (1 - ((x - W / 2) / (W / 2)) ** 2)
            disc(layer, x, y, 14 + 12 * row, rgb((AMBER, GOLD, (255, 225, 170))[row], rng.uniform(0.5, 0.9)))
    img += blur(layer, 3) + blur(layer, 40) * 0.5


def table(img, rng, top=1050):
    """A dark table that reflects a dimmed, blurred copy of the lights above it."""
    t = np.linspace(0, 1, H - top, dtype=np.float32)[:, None, None]
    img[top:] = blur(img[2 * top - H:top][::-1], 14) * 0.25 * (1 - t) + rgb((22, 14, 12)) * (1 + 0.5 * t)
    img[top - 40:top + 40] = blur(img[top - 80:top + 80], 12)[40:120]  # a soft edge, not a ruler line


def drink(d, cx, y0, y1, half, liquid):
    """Fills a drink row by row, lighter at its surface and deeper below; half(t) is its half-width at depth t."""
    for t in np.linspace(0, 1, 40, endpoint=False):
        d.rectangle((cx - half(t), y0 + (y1 - y0) * t, cx + half(t), y0 + (y1 - y0) * (t + 0.025) + 1),
                    fill=tuple(int(c * (1 - 0.45 * t)) for c in liquid) + (150,))


def glass(pil, kind, cx, base, liquid):
    """A glass over the photo: see-through body, the drink, a glowing rim and a highlight."""
    d = ImageDraw.Draw(ov := Image.new("RGBA", pil.size))
    bright = tuple(min(255, c + 55) for c in liquid)
    if kind == "tumbler":
        w, h, floor = 190, 330, base - 22
        lv = base - h * 0.55
        d.polygon([(cx - w * 0.85, base - h), (cx + w * 0.85, base - h), (cx + w * 0.7, base), (cx - w * 0.7, base)],
                  fill=(10, 8, 14, 50), outline=(255, 245, 230, 70))
        drink(d, cx, lv, floor, lambda t: w * (0.78 - 0.08 * t), liquid)
        d.ellipse((cx - w * 0.78, lv - 14, cx + w * 0.78, lv + 14), fill=bright + (190,))
        for ix, iy, a in ((-0.35, -0.05, 12), (0.25, 0.02, -18)):  # two ice cubes catching the light
            d.regular_polygon((cx + ix * w, lv + iy * h, 48), 4, rotation=a, fill=WHITE + (70,), outline=WHITE + (150,))
        d.rectangle((cx - w * 0.7, floor, cx + w * 0.7, base), fill=(200, 220, 230, 60))
        d.ellipse((cx - w * 0.85, base - h - 16, cx + w * 0.85, base - h + 16), outline=(255, 235, 200, 220), width=4)
        d.line([(cx - w * 0.6, base - h + 30), (cx - w * 0.52, base - 40)], fill=(255, 255, 255, 120), width=10)
    else:  # coupe
        r, top = 200, base - 400
        d.chord((cx - r - 6, top - 96, cx + r + 6, top + 96), 0, 180, fill=(255, 255, 255, 25), outline=(255, 245, 230, 90))
        drink(d, cx, top, top + 88, lambda t: r * math.sqrt(max(0.0, 1 - t * t)), liquid)
        d.ellipse((cx - r, top - 18, cx + r, top + 18), fill=bright + (200,), outline=(255, 235, 200, 230), width=4)
        d.rectangle((cx - 5, top + 88, cx + 5, base - 12), fill=(210, 220, 235, 120))
        d.ellipse((cx - 85, base - 18, cx + 85, base + 6), fill=(210, 220, 235, 90), outline=(255, 240, 220, 160), width=2)
        d.arc((cx - r + 25, top - 70, cx + r - 25, top + 70), 110, 160, fill=(255, 255, 255, 150), width=8)
    return soften(pil, ov)


def soften(pil, ov):
    """Lays an RGBA overlay on the photo with a soft halo and a slightly soft edge."""
    halo = ov.filter(ImageFilter.GaussianBlur(10))
    ov = ov.filter(ImageFilter.GaussianBlur(1.2))  # a phone lens never draws a perfectly sharp edge
    return Image.alpha_composite(Image.alpha_composite(pil.convert("RGBA"), halo), ov).convert("RGB")


def candlelight(img, rng, candles):
    """Warm pools of light on the table around each candle flame, as (x, base, height)."""
    yy, xx = np.mgrid[0:H, 0:W]
    for x, base, h in candles:
        img += np.exp(-((xx - x) ** 2 + ((yy - base + h) * 1.5) ** 2) / (2 * 170.0 ** 2))[..., None] * rgb(AMBER, 0.7)


def ball(d, x, y, r, c):
    """A shaded grape lit from the upper left: oval rings from a dark rim to a light core, then a glint."""
    for k in np.linspace(0, 1, 14):
        rr, ox, oy = r * (1 - 0.75 * k), x - 0.25 * r * k, y - 0.3 * r * k
        d.ellipse((ox - rr * 0.84, oy - rr, ox + rr * 0.84, oy + rr), fill=tuple(min(255, int(v * (0.4 + 0.8 * k))) for v in c))
    d.ellipse((x - 0.42 * r, y - 0.62 * r, x - 0.2 * r, y - 0.36 * r), fill=(255, 255, 235, 190))


def grapes(pil, cx, base, colour):
    """Las doce uvas: a plate seen at an angle with twelve grapes heaped on it, back row first."""
    rng = np.random.default_rng(12)  # a seed of its own, so the photo's layers keep theirs
    d = ImageDraw.Draw(ov := Image.new("RGBA", pil.size))
    d.ellipse((cx - 290, base - 90, cx + 290, base + 90), fill=(205, 192, 172, 250), outline=(255, 240, 215, 255), width=3)
    d.ellipse((cx - 200, base - 55, cx + 200, base + 55), fill=(165, 150, 130, 250))
    d.ellipse((cx - 200, base - 10, cx + 200, base + 70), fill=(70, 55, 40, 110))  # the heap's shadow
    for dy, xs in ((-30, (-140, -70, 0, 70, 140)), (22, (-105, -35, 35, 105)), (-78, (-70, 0, 70))):
        for dx in xs:
            tint = rng.uniform(0.85, 1.1)
            ball(d, cx + dx + rng.uniform(-9, 9), base + dy + rng.uniform(-6, 6), rng.uniform(42, 48), [v * tint for v in colour])
    return soften(pil, ov)


def dinner(pil, candles):
    """A New Year's table at an angle: plates, cutlery and glasses for four, candles, gold confetti."""
    rng = np.random.default_rng(14)  # a seed of its own, so the photo's layers keep theirs
    d = ImageDraw.Draw(ov := Image.new("RGBA", pil.size))
    for x, y, s in ((280, 880, 0.5), (800, 880, 0.5), (220, 1320, 1.0), (860, 1320, 1.0)):  # far places first
        d.ellipse((x - 240 * s, y - 95 * s, x + 240 * s, y + 95 * s), fill=(228, 218, 202, 250), outline=(255, 245, 225), width=3)
        d.ellipse((x - 150 * s, y - 58 * s, x + 150 * s, y + 58 * s), outline=(185, 170, 150), width=3)
        for bx in (x - 270 * s, x + 270 * s):  # a fork and a knife, as two plain bars
            d.rounded_rectangle((bx - 6 * s, y - 75 * s, bx + 6 * s, y + 75 * s), 3, fill=(190, 190, 195, 200))
        gx, gy = x + (1 if x < W / 2 else -1) * 200 * s, y - 120 * s  # a glass of champagne beyond the plate
        d.chord((gx - 50 * s, gy - 160 * s, gx + 50 * s, gy - 40 * s), 0, 180,
                fill=(240, 200, 110, 190), outline=(255, 240, 220, 220))
        d.line((gx, gy - 40 * s, gx, gy), fill=(225, 230, 240, 170), width=int(4 * s) + 2)
        d.ellipse((gx - 32 * s, gy - 9 * s, gx + 32 * s, gy + 9 * s), outline=(225, 230, 240, 180), width=2)
    for _ in range(70):  # gold confetti fallen on the table
        x, y, size, a = rng.uniform(0, W), rng.uniform(800, H), rng.uniform(4, 8), rng.uniform(0, 90)
        d.regular_polygon((x, y, size), 4, rotation=a, fill=GOLD + (200,))
    for x, base, h in candles:  # wax shaded on its far side, then a flame that burns white at its heart
        d.rectangle((x - 22, base - h, x + 22, base), fill=(238, 226, 200))
        d.rectangle((x + 8, base - h, x + 22, base), fill=(200, 184, 158))
        d.ellipse((x - 11, base - h - 54, x + 11, base - h - 4), fill=(255, 195, 100))
        d.ellipse((x - 5, base - h - 36, x + 5, base - h - 10), fill=(255, 250, 230))
    return soften(pil, ov)


# One recipe per photo, mixing rooftops, bars, parties and New Year's Eve, as (sky at the top, sky at the
# bottom, layers as (function, arguments…), glasses as (kind, x, base, drink colour) or a helper and its arguments).
CANDLES = [(500, 1060, 150), (590, 1040, 105)]
NIGHTS = [
    ((8, 14, 40), (30, 18, 30), [(city,), (bokeh, 14, [AMBER, GOLD], 40, 110)], []),
    ((20, 6, 28), (6, 4, 10), [(neon, [MAGENTA, TEAL], 3), (bokeh, 18, [VIOLET, MAGENTA], 20, 70, 0.35)], []),
    ((26, 14, 8), (10, 6, 6), [(bokeh, 26, [AMBER, GOLD, RED], 30, 100, 0.5, 1050), (table,)],
     [("tumbler", 540, 1290, (210, 130, 40))]),
    ((30, 8, 40), (10, 4, 20), [(bokeh, 22, [MAGENTA, VIOLET, TEAL], 30, 120), (confetti, [MAGENTA, GOLD, TEAL])], []),
    ((6, 6, 16), (14, 8, 10), [(bokeh, 10, [AMBER], 30, 80, 0.3), (sparklers, 4)], []),  # New Year's Eve
    ((14, 6, 34), (4, 4, 12), [(bokeh, 30, [VIOLET, TEAL], 15, 60, 0.4), (neon, [TEAL, VIOLET], 2)], []),
    ((6, 18, 26), (8, 6, 12), [(bokeh, 20, [TEAL, MAGENTA], 40, 120, 0.5, 1050), (table,)],
     [("coupe", 540, 1300, (235, 120, 150))]),
    ((4, 6, 22), (16, 10, 24), [(city, 700, 1000), (fireworks, [GOLD, MAGENTA, TEAL])], []),  # New Year's Eve
    ((10, 12, 30), (20, 12, 14), [(string_lights,), (city, 500, 1100)], []),
    ((8, 4, 20), (4, 4, 8), [(beams, [VIOLET, TEAL, MAGENTA]), (bokeh, 14, [MAGENTA], 15, 45, 0.4)], []),
    ((10, 8, 8), (6, 4, 6), [(bokeh, 14, [GOLD], 40, 100, 0.35, 1050), (sparklers, 1), (confetti, [GOLD, WHITE, AMBER], 120),
                             (table,)], [("coupe", 320, 1310, (240, 200, 110)), ("coupe", 770, 1340, (240, 200, 110))]),
    ((6, 16, 34), (24, 14, 20), [(city, 800), (neon, [AMBER], 1), (bokeh, 12, [TEAL, AMBER], 40, 100, 0.4)], []),
    ((24, 14, 6), (10, 6, 4), [(bokeh, 30, [GOLD, AMBER, WHITE], 35, 110, 0.55, 1000), (table, 1000)],  # las 12 uvas
     [("coupe", 820, 1180, (240, 200, 110)), (grapes, 420, 1240, (160, 200, 75))]),
    ((14, 8, 6), (8, 5, 4), [(string_lights,), (bokeh, 12, [GOLD, AMBER], 25, 70, 0.35, 760), (table, 760),
                             (candlelight, CANDLES)], [(dinner, CANDLES)]),  # New Year's Eve dinner
]


def night(i):
    """Adds up the photo's light layers, tone-maps it, then puts its glasses on top."""
    rng = np.random.default_rng(1000 + i)
    top, bottom, layers, glasses = NIGHTS[i - 1]
    t = np.linspace(0, 1, H, dtype=np.float32)[:, None, None]
    img = np.broadcast_to(rgb(top) * (1 - t) + rgb(bottom) * t, (H, W, 3)).copy()
    for fn, *args in layers:
        fn(img, rng, *args)
    yy, xx = np.mgrid[0:H, 0:W]  # then like a phone photo: soft highlights, vignette, film grain
    out = (1 - np.exp(-img * 1.6)) ** (1 / 2.2) * (1 - 1.2 * (((xx - W / 2) / W) ** 2 + ((yy - H / 2) / H) ** 2))[..., None]
    pil = Image.fromarray(np.uint8(np.clip(out + rng.normal(0, 0.022, (H, W, 1)), 0, 1) * 255))
    for g in glasses:
        pil = g[0](pil, *g[1:]) if callable(g[0]) else glass(pil, *g)
    return pil


AVATARS = [[(255, 120, 90), (255, 200, 110), (200, 60, 120)], [(40, 190, 200), (60, 90, 220), (150, 230, 200)],
           [(150, 90, 240), (240, 110, 200), (60, 40, 120)], [(250, 180, 60), (240, 90, 60), (110, 40, 60)],
           [(90, 220, 140), (30, 120, 130), (220, 240, 150)], [(70, 110, 240), (230, 120, 220), (255, 210, 180)]]


def avatar(i, S=512):
    """A soft mesh gradient: each pixel blends six blobs of its palette, weighted by distance."""
    rng = np.random.default_rng(2000 + i)
    yy, xx = np.mgrid[0:S, 0:S] / S
    num, den = np.zeros((S, S, 3)), np.zeros((S, S, 1))
    for c in AVATARS[i - 1] * 2:
        cx, cy, s = rng.uniform(0, 1), rng.uniform(0, 1), rng.uniform(0.18, 0.35)
        w = np.exp(-((xx - cx) ** 2 + (yy - cy) ** 2) / (2 * s * s))[..., None] + 1e-4
        num, den = num + w * np.array(c) / 255.0, den + w
    return Image.fromarray(np.uint8(np.clip(num / den + rng.normal(0, 0.012, (S, S, 1)), 0, 1) * 255))


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for i in range(1, len(NIGHTS) + 1):
        night(i).save(OUT / f"demo-night-{i:02d}.jpg", quality=82, optimize=True, progressive=True)
    for i in range(1, len(AVATARS) + 1):
        avatar(i).save(OUT / f"demo-avatar-{i}.jpg", quality=85, optimize=True)
    print(f"Wrote {len(NIGHTS)} night photos and {len(AVATARS)} avatars to {OUT}")
