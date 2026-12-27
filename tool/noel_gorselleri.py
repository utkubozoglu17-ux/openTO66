"""Yılbaşı görünümünün katmanlarını çizer (assets/cars/noel/).

Koordinatlar car_painter.dart ile aynıdır (400x212); katmanlar o çizimin
üstüne oturur. Markasız, özgün çizimdir. Gerekenler: pip install pycairo pillow

    python tool/noel_gorselleri.py
"""
import math
import random
from pathlib import Path

import cairo
from PIL import Image, ImageFilter

S = 3
W, H = 400, 212
OUT = Path(__file__).resolve().parent.parent / "assets/cars/noel"
FRONT, REAR, R = (98, 160), (300, 160), 26

SHAPES = {
    "suv": dict(hood=(122, 98), wt=(168, 60), rr=(296, 58), tt=(342, 98), tail=(354, 112)),
    "sedan": dict(hood=(118, 106), wt=(174, 72), rr=(258, 73), tt=(338, 102), tail=(358, 108)),
}


def layer():
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, W * S, H * S)
    c = cairo.Context(s)
    c.scale(S, S)
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    c.set_line_join(cairo.LINE_JOIN_ROUND)
    return s, c


def to_img(s, blur=0):
    s.flush()
    im = Image.frombuffer("RGBa", (s.get_width(), s.get_height()), bytes(s.get_data()),
                          "raw", "BGRa", s.get_stride(), 1)
    if blur:
        im = im.filter(ImageFilter.GaussianBlur(blur * S))
    return im.convert("RGBA")


def over(*ims):
    base = Image.new("RGBA", (W * S, H * S))
    for i in ims:
        base.alpha_composite(i)
    return base


def quad(c, x1, y1, x, y):
    x0, y0 = c.get_current_point()
    c.curve_to(x0 + 2 / 3 * (x1 - x0), y0 + 2 / 3 * (y1 - y0),
               x + 2 / 3 * (x1 - x), y + 2 / 3 * (y1 - y), x, y)


def body(c, p):
    hx, hy = p["hood"]; wx, wy = p["wt"]; rx, ry = p["rr"]
    tx, ty = p["tt"]; ex, ey = p["tail"]; a = R + 5
    c.new_path()
    c.move_to(44, 168); quad(c, 34, 164, 35, 144); quad(c, 35, 122, 48, 114)
    quad(c, 80, hy + 2, hx, hy); c.line_to(wx - 8, wy + 6)
    quad(c, wx + 4, wy - 6, wx + 34, wy - 8); quad(c, rx - 20, ry - 9, rx + 6, ry + 2)
    quad(c, tx - 10, ty - 18, tx, ty); c.line_to(ex, ey)
    quad(c, 368, 140, 361, 162); quad(c, 359, 168, 350, 168)
    for cx, _ in (REAR, FRONT):

        c.line_to(cx + a, 168)
        # car_painter yayı: yarıçap a, uçlar (cx±a, 168)
        c.arc_negative(cx, 168, a, 0, math.pi)
    c.close_path()


def glass(c, p):
    hx, hy = p["hood"]; wx, wy = p["wt"]; rx, ry = p["rr"]; tx, ty = p["tt"]
    c.new_path()
    c.move_to(hx + 14, hy + 1); c.line_to(wx + 2, wy + 6)
    quad(c, wx + 12, wy, wx + 38, wy - 1); c.line_to(rx - 14, ry + 1)
    quad(c, rx + 8, ry + 8, tx - 24, ty - 4); c.line_to(tx - 30, ty + 1)
    c.close_path()


def grad(x0, y0, x1, y1, *stops):
    g = cairo.LinearGradient(x0, y0, x1, y1)
    for o, r, gg, b, a in stops:
        g.add_color_stop_rgba(o, r, gg, b, a)
    return g


