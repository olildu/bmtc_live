"""Five app icon concepts on a 64 px grid, saved as 1024 px squares. iOS rounds the corners itself."""
import os
from PIL import Image, ImageDraw
N = 64
OUT = os.path.dirname(os.path.abspath(__file__))
h = lambda s: tuple(int(s[i:i + 2], 16) for i in (1, 3, 5))

class Art:
    def __init__(s, bg): s.im = Image.new('RGB', (N, N), h(bg))
    def r(s, x, y, w, hh, c): s.im.paste(h(c), (int(x), int(y), int(x + w), int(y + hh)))
    def chamfer(s, x, y, w, hh, c, k=2):
        """A block with stepped corners."""
        for i in range(k): s.r(x + k - i, y + i, w - 2 * (k - i), hh - 2 * i, c)
        s.r(x, y + k, w, hh - 2 * k, c)

BLUE = dict(b='#3d63e0', hi='#5b7ff2', d='#2a48b0', dd='#1d3385', l='#c9d6ff')
WHITE = dict(b='#eef1fb', hi='#ffffff', d='#b4c0e8', dd='#8393c9', l='#3d63e0')

FONT = {'5': ('111', '100', '111', '001', '111'), '0': ('111', '101', '101', '101', '111'), '-': ('000', '000', '111', '000', '000'), 'D': ('110', '101', '101', '101', '110')}
def led(a, x, y, text='500-D'):
    """The route number on the destination board."""
    for n, ch in enumerate(text):
        for j, row in enumerate(FONT[ch]):
            for i, on in enumerate(row):
                if on == '1': a.r(x + n * 4 + i, y + 1 + j, 1, 1, '#ffc53d')

def disc(a, cx, cy, rad, c):
    for yy in range(N):
        for xx in range(N):
            if (xx + .5 - cx) ** 2 + (yy + .5 - cy) ** 2 <= rad * rad: a.r(xx, yy, 1, 1, c)

