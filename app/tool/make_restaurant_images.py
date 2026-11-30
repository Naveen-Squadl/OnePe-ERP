#!/usr/bin/env python3
"""Draws the restaurant demo menu pictures (app/assets/demo_products/rest_*.png, 360x360).

Generic top-down dish illustrations (no brands, no photos). Run from the repo root:
    python3 app/tool/make_restaurant_images.py
The names must match `_restaurantMenu` in app/lib/core/local_demo_seed.dart (file = slug of the name).
"""
import math
import os
import random
import re

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'assets', 'demo_products')
FONT = os.path.join(ROOT, 'assets', 'fonts', 'Manrope-ExtraBold.ttf')
S = 720  # drawn at 2x, saved at 360

# name, category pill, style, veg?
MENU = [
    ('Idli (2 pcs)', 'SOUTH INDIAN', 'idli', True),
    ('Medu Vada (2 pcs)', 'SOUTH INDIAN', 'vada', True),
    ('Plain Dosa', 'SOUTH INDIAN', 'dosa', True),
    ('Masala Dosa', 'SOUTH INDIAN', 'masala_dosa', True),
    ('Ghee Roast Dosa', 'SOUTH INDIAN', 'ghee_dosa', True),
    ('Onion Uttapam', 'SOUTH INDIAN', 'uttapam', True),
    ('Ven Pongal', 'SOUTH INDIAN', 'pongal', True),
    ('Poori Masala', 'SOUTH INDIAN', 'poori', True),
    ('Parotta with Salna', 'SOUTH INDIAN', 'parotta', False),
    ('Paneer Butter Masala', 'NORTH INDIAN', 'curry_paneer', True),
    ('Kadai Paneer', 'NORTH INDIAN', 'curry_kadai', True),
    ('Palak Paneer', 'NORTH INDIAN', 'curry_palak', True),
    ('Dal Makhani', 'NORTH INDIAN', 'curry_dal_makhani', True),
    ('Dal Tadka', 'NORTH INDIAN', 'curry_dal', True),
    ('Chole Masala', 'NORTH INDIAN', 'curry_chole', True),
    ('Butter Chicken', 'NORTH INDIAN', 'curry_chicken', False),
    ('Chicken Chettinad', 'SOUTH INDIAN', 'curry_chettinad', False),
    ('Paneer Tikka', 'STARTERS', 'tikka_paneer', True),
    ('Gobi Manchurian', 'STARTERS', 'manchurian', True),
    ('Chicken 65', 'STARTERS', 'chicken65', False),
    ('Tandoori Chicken (Half)', 'STARTERS', 'tandoori', False),
    ('Veg Biryani', 'BIRYANI', 'biryani_veg', True),
    ('Chicken Biryani', 'BIRYANI', 'biryani_chicken', False),
    ('Mutton Biryani', 'BIRYANI', 'biryani_mutton', False),
    ('South Indian Meals', 'MEALS & RICE', 'meals', True),
    ('North Indian Thali', 'MEALS & RICE', 'thali', True),
    ('Jeera Rice', 'MEALS & RICE', 'jeera', True),
    ('Curd Rice', 'MEALS & RICE', 'curd_rice', True),
    ('Butter Naan', 'BREADS', 'naan', True),
    ('Garlic Naan', 'BREADS', 'garlic_naan', True),
    ('Tandoori Roti', 'BREADS', 'roti', True),
    ('Aloo Paratha', 'BREADS', 'paratha', True),
    ('Gulab Jamun (2 pcs)', 'DESSERTS', 'jamun', True),
    ('Rasmalai (2 pcs)', 'DESSERTS', 'rasmalai', True),
    ('Rava Kesari', 'DESSERTS', 'kesari', True),
    ('Filter Coffee', 'BEVERAGES', 'coffee', True),
    ('Masala Chai', 'BEVERAGES', 'chai', True),
    ('Sweet Lassi', 'BEVERAGES', 'lassi', True),
    ('Fresh Lime Soda', 'BEVERAGES', 'lime_soda', True),
    ('Mineral Water 1L', 'BEVERAGES', 'water', True),
    ('Soft Drink 300ml', 'BEVERAGES', 'soft_drink', True),
]