def wheel(c, cx, cy):
    c.arc(cx, cy, R, 0, 7); c.set_source_rgb(.055, .06, .07); c.fill()
    c.arc(cx, cy, R - 1.2, 0, 7)
    c.set_source(grad(cx - R, cy - R, cx + R, cy + R, (0, .30, .31, .34, 1), (.4, .09, .095, .11, 1), (1, .03, .03, .04, 1)))
    c.set_line_width(1.4); c.stroke()
    c.arc(cx, cy, 19.4, 0, 7); c.set_source_rgb(.07, .075, .09); c.fill()
    c.arc(cx, cy, 12.5, 0, 7)
    c.set_source(grad(cx - 12, cy - 12, cx + 12, cy + 12, (0, .55, .57, .6, 1), (1, .22, .23, .26, 1))); c.fill()
    c.arc(cx, cy, 8, 0, 7); c.set_source_rgb(.10, .105, .12); c.fill()
    # kaliper
    c.arc(cx, cy, 11.4, -.5, .45); c.set_line_width(4); c.set_source_rgb(.72, .10, .12); c.stroke()
    metal = grad(cx - 20, cy - 20, cx + 20, cy + 20, (0, .98, .985, 1, 1), (.5, .74, .76, .80, 1), (1, .42, .44, .49, 1))
    for i in range(5):
        a = -math.pi / 2 + i * 2 * math.pi / 5
        for d in (-1, 1):
            c.save(); c.translate(cx, cy); c.rotate(a + d * .20)
            c.move_to(3, -2.0); c.line_to(18.8, -1.25 + d * .9); c.line_to(18.8, 1.25 + d * .9); c.line_to(3, 2.0); c.close_path()
            c.restore(); c.set_source(metal); c.fill()
    c.arc(cx, cy, 19.2, 0, 7); c.set_line_width(1.7); c.set_source(metal); c.stroke()
    c.arc(cx, cy, 4.2, 0, 7); c.set_source(metal); c.fill()
    c.arc(cx, cy, 2.3, 0, 7); c.set_source_rgb(.2, .21, .24); c.fill()