def front(a, x, y, w=44, hh=48, p=BLUE, glass=None, tyres=True):
    """The bus coming towards you."""
    k = '#0b1230'
    if tyres:
        a.r(x + 5, y + hh - 2, 8, 6, '#07080c'); a.r(x + w - 13, y + hh - 2, 8, 6, '#07080c')
    a.r(x - 3, y + 15, 4, 9, p['dd']); a.r(x + w - 1, y + 15, 4, 9, p['dd'])
    a.chamfer(x, y, w, hh, p['b'], 3)
    a.r(x + 3, y, w - 6, 1, p['l']); a.r(x + 2, y + 1, w - 4, 1, p['hi']); a.r(x + w - 2, y + 4, 2, hh - 8, p['d'])
    a.chamfer(x + 6, y + 4, w - 12, 8, k, 1)                      # destination board, amber LEDs
    led(a, x + w // 2 - 10, y + 5)
    gx, gy, gw, gh = x + 4, y + 14, w - 8, min(17, hh - 31)
    a.chamfer(gx, gy, gw, gh, k, 1)
    if glass: glass(a, gx + 1, gy + 1, gw - 2, gh - 2)
    else:
        a.r(gx + 1, gy + 1, gw - 2, gh - 2, '#ffe9a3'); a.r(gx + 1, gy + 1, gw - 2, 4, '#fff6d4'); a.r(gx + 1, gy + gh - 4, gw - 2, 3, '#f2cf78')
        a.r(gx + gw / 2 - 1, gy, 2, gh, k)
        for i in range(6):
            a.r(gx + 4 + i, gy + gh - 4 - i, 2, 1, '#fffdf2'); a.r(gx + gw / 2 + 4 + i, gy + gh - 4 - i, 2, 1, '#fffdf2')
    a.r(x, y + hh - 15, w, 2, p['l'])
    for q in (x + 4, x + w - 12):
        a.chamfer(q, y + hh - 11, 8, 5, p['dd'], 1); a.r(q + 1, y + hh - 10, 6, 3, '#ffffff'); a.r(q + 1, y + hh - 8, 6, 1, '#ffeeb0')
    a.r(x + 15, y + hh - 11, w - 30, 5, k)
    for j in (0, 2, 4): a.r(x + 16, y + hh - 11 + j, w - 32, 1, p['dd'])
    a.r(x + 1, y + hh - 4, w - 2, 3, p['d']); a.r(x + 3, y + hh - 1, w - 6, 1, p['dd'])

def vidhana(a, x, y, w, hh):
    """The city on the windscreen."""
    g = y + hh
    a.r(x, y, w, hh, '#1b2550'); a.r(x, y + 5, w, hh - 5, '#2b3a78'); a.r(x, y + 10, w, hh - 10, '#4459a8')
    a.r(x + w - 8, y + 2, 3, 3, '#fff1c9')
    for q, ww, t in ((0, 4, 6), (4, 3, 9), (w - 4, 4, 7), (w - 7, 3, 5)): a.r(x + q, g - t, ww, t, '#16204a')
    for q, t in ((1, 4), (5, 7), (5, 4), (w - 3, 5)): a.r(x + q, g - t, 1, 1, '#ffe9a3')
    c = x + w / 2
    a.r(c - 10, g - 6, 20, 6, '#ffe9a3'); a.r(c - 8, g - 8, 16, 2, '#f2cf78'); a.r(c - 3, g - 11, 6, 3, '#ffe9a3'); a.r(c - 2, g - 12, 4, 1, '#f2cf78'); a.r(c - .5, g - 14, 1, 2, '#ffffff')
    for i in range(5): a.r(c - 9 + i * 4, g - 5, 2, 5, '#b98b3c')

PURPLE = dict(b='#9b5de5', hi='#b983f5', d='#7440b8', dd='#4f2a85', l='#f1e6ff')

def train(a, x, y, w=28, hh=32, p=PURPLE, lamp='#ffffff'):
    """The metro coming towards you: narrower roof, one big dark windscreen, lights low down."""
    k = '#120b24'
    a.chamfer(x, y, w, hh, p['b'], 5); a.r(x + 5, y, w - 10, 1, p['l']); a.r(x + 4, y + 1, w - 8, 1, p['hi'])
    a.r(x + w - 2, y + 6, 2, hh - 12, p['d'])
    a.r(x + w // 2 - 4, y + 2, 8, 2, k); a.r(x + w // 2 - 3, y + 2, 6, 1, '#ffc53d')
    g = int(hh * .40)
    a.chamfer(x + 3, y + 5, w - 6, g, k, 2); a.chamfer(x + 4, y + 6, w - 8, g - 2, '#ffe9a3', 1); a.r(x + 5, y + 6, w - 10, 2, '#fff6d4')
    a.r(x + w // 2 - 1, y + 5, 2, g, k)
    s = y + 5 + g + 2
    a.r(x, s, w, 2, p['l'])
    for q in (x + 3, x + w - 8): a.r(q, s + 4, 5, 3, lamp)
    a.r(x + w // 2 - 3, s + 4, 6, 3, p['dd'])
    a.r(x + 4, y + hh - 3, w - 8, 3, p['d'])

def skyline(a, g):
    for x, w, t in ((0, 9, 24), (9, 6, 15), (50, 7, 17), (57, 7, 30)):
        a.r(x, g - t, w, t, '#111a3c')
        for i in range(1, w - 1, 3):
            for j in range(3, t - 2, 4):
                if (x + i * 5 + j) % 3: a.r(x + i, g - t + j, 1, 2, '#ffe9a3')

def together():
    a = Art('#1b2550')
    a.r(0, 22, 64, 42, '#243063'); skyline(a, 47)
    a.r(0, 47, 64, 1, '#5a6078'); a.r(0, 48, 64, 16, '#17181c')
    a.r(36, 41, 3, 10, '#3b3550'); a.r(53, 41, 3, 10, '#3b3550')
    train(a, 31, 7, 28, 38)
    front(a, 5, 13, 34, 44, glass=None)
    return a

def split():
    """One vehicle: bus on the left, metro on the right."""
    a = Art('#eef1fb')
    a.r(32, 0, 32, 64, '#e9dcfb'); a.r(0, 52, 32, 12, '#c9d6ff'); a.r(32, 52, 32, 12, '#d3bbf5')
    k, x, y = '#0b1230', 8, 7
    for p, left in ((BLUE, True), (PURPLE, False)):
        s = Art('#ff00ff')
        s.r(x + 6, y + 43, 10, 7, '#07080c') if left else s.r(x + 33, y + 43, 5, 7, p['dd'])
        s.r(x - 3, y + 15, 3, 10, p['dd']) if left else None
        s.chamfer(x, y, 48, 45, p['b'], 3 if left else 9); s.r(x + 8, y, 32, 1, p['l']); s.r(x + 7, y + 1, 34, 1, p['hi'])
        s.chamfer(x + 12, y + 4, 24, 6, k, 1); s.r(x + 15, y + 6, 18, 2, '#ffc53d')
        s.chamfer(x + 5, y + 13, 38, 15, k, 1 if left else 3); s.chamfer(x + 6, y + 14, 36, 13, '#ffe9a3', 1 if left else 3); s.r(x + 8, y + 14, 32, 4, '#fff6d4')
        s.r(x, y + 31, 48, 2, p['l'])
        s.r(x + 5, y + 36, 8, 4, '#ffffff'); s.r(x + 35, y + 36, 8, 4, '#ffffff'); s.r(x + 17, y + 36, 14, 4, k); s.r(x + 2, y + 42, 44, 3, p['d'])
        src, dst = s.im.load(), a.im.load()
        for yy in range(N):
            for xx in (range(0, 32) if left else range(32, N)):
                if src[xx, yy] != h('#ff00ff'): dst[xx, yy] = src[xx, yy]
    a.r(31, y + 13, 2, 15, k)
    return a

def sunset():
    a = Art('#3a1e45')
    for y, c in ((0, '#3a1e45'), (14, '#5a2850'), (26, '#863853'), (37, '#b4504c'), (44, '#d97648')): a.r(0, y, 64, 64 - y, c)
    for x, w, t in ((0, 6, 12), (6, 5, 18), (54, 5, 14), (59, 5, 20)): a.r(x, 50 - t, w, t, '#4a2a4e')
    for x, y in ((7, 35), (9, 39), (56, 39), (61, 33), (2, 41)): a.r(x, y, 1, 2, '#ffe0a0')
    for x in (14, 46): a.r(x, 24, 5, 28, '#3b2648'); a.r(x - 2, 24, 9, 2, '#3b2648')
    a.r(0, 21, 64, 3, '#6d4f7c'); a.r(0, 21, 64, 1, '#9a7aa8')
    p, k = PURPLE, '#120b24'                                             # metro on the viaduct
    for x0, w in ((-6, 33), (29, 41)):
        a.r(max(x0, 0), 6, w + min(x0, 0), 15, p['b']); a.r(max(x0, 0) + 1, 6, w + min(x0, 0) - 2, 1, p['l']); a.r(max(x0, 0), 17, w + min(x0, 0), 2, p['l']); a.r(max(x0, 0), 19, w + min(x0, 0), 2, p['d'])
        for q in range(4): a.r(x0 + 7 + q * 8, 9, 6, 6, k); a.r(x0 + 8 + q * 8, 10, 4, 4, '#ffe9a3')
    a.r(27, 8, 2, 12, k)
    a.r(0, 50, 64, 1, '#7a6078'); a.r(0, 51, 64, 13, '#1c1622')
    for x in (2, 18, 34, 50): a.r(x, 61, 9, 1, '#f0c93a')
    x, y, b, k = 5, 32, BLUE, '#0b1230'
    a.chamfer(x, y, 54, 22, b['b'], 2); a.r(x + 2, y, 50, 1, b['l']); a.r(x + 1, y + 1, 52, 1, b['hi'])
    a.r(x + 2, y + 4, 50, 8, k)
    for i in range(6): a.r(x + 11 + i * 7, y + 5, 5, 6, '#ffe9a3'); a.r(x + 11 + i * 7, y + 5, 5, 2, '#fff6d4')
    a.r(x + 1, y + 4, 8, 10, k); a.r(x + 1, y + 5, 7, 8, '#fff6d4')
    a.r(x, y + 14, 54, 2, b['l']); a.r(x, y + 19, 54, 2, b['d']); a.r(x, y + 16, 2, 3, '#ffffff'); a.r(x + 52, y + 16, 2, 3, '#ff5a5a')
    for q in (x + 8, x + 37):
        a.chamfer(q - 1, y + 16, 11, 7, b['dd'], 1); a.chamfer(q, y + 17, 9, 9, '#07080c', 2); a.chamfer(q + 2, y + 19, 5, 5, '#9aa0ac', 1); a.r(q + 4, y + 21, 1, 1, '#07080c')
    return a

def pin():
    a = Art('#3558d0')
    for x, y, w, hh in ((0, 12, 64, 2), (0, 54, 64, 2), (6, 0, 2, 64), (56, 0, 2, 64)): a.r(x, y, w, hh, '#4468e6')
    a.r(0, 43, 64, 8, '#7440b8'); a.r(0, 44, 64, 5, '#9b5de5')             # metro line, the train passing behind the pin
    a.r(20, 60, 24, 2, '#1d3385'); a.r(25, 62, 14, 1, '#1d3385')
    for i, (x, w) in enumerate([(20, 24), (15, 34), (12, 40), (10, 44), (9, 46), (8, 48)]): a.r(x, 3 + i, w, 1, '#ffffff')
    a.r(8, 9, 48, 24, '#ffffff')
    for i in range(27): a.r(8 + i * .86, 33 + i, 48 - i * 1.72, 1, '#ffffff')
    a.r(53, 11, 3, 22, '#c9d6ff')
    for i in range(25): a.r(52 - i * .86, 34 + i, 3, 1, '#c9d6ff')
    mini(a, 11, 12, BLUE, False); mini(a, 33, 12, PURPLE, True)
    return a

def mini(a, x, y, p, metro):
    """A 20 px face for small spaces."""
    k = '#0b1230'
    if not metro: a.r(x + 2, y + 20, 4, 3, k); a.r(x + 14, y + 20, 4, 3, k)
    a.chamfer(x, y, 20, 21, p['b'], 4 if metro else 1)
    if not metro: a.r(x + 4, y + 2, 12, 2, '#ffc53d')
    a.chamfer(x + 2, y + (4 if metro else 5), 16, 8, k, 1); a.r(x + 3, y + (5 if metro else 6), 6, 6, '#ffe9a3'); a.r(x + 11, y + (5 if metro else 6), 6, 6, '#ffe9a3')
    a.r(x, y + 14, 20, 1, p['l']); a.r(x + 2, y + 16, 4, 2, '#ffffff'); a.r(x + 14, y + 16, 4, 2, '#ffffff')
    if metro: a.r(x + 3, y + 21, 2, 2, p['dd']); a.r(x + 15, y + 21, 2, 2, p['dd'])

def interchange():
    a = Art('#15171c')
    for x, y, w, hh in ((0, 10, 64, 2), (0, 54, 64, 2), (6, 0, 2, 64), (56, 0, 2, 64)): a.r(x, y, w, hh, '#252a33')
    for x, d, c, e in ((11, 1, '#3d63e0', '#2a48b0'), (43, -1, '#9b5de5', '#7440b8')):   # two lines meeting at the stop
        a.r(x, 30, 10, 8, e); a.r(x + 1, 30, 8, 8, c)
        for i in range(14): a.r(x + d * i - (1 if d > 0 else 0), 37 + i, 12, 1, e); a.r(x + 1 + d * i, 37 + i, 8, 1, c)
    disc(a, 32, 48, 11.5, '#4ade80'); disc(a, 32, 48, 6.5, '#ffffff')
    for x, p, m in ((4, BLUE, False), (36, PURPLE, True)):
        a.r(x - 1, 8, 26, 27, '#15171c')
        big = Art('#15171c'); mini(big, 0, 0, p, m)
        a.im.paste(big.im.crop((0, 0, 20, 23)).resize((24, 27), Image.NEAREST), (x, 8))
    return a

OUTS = [('1-together', together()), ('2-split', split()), ('3-sunset', sunset()), ('4-pin', pin()), ('5-interchange', interchange())]
def rounded(im, size):
    big = im.resize((1024, 1024), Image.NEAREST); m = Image.new('L', (2048, 2048), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, 2047, 2047), 460, fill=255)
    o = big.resize((size, size), Image.LANCZOS).convert('RGBA'); o.putalpha(m.resize((size, size), Image.LANCZOS)); return o
sheet = Image.new('RGB', (5 * 300 + 40, 470), (38, 40, 46))
for i, (n, a) in enumerate(OUTS):
    a.im.resize((1024, 1024), Image.NEAREST).save(f'{OUT}/{n}.png')
    x = 40 + i * 300
    for size, dx, dy in ((260, 0, 30), (120, 0, 320), (60, 140, 320), (40, 215, 320)):
        o = rounded(a.im, size); sheet.paste(o, (x + dx, dy), o)
sheet.save(f'{OUT}/concepts.png')
