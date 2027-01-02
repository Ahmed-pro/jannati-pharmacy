"""يصنع من الشعار في design كل صوره: أيقونات الأندرويد والآيفون، وشاشة البداية،
وصور assets/brand. يحتاج Pillow و numpy.

    python3 tool/brand_assets.py
"""
import glob
import os
import re

import numpy as np
from PIL import Image, ImageDraw

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
RES = 'android/app/src/main/res'
IOS = 'ios/Runner/Assets.xcassets'


def load(path):
    """الشعار كاملًا، والكلمة العربية وحدها بلا JANATY (بين نقط الياء ونقطة الجيم)."""
    full = np.asarray(Image.open(path).convert('RGBA'))
    word = full.copy()
    word[462:, 419:1339, 3] = 0
    return full, word


def icon_mark(full, word):
    """للأيقونة: JANATY تحت الكلمة وأكبر مما في الشعار، لتُقرأ وهي صغيرة."""
    source = Image.fromarray(full)
    spans = [(506, 568), (622, 708), (764, 840), (895, 981), (1025, 1096), (1147, 1225)]
    letters = [source.crop((a, 466, b, 561)) for a, b in spans]
    letters = [i.resize((i.width * 2, i.height * 2), Image.LANCZOS) for i in letters]
    gap, top = 62, source.height + 44
    out = Image.new('RGBA', (source.width, top + letters[0].height), (255, 255, 255, 0))
    out.alpha_composite(Image.fromarray(word))
    x = (out.width - sum(i.width for i in letters) - gap * 5) // 2
    for i in letters:
        out.alpha_composite(i, (x, top))
        x += i.width + gap
    return np.asarray(out)


logo, word = load('design/janaty_logo.png')
night_logo, night_word = load('design/janaty_logo_dark.png')
mark = icon_mark(logo, word)


def scaled(a, width):
    i = Image.fromarray(a)
    return i.resize((width, round(width * i.height / i.width)), Image.LANCZOS)


def centered(a, size, share, background=None):
    """الشعار في وسط مربع، وعرضه `share` من ضلعه."""
    out = Image.new('RGBA', (size, size), background or (255, 255, 255, 0))
    i = scaled(a, round(size * share))
    out.alpha_composite(i, ((size - i.width) // 2, (size - i.height) // 2))
    return out


def rounded(i):
    n = i.width * 8
    mask = Image.new('L', (n, n), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, n - 1, n - 1), n * 0.225, fill=255)
    i.putalpha(mask.resize(i.size, Image.LANCZOS))
    return i


def save(i, path, mode='RGBA'):
    i.convert(mode).save(path, optimize=True)


for name, a, width in (
    ('logo', logo, 800),
    ('logo_dark', night_logo, 800),
    ('word', word, 400),
    ('word_dark', night_word, 400),
):
    save(scaled(a, width), f'assets/brand/janaty_{name}.png')

for d, x in dict(mdpi=1, hdpi=1.5, xhdpi=2, xxhdpi=3, xxxhdpi=4).items():
    icon = rounded(centered(mark, int(48 * x), 0.84, 'white'))
    save(icon, f'{RES}/mipmap-{d}/ic_launcher.png')
    # الأيقونة المتكيفة: الأجهزة تقص كل ما خرج عن دائرة 66 من 108.
    save(centered(mark, int(108 * x), 61 / 108), f'{RES}/mipmap-{d}/ic_launcher_foreground.png')
    save(centered(logo, int(180 * x), 1, 'white'), f'{RES}/drawable-{d}/launch_logo.png', 'RGB')

# آبل ترفض الشفافية في الأيقونة.
for path in glob.glob(f'{IOS}/AppIcon.appiconset/*.png'):
    points, scale = re.search(r'-([\d.]+)x[\d.]+@(\d)x', path).groups()
    save(centered(mark, round(float(points) * int(scale)), 0.84, 'white'), path, 'RGB')
for suffix, x in (('', 1), ('@2x', 2), ('@3x', 3)):
    save(centered(logo, 180 * x, 1, 'white'), f'{IOS}/LaunchImage.imageset/LaunchImage{suffix}.png', 'RGB')