def gloss(p):
    """Boyaya renk katmayan ışık ve gölge; bütün renklerle çalışır."""
    hx, hy = p["hood"]; wx, wy = p["wt"]; rx, ry = p["rr"]; tx, ty = p["tt"]
    # yumuşak gölge ve ışık
    s1, c = layer()
    body(c, p); c.clip()
    c.move_to(30, 137); c.curve_to(120, 129, 250, 134, 372, 128); c.line_to(372, 172); c.line_to(30, 172); c.close_path()
    c.set_source(grad(0, 128, 0, 160, (0, 0, 0, 0, .40), (.45, 0, 0, 0, .18), (1, 0, 0, 0, .05))); c.fill()
    c.move_to(38, 121); c.curve_to(130, 108, 250, 109, 366, 113); c.line_to(366, 119); c.curve_to(250, 116, 130, 116, 38, 129); c.close_path()
    c.set_source_rgba(1, 1, 1, .42); c.fill()
    # burun ve kuyruk koyulaşır, gövde yuvarlak görünür
    c.rectangle(30, 40, 345, 135)
    c.set_source(grad(34, 0, 368, 0, (0, 0, 0, 0, .42), (.09, 0, 0, 0, 0), (.86, 0, 0, 0, 0), (1, 0, 0, 0, .50))); c.fill()
    soft = to_img(s1, 1.5)

    s2, c = layer()
    body(c, p); c.save(); c.clip()
    # tavan ve kaput kenarında gökyüzü ışığı
    body(c, p); c.set_line_width(5)
    c.set_source(grad(0, 48, 0, 122, (0, 1, 1, 1, .75), (.6, 1, 1, 1, .45), (1, 1, 1, 1, 0))); c.stroke()
    c.restore()
    rim = to_img(s2, .7)

    s3, c = layer()
    body(c, p); c.save(); c.clip()
    # keskin omuz çizgisi
    c.move_to(52, 123); c.curve_to(140, 116, 250, 115, 356, 118)
    c.set_line_width(.7); c.set_source_rgba(1, 1, 1, .60); c.stroke()
    c.move_to(52, 124.2); c.curve_to(140, 117.2, 250, 116.2, 356, 119.2)
    c.set_line_width(.9); c.set_source_rgba(0, 0, 0, .28); c.stroke()
    # alt etek
    c.rectangle(30, 155, 340, 16); c.set_source_rgb(.075, .08, .095); c.fill()
    c.move_to(132, 155.4); c.line_to(268, 155.4); c.set_line_width(.8); c.set_source_rgba(1, 1, 1, .35); c.stroke()
    c.move_to(136, 162); c.line_to(264, 162); c.set_line_width(1.1); c.set_source_rgba(.80, .83, .88, .85); c.stroke()
    # davlumbaz
    for cx, _ in (FRONT, REAR):
        c.arc(cx, 168, R + 8.2, 0, 7); c.set_line_width(6.4); c.set_source_rgb(.085, .09, .105); c.stroke()
        c.arc(cx, 168, R + 11.2, math.pi * 1.05, math.pi * 1.95); c.set_line_width(.6); c.set_source_rgba(1, 1, 1, .28); c.stroke()
    c.restore()

    # camlar
    glass(c, p); c.save(); c.clip()
    c.paint_with_alpha(0)
    c.rectangle(110, 45, 250, 70)
    c.set_source(grad(0, wy - 2, 0, hy + 2, (0, .22, .28, .36, 1), (.45, .10, .125, .16, 1), (1, .045, .05, .065, 1))); c.fill()
    # koltuk siluetleri
    for x in (184, 246):
        c.move_to(x - 9, hy + 3); c.curve_to(x - 8, hy - 14, x - 5, hy - 19, x + 3, hy - 19)
        c.curve_to(x + 9, hy - 18, x + 8, hy - 6, x + 9, hy + 3); c.close_path()
        c.set_source_rgba(0, 0, 0, .42); c.fill()
    # yansıma
    for x, w, a in ((162, 20, .20), (189, 5, .13), (236, 26, .13)):
        c.move_to(x + 22, wy - 6); c.line_to(x + 22 + w, wy - 6); c.line_to(x + w - 16, hy + 4); c.line_to(x - 16, hy + 4); c.close_path()
        c.set_source(grad(0, wy - 4, 0, hy, (0, 1, 1, 1, a * 1.5), (1, 1, 1, 1, 0))); c.fill()
    c.set_source_rgb(.03, .035, .045); c.set_line_width(4)
    c.move_to(206, 40); c.line_to(206, 120); c.stroke()
    c.set_line_width(4); c.move_to(268, 40); c.line_to(268, 120); c.stroke()
    c.restore()
    glass(c, p); c.set_line_width(1.1)
    c.set_source(grad(0, wy, 0, hy, (0, .95, .97, 1, .95), (1, .55, .58, .63, .95))); c.stroke()

    # kapı aralıkları
    c.set_line_width(.8); c.set_source_rgba(0, 0, 0, .55)
    for x in (206, 270):
        c.move_to(x, hy + 2); c.line_to(x, 155); c.stroke()
    c.move_to(138, hy + 2); c.curve_to(134, 120, 134, 140, 138, 155); c.stroke()
    # gömme kollar
    for x in (184, 249):
        c.move_to(x, 114.5); c.line_to(x + 14, 114); c.set_line_width(3.0); c.set_source_rgba(0, 0, 0, .55); c.stroke()
        c.move_to(x + .5, 114.2); c.line_to(x + 13.5, 113.7); c.set_line_width(1.6); c.set_source_rgba(.88, .9, .94, .95); c.stroke()

    # far: ince LED
    c.move_to(38.6, 127); c.curve_to(41, 120.5, 50, 116.2, 69, 114.6); c.curve_to(66, 120, 56, 125, 38.6, 129.5); c.close_path()
    c.set_source(grad(38, 0, 70, 0, (0, .30, .34, .40, 1), (1, .08, .09, .11, 1))); c.fill()
    c.move_to(40.6, 124.2); c.curve_to(46, 119.5, 54, 117, 67, 115.6); c.set_line_width(1.5); c.set_source_rgba(.94, .98, 1, 1); c.stroke()
    for x, y in ((47, 123), (52.6, 121)):
        c.arc(x, y, 1.5, 0, 7); c.set_source_rgba(.88, .94, 1, .95); c.fill()
    # ön hava girişi
    c.move_to(36.5, 146); c.line_to(52, 144); c.line_to(54, 150); c.line_to(38, 153); c.close_path(); c.set_source_rgba(.05, .055, .07, .92); c.fill()
    # stop: ince şerit
    c.move_to(338, 114.5); c.curve_to(346, 113.6, 353, 114.5, 360.6, 118); c.line_to(361.7, 122); c.curve_to(352, 119, 345, 118.2, 338, 118.4); c.close_path()
    c.set_source(grad(338, 0, 362, 0, (0, .45, .03, .05, 1), (1, .98, .16, .18, 1))); c.fill()
    c.move_to(341, 116.2); c.curve_to(348, 115.8, 354, 116.8, 360.6, 119.6); c.set_line_width(.8); c.set_source_rgba(1, .72, .70, .95); c.stroke()

    # ayna
    c.move_to(hx + 22, hy - 1); c.curve_to(hx + 21, hy - 8, hx + 33, hy - 10, hx + 37, hy - 6)
    c.curve_to(hx + 38, hy, hx + 30, hy + 1.5, hx + 22, hy - 1); c.close_path()
    c.set_source(grad(0, hy - 9, 0, hy + 2, (0, .46, .49, .54, 1), (1, .07, .075, .09, 1))); c.fill()

    # tekerlek yuvası ve tekerlekler
    for x, y in (FRONT, REAR):
        c.arc(x, 168, R + 5, math.pi, 0); c.line_to(x + R + 5, 168); c.line_to(x - R - 5, 168); c.close_path()
        c.set_source_rgb(.025, .027, .035); c.fill()
        wheel(c, x, y)
    return over(soft, rim, to_img(s3))