BG = {
    'SOUTH INDIAN': ((252, 236, 222), (232, 190, 160)),
    'NORTH INDIAN': ((252, 234, 222), (236, 186, 158)),
    'STARTERS': ((253, 236, 226), (238, 192, 170)),
    'BIRYANI': ((252, 240, 220), (234, 200, 150)),
    'MEALS & RICE': ((236, 244, 230), (196, 216, 180)),
    'BREADS': ((250, 242, 228), (226, 204, 170)),
    'DESSERTS': ((250, 236, 240), (230, 196, 208)),
    'BEVERAGES': ((230, 240, 248), (186, 208, 228)),
}


def slug(name):
    return 'rest_' + re.sub(r'^_+|_+$', '', re.sub(r'[^a-z0-9]+', '_', name.lower()))


def gradient(top, bottom):
    im = Image.new('RGB', (S, S), top)
    d = ImageDraw.Draw(im)
    for y in range(S):
        t = y / (S - 1)
        d.line([(0, y), (S, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return im


def shadow(im, box, radius=28, offset=(0, 18), alpha=70, ellipse=True):
    layer = Image.new('RGBA', im.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    b = [box[0] + offset[0], box[1] + offset[1], box[2] + offset[0], box[3] + offset[1]]
    (d.ellipse if ellipse else d.rounded_rectangle)(b, fill=(60, 30, 10, alpha), **({} if ellipse else {'radius': 30}))
    layer = layer.filter(ImageFilter.GaussianBlur(radius))
    im.alpha_composite(layer)


def shade(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c[:3])


def blob(d, cx, cy, r, color, rnd, points=14, jitter=0.12, outline=None):
    pts = []
    for k in range(points):
        a = 2 * math.pi * k / points
        rr = r * (1 + rnd.uniform(-jitter, jitter))
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    d.polygon(pts, fill=color, outline=outline)


def plate(im, cx, cy, r, steel=False):
    shadow(im, (cx - r, cy - r, cx + r, cy + r))
    d = ImageDraw.Draw(im)
    if steel:
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(196, 202, 208))
        d.ellipse((cx - r + 14, cy - r + 14, cx + r - 14, cy + r - 14), fill=(222, 226, 230))
        d.arc((cx - r + 6, cy - r + 6, cx + r - 6, cy + r - 6), 200, 320, fill=(245, 247, 249), width=6)
    else:
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(236, 236, 232))
        d.ellipse((cx - r + 18, cy - r + 18, cx + r - 18, cy + r - 18), fill=(252, 252, 250))
    return d


def leaf_plate(im, cx, cy, w, h):
    shadow(im, (cx - w, cy - h, cx + w, cy + h), ellipse=False)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((cx - w, cy - h, cx + w, cy + h), radius=40, fill=(70, 140, 60))
    d.line((cx - w + 20, cy, cx + w - 20, cy), fill=(120, 180, 90), width=6)
    for k in range(-4, 5):
        x = cx + k * w / 5
        d.line((x, cy, x + 50, cy - h + 20), fill=(100, 165, 80), width=3)
        d.line((x, cy, x + 50, cy + h - 20), fill=(100, 165, 80), width=3)
    return d


def bowl(im, cx, cy, r, fill, rim=(205, 120, 60), inner_rim=(230, 150, 85)):
    shadow(im, (cx - r, cy - r, cx + r, cy + r), radius=20, offset=(0, 12))
    d = ImageDraw.Draw(im)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=rim)
    d.ellipse((cx - r + 10, cy - r + 10, cx + r - 10, cy + r - 10), fill=inner_rim)
    d.ellipse((cx - r + 18, cy - r + 18, cx + r - 18, cy + r - 18), fill=fill)
    return d


def specks(d, cx, cy, r, colors, n, rnd, size=(5, 10), shape='ellipse'):
    for _ in range(n):
        a = rnd.uniform(0, 2 * math.pi)
        rr = r * math.sqrt(rnd.uniform(0, 1))
        x, y = cx + rr * math.cos(a), cy + rr * math.sin(a)
        s = rnd.uniform(*size)
        c = rnd.choice(colors)
        if shape == 'rect':
            d.rounded_rectangle((x - s, y - s, x + s, y + s), radius=s / 3, fill=c)
        elif shape == 'grain':
            ang = rnd.uniform(0, math.pi)
            dx, dy = s * math.cos(ang), s * math.sin(ang)
            d.line((x - dx, y - dy, x + dx, y + dy), fill=c, width=int(s * 0.7))
        else:
            d.ellipse((x - s, y - s, x + s, y + s), fill=c)


def coriander(d, cx, cy, r, rnd, n=14):
    specks(d, cx, cy, r, [(60, 140, 50), (80, 160, 60), (50, 120, 40)], n, rnd, (5, 9))


def chutneys(im, rnd, y=455):
    bowl(im, 200, y, 62, (236, 230, 205), rim=(180, 186, 192), inner_rim=(214, 218, 222))  # coconut chutney
    d = bowl(im, 360, y + 10, 62, (200, 110, 40), rim=(180, 186, 192), inner_rim=(214, 218, 222))  # sambar
    specks(d, 360, y + 10, 34, [(240, 170, 80), (120, 60, 20), (70, 140, 50)], 18, rnd, (4, 8))
    d = bowl(im, 520, y, 62, (200, 60, 40), rim=(180, 186, 192), inner_rim=(214, 218, 222))  # tomato chutney
    specks(ImageDraw.Draw(im), 200, y, 30, [(60, 120, 40), (40, 30, 30)], 8, rnd, (3, 5))


# ───────────── dishes ─────────────

def draw_dish(im, style, rnd):
    cx, cy = S // 2, 300
    if style == 'idli':
        plate(im, cx, cy, 210, steel=True)
        chutneys(im, rnd, 470)
        d = ImageDraw.Draw(im)
        for x in (cx - 80, cx + 80):
            d.ellipse((x - 85, cy - 120, x + 85, cy + 20), fill=(250, 250, 244))
            d.ellipse((x - 60, cy - 105, x + 40, cy - 40), fill=(255, 255, 255))
            d.arc((x - 85, cy - 120, x + 85, cy + 20), 20, 160, fill=(222, 216, 200), width=8)
    elif style == 'vada':
        plate(im, cx, cy, 210, steel=True)
        chutneys(im, rnd, 470)
        d = ImageDraw.Draw(im)
        for x in (cx - 82, cx + 82):
            blob(d, x, cy - 50, 82, (176, 106, 40), rnd, 18, 0.06)
            blob(d, x, cy - 54, 70, (204, 136, 60), rnd, 18, 0.05)
            specks(d, x, cy - 54, 60, [(160, 90, 30), (220, 160, 80)], 25, rnd, (3, 6))
            d.ellipse((x - 20, cy - 74, x + 20, cy - 34), fill=(222, 226, 230))
    elif style in ('dosa', 'masala_dosa', 'ghee_dosa'):
        plate(im, cx, cy, 230)
        chutneys(im, rnd, 500)
        d = ImageDraw.Draw(im)
        col = {'dosa': (226, 170, 80), 'masala_dosa': (214, 150, 60), 'ghee_dosa': (196, 120, 40)}[style]
        if style == 'ghee_dosa':  # cone
            d.polygon([(cx - 170, cy + 60), (cx + 170, cy + 60), (cx, cy - 210)], fill=col)
            d.polygon([(cx - 120, cy + 60), (cx + 30, cy + 60), (cx - 20, cy - 150)], fill=shade(col, 1.15))
        else:  # roll across the plate
            d.rounded_rectangle((cx - 280, cy - 90, cx + 280, cy + 30), radius=60, fill=col)
            d.rounded_rectangle((cx - 270, cy - 80, cx + 270, cy - 20), radius=40, fill=shade(col, 1.12))
        specks(d, cx, cy - 40, 120, [shade(col, 0.8), shade(col, 0.7)], 50, rnd, (4, 9))
        if style == 'masala_dosa':
            d.ellipse((cx + 150, cy - 60, cx + 250, cy + 10), fill=(240, 190, 60))
            specks(d, cx + 200, cy - 25, 35, [(250, 210, 90), (220, 160, 40), (90, 150, 60)], 14, rnd, (4, 8))
    elif style == 'uttapam':
        plate(im, cx, cy, 230)
        chutneys(im, rnd, 500)
        d = ImageDraw.Draw(im)
        blob(d, cx, cy - 20, 175, (214, 160, 80), rnd, 26, 0.03)
        blob(d, cx, cy - 20, 160, (240, 206, 140), rnd, 26, 0.03)
        specks(d, cx, cy - 20, 140, [(170, 70, 140), (200, 100, 170), (70, 150, 60), (220, 60, 40)], 70, rnd, (5, 10))
    elif style == 'pongal':
        plate(im, cx, cy, 220, steel=True)
        chutneys(im, rnd, 480)
        d = ImageDraw.Draw(im)
        blob(d, cx, cy - 30, 150, (238, 214, 150), rnd, 22, 0.08)
        specks(d, cx, cy - 30, 130, [(250, 236, 190), (60, 40, 30), (210, 170, 80), (180, 130, 50)], 90, rnd, (4, 8))
        d.ellipse((cx - 40, cy - 70, cx + 30, cy - 20), fill=(250, 210, 90))  # ghee
    elif style == 'poori':
        plate(im, cx, cy, 230, steel=True)
        d = bowl(im, cx + 150, cy + 150, 80, (236, 190, 60), rim=(180, 186, 192), inner_rim=(214, 218, 222))
        specks(d, cx + 150, cy + 150, 50, [(250, 220, 110), (200, 150, 30), (70, 140, 50)], 20, rnd, (5, 10))
        d = ImageDraw.Draw(im)
        for (x, y) in ((cx - 90, cy - 70), (cx + 70, cy - 90), (cx - 40, cy + 70)):
            d.ellipse((x - 95, y - 85, x + 95, y + 85), fill=(214, 150, 60))
            d.ellipse((x - 80, y - 72, x + 75, y + 65), fill=(236, 186, 96))
            d.arc((x - 60, y - 55, x + 40, y + 30), 190, 300, fill=(250, 220, 150), width=8)
    elif style == 'parotta':
        plate(im, cx, cy, 230)
        d = bowl(im, cx + 150, cy + 150, 85, (170, 70, 30))
        specks(d, cx + 150, cy + 150, 55, [(130, 50, 20), (210, 110, 50), (70, 140, 50)], 20, rnd, (5, 10))
        d = ImageDraw.Draw(im)
        for (x, y) in ((cx - 70, cy - 40), (cx + 40, cy - 80)):
            d.ellipse((x - 120, y - 110, x + 120, y + 110), fill=(222, 180, 110))
            for k in range(6):
                rr = 110 - k * 18
                d.arc((x - rr, y - rr, x + rr, y + rr), k * 40, k * 40 + 260, fill=(196, 140, 70), width=6)
    elif style.startswith('curry_'):
        kind = style[6:]
        gravy = {'paneer': (232, 120, 50), 'kadai': (200, 80, 40), 'palak': (70, 120, 40), 'dal_makhani': (110, 50, 30),
                 'dal': (236, 180, 50), 'chole': (150, 80, 30), 'chicken': (226, 110, 50), 'chettinad': (130, 50, 20)}[kind]
        d = bowl(im, cx, cy + 10, 230, gravy)
        blob(d, cx, cy + 10, 175, shade(gravy, 1.08), rnd, 20, 0.04)
        if kind in ('paneer', 'kadai', 'palak'):
            specks(d, cx, cy + 10, 140, [(252, 246, 230), (244, 236, 214)], 14, rnd, (20, 26), 'rect')
        if kind == 'kadai':
            specks(d, cx, cy + 10, 150, [(60, 150, 60), (220, 60, 40), (240, 200, 60)], 22, rnd, (10, 16), 'rect')
        if kind in ('chicken', 'chettinad'):
            specks(d, cx, cy + 10, 140, [shade(gravy, 0.75), (200, 120, 70)], 14, rnd, (20, 28))
        if kind == 'chole':
            specks(d, cx, cy + 10, 150, [(220, 170, 100), (200, 150, 80)], 60, rnd, (8, 12))
        if kind in ('dal', 'chettinad'):
            specks(d, cx, cy + 10, 150, [(40, 30, 20), (180, 40, 30)], 25, rnd, (4, 7))
        if kind in ('paneer', 'chicken', 'dal_makhani', 'palak'):  # cream swirl
            for k in range(3):
                rr = 90 - k * 28
                d.arc((cx - rr, cy + 10 - rr, cx + rr, cy + 10 + rr), k * 60, k * 60 + 250, fill=(252, 244, 230), width=10)
        coriander(d, cx, cy + 10, 150, rnd)
    elif style in ('tikka_paneer', 'chicken65', 'tandoori', 'manchurian'):
        d = plate(im, cx, cy + 10, 240)
        if style == 'tikka_paneer':
            for k in range(-2, 3):
                x = cx + k * 70
                d.line((cx - 210, cy + 10 + k * 26, cx + 210, cy - 20 + k * 26), fill=(160, 120, 80), width=6)
            specks(d, cx, cy + 10, 150, [(236, 140, 60), (226, 120, 50)], 12, rnd, (24, 30), 'rect')
            specks(d, cx, cy + 10, 150, [(90, 160, 60), (230, 70, 50), (170, 70, 140)], 12, rnd, (12, 18), 'rect')
            specks(d, cx, cy + 10, 150, [(150, 60, 20)], 30, rnd, (3, 6))
        elif style == 'chicken65':
            specks(d, cx, cy, 140, [(200, 50, 30), (180, 40, 25), (220, 70, 40)], 22, rnd, (22, 32))
            specks(d, cx, cy, 140, [(60, 120, 40)], 16, rnd, (5, 9))
        elif style == 'manchurian':
            specks(d, cx, cy, 140, [(130, 50, 25), (150, 60, 30)], 18, rnd, (24, 32))
            specks(d, cx, cy, 150, [(90, 170, 70), (250, 250, 240)], 24, rnd, (6, 10), 'rect')
        else:
            for (x, y, a) in ((cx - 70, cy - 30, 0), (cx + 80, cy + 10, 1)):
                blob(d, x, y, 100, (190, 50, 30), rnd, 14, 0.15)
                blob(d, x - 10, y - 10, 70, (220, 80, 40), rnd, 14, 0.15)
                specks(d, x, y, 70, [(120, 30, 15), (80, 20, 10)], 20, rnd, (4, 8))
        # onion rings + lemon
        for (x, y) in ((cx - 150, cy + 150), (cx - 90, cy + 175)):
            d.ellipse((x - 36, y - 36, x + 36, y + 36), outline=(190, 110, 170), width=8)
        d.pieslice((cx + 90, cy + 110, cx + 190, cy + 210), 180, 360, fill=(240, 220, 70))
    elif style.startswith('biryani'):
        d = bowl(im, cx, cy + 10, 235, (246, 238, 214), rim=(150, 70, 30), inner_rim=(180, 95, 45))
        specks(d, cx, cy + 10, 185, [(252, 248, 236), (246, 236, 210), (240, 160, 50), (250, 200, 80)], 650, rnd, (6, 10), 'grain')
        if style != 'biryani_veg':
            col = (150, 70, 30) if style == 'biryani_chicken' else (110, 50, 25)
            specks(d, cx, cy + 10, 120, [col, shade(col, 1.2)], 7, rnd, (24, 32))
        else:
            specks(d, cx, cy + 10, 160, [(240, 140, 40), (90, 170, 60), (252, 246, 230)], 40, rnd, (7, 12), 'rect')
        specks(d, cx, cy + 10, 160, [(120, 60, 20)], 20, rnd, (5, 8))  # fried onion
        coriander(d, cx, cy + 10, 160, rnd, 18)
        if style != 'biryani_veg':
            d.ellipse((cx + 40, cy - 30, cx + 110, cy + 40), fill=(252, 252, 246))
            d.ellipse((cx + 58, cy - 12, cx + 92, cy + 22), fill=(250, 190, 40))
    elif style == 'meals':
        leaf_plate(im, cx, cy + 20, 300, 210)
        d = ImageDraw.Draw(im)
        blob(d, cx, cy + 60, 110, (252, 250, 242), rnd, 20, 0.06)
        specks(d, cx, cy + 60, 95, [(240, 238, 228)], 150, rnd, (5, 8), 'grain')
        for (x, y, col) in ((cx - 210, cy - 100, (200, 110, 40)), (cx - 90, cy - 120, (230, 190, 60)), (cx + 30, cy - 125, (150, 60, 30)),
                            (cx + 150, cy - 115, (240, 236, 220)), (cx + 230, cy - 40, (90, 150, 60)), (cx - 240, cy + 10, (230, 120, 50))):
            bowl(im, x, y, 54, col, rim=(180, 186, 192), inner_rim=(214, 218, 222))
        d = ImageDraw.Draw(im)
        d.ellipse((cx + 140, cy + 60, cx + 230, cy + 150), fill=(246, 220, 150))  # papad
        specks(d, cx + 185, cy + 105, 38, [(220, 180, 100)], 12, rnd, (3, 5))
    elif style == 'thali':
        d = plate(im, cx, cy + 10, 260, steel=True)
        for (a, col) in ((200, (232, 120, 50)), (250, (236, 180, 50)), (300, (70, 120, 40)), (350, (150, 80, 30)), (40, (250, 246, 236))):
            x, y = cx + 165 * math.cos(math.radians(a)), cy + 10 + 165 * math.sin(math.radians(a))
            bowl(im, int(x), int(y), 60, col, rim=(180, 186, 192), inner_rim=(214, 218, 222))
        d = ImageDraw.Draw(im)
        d.ellipse((cx - 210, cy + 40, cx - 60, cy + 190), fill=(226, 190, 120))  # roti
        specks(d, cx - 135, cy + 115, 60, [(170, 110, 50)], 14, rnd, (4, 8))
        blob(d, cx + 10, cy + 40, 70, (252, 250, 242), rnd, 16, 0.08)
        specks(d, cx + 10, cy + 40, 60, [(236, 230, 210)], 70, rnd, (4, 7), 'grain')
        d.ellipse((cx + 70, cy + 120, cx + 120, cy + 170), fill=(190, 60, 50))  # jamun
    elif style in ('jeera', 'curd_rice'):
        d = bowl(im, cx, cy + 10, 230, (252, 248, 236), rim=(180, 186, 192), inner_rim=(214, 218, 222))
        specks(d, cx, cy + 10, 180, [(252, 250, 242), (240, 236, 222)], 650, rnd, (6, 10), 'grain')
        if style == 'jeera':
            specks(d, cx, cy + 10, 170, [(110, 80, 40), (90, 60, 30)], 60, rnd, (4, 6), 'grain')
            coriander(d, cx, cy + 10, 160, rnd, 12)
        else:
            specks(d, cx, cy + 10, 170, [(30, 30, 30), (200, 50, 40), (80, 150, 60)], 40, rnd, (3, 6))
            specks(d, cx, cy + 10, 120, [(170, 60, 120)], 10, rnd, (6, 9))  # pomegranate
    elif style in ('naan', 'garlic_naan', 'roti', 'paratha'):
        d = plate(im, cx, cy + 10, 240)
        if style in ('naan', 'garlic_naan'):
            for (x, y) in ((cx - 50, cy - 10), (cx + 40, cy + 40)):
                d.ellipse((x - 170, y - 110, x + 170, y + 110), fill=(236, 206, 150))
                d.ellipse((x - 150, y - 95, x + 150, y + 95), fill=(244, 222, 172))
                specks(d, x, y, 120, [(150, 90, 40), (120, 70, 30)], 28, rnd, (6, 14))
                specks(d, x, y, 110, [(250, 210, 90)], 20, rnd, (8, 14))  # butter
                if style == 'garlic_naan':
                    specks(d, x, y, 120, [(70, 140, 50), (250, 246, 230)], 40, rnd, (4, 7))
        elif style == 'roti':
            for (x, y) in ((cx - 40, cy - 20), (cx + 40, cy + 30)):
                d.ellipse((x - 150, y - 150, x + 150, y + 150), fill=(214, 170, 110))
                d.ellipse((x - 140, y - 140, x + 140, y + 140), fill=(226, 186, 124))
                specks(d, x, y, 120, [(140, 80, 30), (110, 60, 25)], 30, rnd, (5, 12))
        else:
            d.ellipse((cx - 180, cy - 170, cx + 180, cy + 190), fill=(210, 150, 70))
            d.ellipse((cx - 165, cy - 155, cx + 165, cy + 175), fill=(228, 176, 90))
            specks(d, cx, cy + 10, 140, [(170, 100, 40), (200, 130, 60)], 40, rnd, (6, 12))
            d.rounded_rectangle((cx + 60, cy + 60, cx + 130, cy + 110), radius=10, fill=(252, 236, 150))  # butter cube
    elif style in ('jamun', 'rasmalai', 'kesari'):
        if style == 'kesari':
            d = plate(im, cx, cy + 10, 220)
            blob(d, cx, cy + 10, 140, (246, 150, 40), rnd, 20, 0.06)
            specks(d, cx, cy + 10, 120, [(250, 176, 70), (236, 130, 30)], 60, rnd, (4, 8))
            specks(d, cx, cy + 10, 110, [(240, 220, 170), (130, 60, 120)], 14, rnd, (7, 10))  # cashew, raisin
        else:
            syrup = (214, 140, 50) if style == 'jamun' else (250, 240, 200)
            d = bowl(im, cx, cy + 10, 220, syrup, rim=(180, 186, 192), inner_rim=(214, 218, 222))
            for x in (cx - 75, cx + 75):
                if style == 'jamun':
                    d.ellipse((x - 70, cy - 60, x + 70, cy + 80), fill=(110, 40, 25))
                    d.ellipse((x - 45, cy - 40, x + 5, cy + 5), fill=(160, 70, 40))
                else:
                    d.ellipse((x - 72, cy - 50, x + 72, cy + 70), fill=(252, 248, 230))
                    specks(d, x, cy + 10, 50, [(110, 160, 60), (230, 170, 40), (220, 120, 60)], 14, rnd, (4, 7))
    elif style in ('coffee', 'chai', 'lassi', 'lime_soda', 'water', 'soft_drink'):
        draw_drink(im, style, rnd)


def draw_drink(im, style, rnd):
    cx, base = S // 2, 470
    shadow(im, (cx - 150, base - 30, cx + 150, base + 30), radius=22, offset=(0, 6))
    d = ImageDraw.Draw(im)
    if style == 'coffee':  # steel tumbler in a dabarah
        d.rounded_rectangle((cx - 170, base - 70, cx + 170, base + 10), radius=30, fill=(170, 178, 186))
        d.ellipse((cx - 170, base - 100, cx + 170, base - 40), fill=(200, 206, 212))
        d.ellipse((cx - 150, base - 92, cx + 150, base - 48), fill=(150, 100, 60))
        d.polygon([(cx - 90, base - 70), (cx + 90, base - 70), (cx + 110, base - 330), (cx - 110, base - 330)], fill=(196, 202, 208))
        d.rectangle((cx - 60, base - 330, cx - 40, base - 80), fill=(222, 226, 230))
        d.ellipse((cx - 110, base - 355, cx + 110, base - 305), fill=(214, 218, 222))
        d.ellipse((cx - 100, base - 348, cx + 100, base - 312), fill=(206, 170, 120))  # froth
        specks(d, cx, base - 330, 60, [(226, 196, 150)], 20, rnd, (4, 8))
    elif style == 'chai':
        d.ellipse((cx - 190, base - 40, cx + 190, base + 30), fill=(236, 236, 232))
        d.rounded_rectangle((cx - 120, base - 250, cx + 120, base - 10), radius=40, fill=(250, 250, 246))
        d.arc((cx + 80, base - 210, cx + 200, base - 90), 270, 90, fill=(250, 250, 246), width=22)
        d.ellipse((cx - 120, base - 280, cx + 120, base - 220), fill=(236, 236, 232))
        d.ellipse((cx - 108, base - 272, cx + 108, base - 228), fill=(196, 140, 90))
        for k in range(3):
            x = cx - 50 + k * 50
            d.arc((x - 20, base - 400, x + 20, base - 320), 90, 270, fill=(255, 255, 255), width=6)
    elif style in ('lassi', 'lime_soda'):
        body = (250, 246, 230) if style == 'lassi' else (220, 240, 200)
        d.polygon([(cx - 110, base - 360), (cx + 110, base - 360), (cx + 85, base), (cx - 85, base)], fill=(236, 242, 246))
        d.polygon([(cx - 100, base - 330), (cx + 100, base - 330), (cx + 80, base - 10), (cx - 80, base - 10)], fill=body)
        d.ellipse((cx - 110, base - 375, cx + 110, base - 345), fill=(244, 248, 250))
        if style == 'lassi':
            d.ellipse((cx - 100, base - 370, cx + 100, base - 330), fill=(255, 252, 240))
            specks(d, cx, base - 350, 50, [(230, 170, 40), (130, 160, 60)], 12, rnd, (4, 7))
        else:
            specks(d, cx, base - 170, 70, [(255, 255, 255)], 30, rnd, (4, 8))  # bubbles
            d.pieslice((cx + 50, base - 420, cx + 170, base - 300), 90, 270, fill=(140, 200, 60))
            d.pieslice((cx + 60, base - 410, cx + 160, base - 310), 90, 270, fill=(200, 236, 120))
            d.line((cx - 30, base - 440, cx + 10, base - 100), fill=(230, 60, 60), width=12)  # straw
        d.line((cx - 80, base - 320, cx - 66, base - 30), fill=(255, 255, 255), width=10)
    elif style == 'water':
        d.rounded_rectangle((cx - 85, base - 330, cx + 85, base), radius=36, fill=(200, 226, 244))
        d.rounded_rectangle((cx - 40, base - 400, cx + 40, base - 320), radius=16, fill=(200, 226, 244))
        d.rounded_rectangle((cx - 46, base - 430, cx + 46, base - 395), radius=8, fill=(40, 110, 200))
        d.rectangle((cx - 85, base - 230, cx + 85, base - 120), fill=(40, 110, 200))
        d.text((cx, base - 175), 'WATER', fill=(255, 255, 255), font=ImageFont.truetype(FONT, 36), anchor='mm')
        d.line((cx - 60, base - 310, cx - 60, base - 250), fill=(240, 248, 255), width=10)
    else:  # soft drink bottle (generic)
        d.rounded_rectangle((cx - 75, base - 300, cx + 75, base), radius=34, fill=(90, 40, 30))
        d.polygon([(cx - 75, base - 280), (cx + 75, base - 280), (cx + 30, base - 390), (cx - 30, base - 390)], fill=(90, 40, 30))
        d.rectangle((cx - 30, base - 420, cx + 30, base - 385), fill=(90, 40, 30))
        d.rounded_rectangle((cx - 36, base - 440, cx + 36, base - 415), radius=6, fill=(220, 50, 50))
        d.rectangle((cx - 75, base - 210, cx + 75, base - 120), fill=(220, 50, 50))
        d.text((cx, base - 165), 'COLA', fill=(255, 255, 255), font=ImageFont.truetype(FONT, 38), anchor='mm')
        d.line((cx - 52, base - 270, cx - 52, base - 230), fill=(160, 100, 80), width=10)


def label(im, name, pill, veg):
    d = ImageDraw.Draw(im)
    # veg / non-veg mark
    col = (30, 140, 60) if veg else (190, 40, 40)
    if pill == 'BEVERAGES':
        col = None
    if col:
        d.rounded_rectangle((30, 30, 82, 82), radius=6, outline=col, width=5, fill=(255, 255, 255))
    if col and veg:
        d.ellipse((44, 44, 68, 68), fill=col)
    elif col:
        d.polygon([(56, 42), (70, 68), (42, 68)], fill=col)
    f = ImageFont.truetype(FONT, 28)
    w = d.textlength(pill, font=f)
    d.rounded_rectangle((S - 40 - w - 36, 28, S - 40, 84), radius=28, fill=(255, 255, 255))
    d.text((S - 40 - w / 2 - 18, 56), pill, fill=(24, 52, 97), font=f, anchor='mm')
    # name ribbon
    size = 44
    font = ImageFont.truetype(FONT, size)
    while d.textlength(name, font=font) > S - 120 and size > 28:
        size -= 2
        font = ImageFont.truetype(FONT, size)
    shadow(im, (60, S - 130, S - 60, S - 50), radius=14, offset=(0, 6), alpha=50, ellipse=False)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((50, S - 132, S - 50, S - 44), radius=44, fill=(255, 252, 244))
    d.text((S / 2, S - 88), name.upper(), fill=(24, 52, 97), font=font, anchor='mm')


def main():
    os.makedirs(OUT, exist_ok=True)
    for i, (name, pill, style, veg) in enumerate(MENU):
        rnd = random.Random(1000 + i)
        top, bottom = BG[pill]
        im = gradient(top, bottom).convert('RGBA')
        draw_dish(im, style, rnd)
        label(im, name, pill, veg)
        out = im.convert('RGB').resize((360, 360), Image.LANCZOS).quantize(colors=128, method=Image.Quantize.MEDIANCUT)
        out.save(os.path.join(OUT, slug(name) + '.png'), optimize=True)
    print(f'{len(MENU)} pictures in {OUT}')


if __name__ == '__main__':
    main()
