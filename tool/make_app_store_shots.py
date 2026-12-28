#!/usr/bin/env python3
"""App Store screenshots for iPhone 6.9" and iPad 13", framed like the Play art.

Source pictures come from the app's own end-to-end test, run on the desktop
at the exact iPhone and iPad screen sizes, so every picture shows a run that
passed every check at that size:

  cd apps/<app> && xvfb-run -a flutter test integration_test/app_e2e_test.dart -d linux \\
    --dart-define=SHOTS=<src>/iphone --dart-define=SHOT_SIZE=1320x2868@3
  ... and again with SHOTS=<src>/ipad and SHOT_SIZE=2064x2752@2

Each slide: soft brand gradient, the app icon and name, a big headline, one
line under it, and the real screen in a rounded device outline. Headlines are
the Play slides' (tool/make_store_art.py), minus the Pro paywall pictures,
because nothing can be bought on iPhone yet.

Writes store/<app>/app-store-screenshots/{iphone,ipad}/NN.png.
Usage: tool/make_app_store_shots.py <app> <src>
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_store_art as art  # noqa: E402

SIZES = {'iphone': (1320, 2868), 'ipad': (2064, 2752)}
SKIP = ('3_pro', '6_pro')


def gradient(w, h, top, bottom):
    """Two-stop diagonal gradient."""
    a, b = art.hexc(top), art.hexc(bottom)
    base = Image.new('RGBA', (w, h))
    px = base.load()
    for y in range(h):
        for x in range(0, w, 4):
            t = (x / w * 0.35 + y / h * 0.65)
            c = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(4))
            for dx in range(4):
                if x + dx < w:
                    px[x + dx, y] = c
    return base


def rounded(img, r):
    mask = Image.new('L', img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, img.width - 1, img.height - 1), radius=r, fill=255)
    out = Image.new('RGBA', img.size, (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def slide(cfg, kind, screen, headline, sub, dark, icon):
    W, H = SIZES[kind]
    u = W / 1320 if kind == 'iphone' else W / 1700
    top, bottom = (cfg['dark'][0], cfg['dark'][1]) if dark else (cfg['light'][0], cfg['light'][2])
    canvas = gradient(W, H, top, bottom)
    d = ImageDraw.Draw(canvas)
    ink = (255, 255, 255, 255) if dark else art.hexc(cfg['ink'])
    soft = (255, 255, 255, 200) if dark else art.hexc(cfg['ink'], 175)
    brand_c = (255, 255, 255, 255) if dark else art.hexc(cfg['brand'])

    # A few soft dots in the accent colour, like the Play art.
    for (fx, fy, fr) in ((0.90, 0.05, 22), (0.95, 0.15, 12), (0.04, 0.035, 10)):
        r = round(fr * u)
        cx, cy = round(fx * W), round(fy * H)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=art.hexc(cfg['accent'], 150))

    x0 = round(96 * u)
    isz = round(104 * u)
    ic = rounded(icon.resize((isz, isz), Image.LANCZOS), round(isz * 0.22))
    canvas.alpha_composite(ic, (x0, round(110 * u)))
    d.text((x0 + isz + round(28 * u), round(110 * u) + isz // 2), cfg['name'],
           font=art.font(art.BLACK, round(64 * u)), fill=brand_c, anchor='lm')

    hf = art.font(art.BLACK, round(118 * u))
    y = round(290 * u)
    for ln in art.wrap(headline, hf, W - 2 * x0, d):
        d.text((x0, y), ln, font=hf, fill=ink)
        y += round(132 * u)
    sf = art.font(art.MEDIUM, round(50 * u))
    y += round(18 * u)
    for ln in art.wrap(sub, sf, W - 2 * x0, d):
        d.text((x0, y), ln, font=sf, fill=soft)
        y += round(66 * u)

    # The whole screen in a dark rounded outline, so the tab bar shows too.
    y += round(56 * u)
    avail_h = H - y - round(96 * u)
    scale = min((W * (0.78 if kind == 'iphone' else 0.80)) / screen.width, avail_h / screen.height)
    sw, sh = round(screen.width * scale), round(screen.height * scale)
    bez = round(22 * u)
    rad = round((70 if kind == 'iphone' else 46) * u)
    fx, fy = (W - sw) // 2 - bez, y
    shadow = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((fx + 10, fy + 30, fx + sw + 2 * bez + 10, fy + sh + 2 * bez + 30),
                                             radius=rad + bez, fill=(0, 0, 0, 90))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(round(36 * u))))
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle((fx, fy, fx + sw + 2 * bez, fy + sh + 2 * bez), radius=rad + bez, fill=(18, 18, 22, 255))
    canvas.alpha_composite(rounded(screen.convert('RGBA').resize((sw, sh), Image.LANCZOS), rad), (fx + bez, fy + bez))
    return canvas.convert('RGB')


def main(app, src):
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    cfg = art.APPS[app]
    icon = Image.open(os.path.join(root, 'store', app, 'icon-512.png')).convert('RGBA')
    for kind in SIZES:
        out = os.path.join(root, 'store', app, 'app-store-screenshots', kind)
        os.makedirs(out, exist_ok=True)
        for f in os.listdir(out):
            os.remove(os.path.join(out, f))
        n = 0
        for spec in cfg['slides']:
            front, _back, headline, sub, dark, _mascot = spec
            if front in SKIP:
                continue
            p = os.path.join(src, kind, front + '.png')
            if not os.path.exists(p):
                print(f'{app} {kind}: missing {front}, skipped')
                continue
            screen = Image.open(p)
            if screen.size != SIZES[kind]:
                raise SystemExit(f'{p} is {screen.size}, expected {SIZES[kind]}')
            n += 1
            slide(cfg, kind, screen, headline, sub, dark, icon).save(os.path.join(out, f'{n:02}.png'), optimize=True)
        if not 3 <= n <= 10:
            raise SystemExit(f'{app} {kind}: {n} pictures; Apple takes 3 to 10')
        print(f'{app} {kind}: {n} pictures in {out}')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