def snow_blob(c, pts, thick, seed):
    """pts boyunca üstü kabarık, altı dalgalı kar."""
    rnd = random.Random(seed)
    n = len(pts)
    top = [(x, y - thick * (.45 + .75 * abs(math.sin(math.pi * i / (n - 1))) ** .5) - rnd.random() * .9) for i, (x, y) in enumerate(pts)]
    c.new_path(); c.move_to(*pts[0])
    prev = pts[0]
    for q in top + [pts[-1]]:
        mx, my = (prev[0] + q[0]) / 2, (prev[1] + q[1]) / 2
        quad(c, *prev, mx, my); prev = q
    c.line_to(*pts[-1])
    for i in range(n - 1, 0, -1):
        (x1, y1), (x0, y0) = pts[i], pts[i - 1]
        drip = 1.2 + rnd.random() * 3.0
        c.curve_to(x1 - .1 * (x1 - x0), y1 + drip, x0 + .1 * (x1 - x0), y0 + drip, x0, y0)
    c.close_path()


def roofline(p):
    """Tavan çizgisinden örnek noktalar (gövde yolundan)."""
    s, c = layer(); body(c, p)
    flat = [pt for t, pt in c.copy_path_flat() if len(pt) == 2]
    return flat


def y_at(flat, x):
    best = None
    for (x0, y0), (x1, y1) in zip(flat, flat[1:]):
        if min(x0, x1) <= x <= max(x0, x1) and x0 != x1:
            y = y0 + (y1 - y0) * (x - x0) / (x1 - x0)
            best = y if best is None else min(best, y)
    return best


def bulb(c, x, y, col, r=1.75):
    c.arc(x, y, r, 0, 7); c.set_source_rgb(*col); c.fill()
    c.arc(x - .5, y - .5, r * .4, 0, 7); c.set_source_rgba(1, 1, 1, .9); c.fill()


COL = [(1, .24, .22), (1, .80, .28), (.30, .86, .45), (.38, .68, 1)]


def fir(c, x0, x1, y, h, seed):
    """Tavana bağlı, yatık çam: dibi solda (x0), ucu sağda."""
    rnd = random.Random(seed)
    c.move_to(x0 - 9, y); c.line_to(x0 + 14, y); c.set_line_width(4.6); c.set_source_rgb(.36, .23, .14); c.stroke()
    c.arc(x0 - 9, y, 2.3, 0, 7); c.set_source_rgb(.78, .60, .40); c.fill()
    for dark, n in ((0, 900), (1, 1000), (2, 700)):
        base = [(.05, .20, .12), (.09, .32, .19), (.17, .46, .28)][dark]
        for _ in range(n):
            t = rnd.random() ** 1.15
            x = x0 + t * (x1 - x0)
            half = h * (1 - t) ** .8 * (.62 + .38 * (1 - (t * 6 % 1)))
            v = rnd.uniform(-1, 1)
            if dark == 2 and v > .3:
                continue
            yy = y + v * half * .82
            L = rnd.uniform(3.5, 7) * (1 - .45 * t)
            a = v * .75 + rnd.uniform(-.25, .25)
            c.move_to(x, yy); c.line_to(x + L * math.cos(a), yy + L * math.sin(a))
            f = rnd.uniform(.8, 1.2)
            c.set_line_width(.62); c.set_source_rgba(base[0] * f, base[1] * f, base[2] * f, .95); c.stroke()
    # kar
    for _ in range(170):
        t = rnd.random(); half = h * (1 - t) ** .8 * .75
        x = x0 + t * (x1 - x0); yy = y - half * rnd.uniform(.45, .95)
        c.move_to(x, yy); c.line_to(x + rnd.uniform(2, 5), yy + rnd.uniform(-.4, .7))
        c.set_line_width(rnd.uniform(.8, 1.7)); c.set_source_rgba(1, 1, 1, .9); c.stroke()
    # ipler
    for t in (.24, .60):
        x = x0 + t * (x1 - x0); half = h * (1 - t) ** .8 * .85
        c.move_to(x, y - half - .6); c.curve_to(x + 2, y - half * .3, x + 2, y + half * .4, x, y + half + 2)
        c.set_line_width(1.3); c.set_source_rgb(.80, .12, .15); c.stroke()


def decor(p):
    flat = roofline(p)
    wx, wy = p["wt"]; rx, ry = p["rr"]; hx, hy = p["hood"]; tx, ty = p["tt"]
    s, c = layer()
    # portbagaj
    a, b = wx + 22, rx - 14
    yr = min(y_at(flat, a), y_at(flat, b)) - 4.2
    # tavan karı
    xs = [wx + 2 + i * (rx + 2 - wx - 2) / 13 for i in range(14)]
    snow_blob(c, [(x, y_at(flat, x) + 1.2) for x in xs], 2.6, 4)
    c.set_source(grad(0, wy - 14, 0, wy + 4, (0, 1, 1, 1, 1), (1, .80, .87, .96, 1))); c.fill()
    for x in (a + 6, b - 6):
        c.move_to(x, y_at(flat, x) + .5); c.line_to(x, yr); c.set_line_width(2.4); c.set_source_rgb(.12, .13, .15); c.stroke()
    c.move_to(a - 2, yr); c.line_to(b + 4, yr); c.set_line_width(2.2); c.set_source_rgb(.15, .16, .19); c.stroke()
    c.move_to(a - 2, yr - .7); c.line_to(b + 4, yr - .7); c.set_line_width(.6); c.set_source_rgba(1, 1, 1, .55); c.stroke()
    fir(c, a - 4, b + 34, yr - 12.5, 14.5, 7)
    # kaput karı
    xs = [60 + i * (hx - 6 - 60) / 8 for i in range(9)]
    snow_blob(c, [(x, y_at(flat, x) + 1.0) for x in xs], 3.0, 11)
    c.set_source(grad(0, hy - 6, 0, 118, (0, 1, 1, 1, 1), (1, .82, .88, .96, 1))); c.fill()
    # çelenk: burunda
    cx, cy = 42.5, 138
    rnd = random.Random(2)
    for i in range(210):
        t = rnd.random() * 2 * math.pi; r = 6.2 + rnd.gauss(0, 1.1)
        x, y = cx + r * .72 * math.cos(t), cy + r * math.sin(t); d = t + 1.2 + rnd.uniform(-.6, .6)
        c.move_to(x, y); c.line_to(x + 2.6 * math.cos(d), y + 2.6 * math.sin(d))
        g = rnd.uniform(.24, .5); c.set_line_width(.7); c.set_source_rgb(g * .28, g, g * .55); c.stroke()
    for i in range(6):
        t = i * math.pi / 3 + .3; c.arc(cx + 6.2 * .72 * math.cos(t), cy + 6.2 * math.sin(t), 1.05, 0, 7); c.set_source_rgb(.90, .14, .17); c.fill()
    for d in (-1, 1):
        c.move_to(cx, cy + 6); c.curve_to(cx + d * 5, cy + 1.5, cx + d * 6.5, cy + 7, cx, cy + 6); c.set_source_rgb(.82, .08, .12); c.fill()
        c.move_to(cx, cy + 6); c.line_to(cx + d * 2.6, cy + 12); c.set_line_width(1.5); c.stroke()
    return to_img(s)


def lights(p):
    hx, hy = p["hood"]; wx, wy = p["wt"]; rx, ry = p["rr"]; tx, ty = p["tt"]
    flat = roofline(p)
    # omuz boyunca sarkan
    run = []
    for i in range(0, 53):
        x = 74 + i * (334 - 74) / 52
        run.append((x, 126.5 + 3.4 * abs(math.sin(i * math.pi / 6.5))))
    # çamın üstünde
    a, b = wx + 22, rx - 14
    yr = min(y_at(flat, a), y_at(flat, b)) - 4.2 - 12.5
    tree = []
    for i in range(41):
        t = i / 40; x = a + 4 + t * (b + 26 - a - 4); h = 14.5 * (1 - t) ** .8 * .62
        tree.append((x, yr + h * math.sin(t * 7 * math.pi)))
    return [run, tree]


def light_layer(p, phase):
    s, c = layer(); g, cg = layer()
    for ri, run in enumerate(lights(p)):
        step = 4 if ri == 0 else 3
        if phase == 0:
            c.new_path(); c.move_to(*run[0])
            for q in run[1:]:
                c.line_to(*q)
            c.set_line_width(.7); c.set_source_rgba(.05, .16, .10, .9); c.stroke()
        for k, (x, y) in enumerate(run[1::step]):
            if k % 2 != phase:
                continue
            col = COL[(k + ri) % 4]
            y += 1.4 if ri == 0 else 0
            cg.arc(x, y, 4.6, 0, 7); cg.set_source_rgba(*col, .62); cg.fill()
            bulb(c, x, y, col)
    return over(to_img(g, 2.2), to_img(s))


def ground():
    s0, c = layer()
    # uzakta ışıklı çamlar
    rnd = random.Random(5)
    far, cf = layer()
    for x, h in ((14, 74), (39, 52), (366, 82), (391, 60), (338, 46)):
        yb = 180
        for k in range(4):
            w = h * .30 * (1 - k * .19); y0 = yb - k * h * .22
            cf.move_to(x - w, y0); cf.line_to(x, y0 - h * .40); cf.line_to(x + w, y0); cf.close_path()
            cf.set_source_rgba(.20, .38, .34, .55); cf.fill()
    s, c = layer()
    c.move_to(-4, 196); c.curve_to(50, 176, 120, 184, 200, 183); c.curve_to(290, 182, 350, 175, 404, 194)
    c.curve_to(330, 209, 80, 210, -4, 196); c.close_path()
    c.set_source(grad(0, 176, 0, 208, (0, .97, .985, 1, 1), (1, .72, .81, .93, .95))); c.fill()
    base = to_img(s, 1.3)
    s, c = layer()
    c.save(); c.translate(200, 187); c.scale(1, .045); c.arc(0, 0, 168, 0, 7); c.restore()
    c.set_source_rgba(.08, .13, .24, .62); c.fill()
    sh = to_img(s, 2.4)
    s, c = layer()
    for x, y, w, col, rib in ((374, 186, 15, (.80, .11, .15), (1, .86, .52)), (387, 189, 11, (.12, .42, .30), (.95, .95, .98)), (18, 189, 13, (.16, .30, .60), (1, .86, .52))):
        c.rectangle(x - w / 2, y - w * .85, w, w * .85); c.set_source(grad(x - w / 2, 0, x + w / 2, 0, (0, *[min(1, v * 1.25) for v in col], 1), (1, *[v * .72 for v in col], 1))); c.fill()
        c.rectangle(x - 1.3, y - w * .85, 2.6, w * .85); c.rectangle(x - w / 2, y - w * .52, w, 2.2); c.set_source_rgb(*rib); c.fill()
        for d in (-1, 1):
            c.move_to(x, y - w * .85); c.curve_to(x + d * 6, y - w * .85 - 7, x + d * 8, y - w * .85, x, y - w * .85); c.set_line_width(1.5); c.stroke()
    return over(to_img(far, .9), base, sh, to_img(s))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    save = lambda im, n: im.save(OUT / f"{n}.webp", quality=90, method=6)
    save(ground(), "zemin")
    for m, p in SHAPES.items():
        save(gloss(p), f"{m}_parlak"); save(decor(p), f"{m}_sus")
        save(light_layer(p, 0), f"{m}_isik0"); save(light_layer(p, 1), f"{m}_isik1")


if __name__ == "__main__":
    main()
