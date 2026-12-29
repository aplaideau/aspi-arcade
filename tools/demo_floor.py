"""Fond des captures de démonstration : ce que filmerait la caméra du téléphone fixé sur l'aspirateur.
Rendu en perspective (lancer de rayons, numpy) : parquet, tapis, mur, canapé, embout et tube de l'aspirateur,
trace verte/jaune du jeu, pièces d'or posées au sol, cercle du boss et monstre.
Usage : python3 tools/demo_floor.py  ->  ios/App/demo-jeu.jpg, ios/App/demo-decouverte.jpg
"""
import math, os
import numpy as np
from PIL import Image, ImageFilter

W, H = 1206, 2622
F = 1650.0                       # focale (px) : champ vertical d'environ 82°
CAM_H, PITCH = 0.95, math.radians(36)   # hauteur du téléphone, inclinaison vers le sol
WALL_Z = -3.1                    # mur du fond
OUT = os.path.join(os.path.dirname(__file__), '..', 'ios', 'App')
rng = np.random.default_rng(7)

fwd = np.array([0, -math.sin(PITCH), -math.cos(PITCH)])
right = np.array([1.0, 0, 0])
up = np.cross(right, fwd)   # vers le haut de l'image
up = up / np.linalg.norm(up)
cam = np.array([0, CAM_H, 0.0])

def project(p):
    d = np.array(p, float) - cam
    z = d @ fwd
    return (W / 2 + F * (d @ right) / z, H / 2 - F * (d @ up) / z, z)

vv, uu = np.mgrid[0:H, 0:W].astype(np.float32)
dirs = (fwd[None, None, :] * F + (uu - W / 2)[..., None] * right[None, None, :] - (vv - H / 2)[..., None] * up[None, None, :])
dirs = dirs / np.linalg.norm(dirs, axis=2, keepdims=True)
dx, dy, dz = dirs[..., 0], dirs[..., 1], dirs[..., 2]

def hash2(a, b):
    return np.modf(np.sin(a * 127.1 + b * 311.7) * 43758.5453)[0] % 1.0

def noise(x, z, s):
    # bruit lisse (valeur) pour les textures
    xs, zs = x * s, z * s
    xi, zi = np.floor(xs), np.floor(zs); xf, zf = xs - xi, zs - zi
    u, w = xf * xf * (3 - 2 * xf), zf * zf * (3 - 2 * zf)
    a, b, c, d = hash2(xi, zi), hash2(xi + 1, zi), hash2(xi, zi + 1), hash2(xi + 1, zi + 1)
    return a + (b - a) * u + (c - a) * w + (a - b - c + d) * u * w

def box_hit(lo, hi):
    lo, hi = np.array(lo, float), np.array(hi, float)
    t1 = (lo[None, None, :] - cam) / np.where(np.abs(dirs) < 1e-9, 1e-9, dirs)
    t2 = (hi[None, None, :] - cam) / np.where(np.abs(dirs) < 1e-9, 1e-9, dirs)
    tmin = np.minimum(t1, t2).max(axis=2); tmax = np.maximum(t1, t2).min(axis=2)
    hit = (tmax >= tmin) & (tmax > 0)
    t = np.where(hit, tmin, np.inf)
    # normale : axe de la face d'entrée
    p = cam + t[..., None] * dirs
    eps = 1e-3
    nx = (np.abs(p[..., 0] - lo[0]) < eps) | (np.abs(p[..., 0] - hi[0]) < eps)
    ny = (np.abs(p[..., 1] - hi[1]) < eps)
    return t, p, nx, ny

def render(kind):
    img = np.zeros((H, W, 3), np.float32)
    depth = np.full((H, W), np.inf, np.float32)
    # --- sol ---
    tf = np.where(dy < -1e-6, CAM_H / -dy, np.inf)
    fx, fz = cam[0] + tf * dx, cam[2] + tf * dz
    floor = np.isfinite(tf) & (fz > WALL_Z)
    # parquet : lames de 14 cm dans le sens de la profondeur, longueurs décalées
    col_i = np.floor(fx / 0.14)
    off = hash2(col_i, 3.0) * 1.2
    row_i = np.floor((fz + off) / 1.2)
    tone = hash2(col_i, row_i)
    base = np.stack([150 + 40 * tone, 103 + 30 * tone, 62 + 20 * tone], -1)
    grain = (0.97 + 0.03 * np.sin((fz + off) * 420 + noise(fx * 9, fz * 2, 12) * 20) - 0.08 * noise(fx * 12, fz * 2, 3))[..., None]
    gx = np.abs(((fx / 0.14) % 1) - 0.5) > 0.47
    gz = np.abs((((fz + off) / 1.2) % 1) - 0.5) > 0.495
    wood = base * grain * (1 - 0.45 * (gx | gz))[..., None]
    # tapis
    rug = (fx > -1.25) & (fx < 0.75) & (fz > -2.7) & (fz < -1.45)
    wool = 0.85 + 0.15 * noise(fx, fz, 90)[..., None]
    rugc = np.array([92, 104, 122]) * wool
    border = rug & ((fx < -1.17) | (fx > 0.67) | (fz < -2.62) | (fz > -1.53))
    floorc = np.where(rug[..., None], np.where(border[..., None], np.array([200, 190, 170]) * wool, rugc), wood)
    # lumière : plus clair vers la fenêtre (à droite), ombre douce le long du mur
    light = 0.78 + 0.22 * np.clip((fx + 2) / 4, 0, 1) - 0.18 * np.clip((fz - WALL_Z) < 0.4, 0, 1) * (1 - (fz - WALL_Z) / 0.4)
    img[floor] = (floorc * light[..., None])[floor]; depth[floor] = tf[floor]
    # --- mur et plinthe ---
    tw = np.where(dz < -1e-6, (WALL_Z - cam[2]) / dz, np.inf)
    wy = cam[1] + tw * dy; wx = cam[0] + tw * dx
    wall = np.isfinite(tw) & (wy >= 0) & (tw < depth)
    wallc = np.where((wy < 0.09)[..., None], np.array([236, 232, 224]), np.array([214, 204, 186]) * (0.92 + 0.08 * noise(wx, wy, 3)[..., None]))
    img[wall] = wallc[wall] * (0.85 + 0.15 * np.clip(wx[wall][..., None] / 3 + 0.5, 0, 1)); depth[wall] = tw[wall]
    # --- canapé contre le mur, à gauche ---
    for lo, hi, c in [((-2.4, 0, -3.1), (-0.9, 0.42, -2.25), (88, 96, 104)), ((-2.4, 0, -3.1), (-0.9, 0.85, -2.85), (80, 88, 96)),
                      ((-2.4, 0, -3.1), (-2.2, 0.6, -2.25), (74, 82, 90)), ((-1.1, 0, -3.1), (-0.9, 0.6, -2.25), (74, 82, 90))]:
        t, p, nx, ny = box_hit(lo, hi)
        m = t < depth
        shade = np.where(ny, 1.08, np.where(nx, 0.78, 0.92))
        fab = 0.9 + 0.1 * noise(p[..., 0], p[..., 1] + p[..., 2], 40)
        img[m] = (np.array(c) * (shade * fab)[..., None])[m]; depth[m] = t[m]
    # table basse sur le tapis (plateau + pieds)
    for lo, hi, c in [((-0.75, 0.36, -2.45), (0.15, 0.40, -1.85), (196, 170, 128))] + \
                     [((x, 0, z), (x + 0.04, 0.36, z + 0.04), (60, 50, 40)) for x in (-0.72, 0.08) for z in (-2.42, -1.92)]:
        t, p, nx, ny = box_hit(lo, hi)
        m = t < depth
        shade = np.where(ny, 1.1, np.where(nx, 0.75, 0.9))
        img[m] = (np.array(c) * shade[..., None])[m]; depth[m] = t[m]

    # --- jeu : cases de 5 cm vertes et jaunes ---
    ix, iz = np.floor(fx / 0.05), np.floor(fz / 0.05)
    cx, cz = (ix + 0.5) * 0.05, (iz + 0.5) * 0.05
    def band(x0, x1, z0, z1): return (cx >= x0) & (cx < x1) & (cz >= z0) & (cz < z1)
    green = band(-0.35, 0.2, -2.05, -0.3) | band(0.2, 0.65, -1.35, -0.55) | band(-0.9, -0.35, -1.45, -0.7)
    yellow = (band(-0.4, -0.35, -2.05, -0.55) | band(0.2, 0.25, -2.05, -1.35) | band(0.65, 0.7, -1.35, -0.55) | band(0.2, 0.65, -1.5, -1.35)) & ~green
    if kind == 'jeu':   # le cercle du boss est déjà vert à 45 %
        green |= ((cx - 0.62) ** 2 + (cz + 2.1) ** 2 < 0.45 ** 2) & (cz > -2.2)
    on = floor & (tf <= depth + 1e-4)
    edge = (np.abs((fx / 0.05) % 1 - 0.5) > 0.44) | (np.abs((fz / 0.05) % 1 - 0.5) > 0.44)
    for m, c, a in [(green & on, np.array([61, 240, 176]), 0.42), (yellow & on, np.array([255, 207, 51]), 0.42)]:
        aa = np.where(edge, a * 0.55, a)[m][..., None]
        img[m] = img[m] * (1 - aa) + c * aa

    # --- pièces d'or posées à plat, avec ombre et anneau doré ---
    def disc(x0, z0, r, y, color, alpha=1.0, ring=None, dash=False):
        t = np.where(dy < -1e-6, (cam[1] - y) / -dy, np.inf)
        px, pz = cam[0] + t * dx, cam[2] + t * dz
        d = np.sqrt((px - x0) ** 2 + (pz - z0) ** 2)
        m = (t < depth) & ((d < r) if ring is None else (np.abs(d - r) < ring))
        if dash: m &= (np.floor((np.arctan2(pz - z0, px - x0) + math.pi) / (2 * math.pi) * 24) % 2 == 0)
        if callable(color): c = color(d / r)
        else: c = np.broadcast_to(np.array(color, float), img.shape)
        img[m] = img[m] * (1 - alpha) + c[m] * alpha
        return m
    coins = [(-0.1, -1.6), (-0.62, -2.15), (0.55, -1.15), (-0.55, -1.15)] if kind == 'jeu' else [(0.35, -1.7), (-0.6, -2.1), (0.55, -1.1), (-0.65, -1.05), (0.05, -2.5)]
    for (x0, z0) in coins:
        disc(x0 + 0.01, z0 + 0.012, 0.075, 0.001, (0, 0, 0), 0.35)
        disc(x0, z0, 0.1, 0.002, (255, 207, 51), 0.85, ring=0.006, dash=True)
        face = lambda q: np.where((np.abs(q - 0.7) < 0.08)[..., None], np.array([217, 140, 13]), np.array([255, 207, 51]) * (1.05 - 0.2 * q)[..., None])
        disc(x0, z0 - 0.006, 0.06, 0.012, (200, 120, 10))           # tranche
        disc(x0, z0, 0.06, 0.024, face)
    if kind == 'jeu':
        disc(0.62, -2.1, 0.45, 0.003, (255, 64, 88), 0.18)
        disc(0.62, -2.1, 0.45, 0.004, (255, 64, 88), 0.95, ring=0.012, dash=True)

    # --- embout de l'aspirateur et tube, en bas de l'image ---
    nz0, nz1, nw = -0.66, -0.58, 0.13
    t, p, nx, ny = box_hit((-nw, 0, nz0), (nw, 0.055, nz1))
    m = t < depth
    body = np.where(ny, 1.0, 0.7)[..., None] * np.array([58, 60, 66])
    stripe = m & ny & (np.abs(p[..., 2] - (nz0 + 0.012)) < 0.006)
    img[m] = body[m]; img[stripe] = np.array([220, 40, 50]); depth[m] = t[m]
    t, p, nx, ny = box_hit((-0.035, 0.05, -0.64), (0.035, 0.09, -0.6))     # rotule
    m = t < depth; img[m] = np.array([40, 42, 46]); depth[m] = t[m]
    # tube : de la rotule vers le téléphone (qui est fixé dessus), il sort par le bas de l'image
    a, b = np.array([0, 0.09, -0.62]), np.array([0.0, 0.84, 0.02])   # le tube passe sous le téléphone
    for k in range(600):
        q = a + (b - a) * k / 599
        u, v, zc = project(q)
        if zc <= 0.05: continue
        rad = F * 0.017 / zc
        if v - rad > H: continue
        y0, y1 = int(max(0, v - rad)), int(min(H, v + rad))
        x0, x1 = int(max(0, u - rad)), int(min(W, u + rad))
        if y0 >= y1 or x0 >= x1: continue
        yy, xx = np.mgrid[y0:y1, x0:x1]
        r = np.sqrt((xx - u) ** 2 + (yy - v) ** 2) / rad
        mm = r < 1
        sh = (0.55 + 0.6 * (1 - np.abs(xx - u + rad * 0.3) / rad)).clip(0.4, 1.15)
        c = np.array([150, 155, 165])[None, None, :] * sh[..., None]
        sub = img[y0:y1, x0:x1]; sub[mm] = c[mm]
    # --- monstre au-dessus du cercle du boss ---
    if kind == 'jeu':
        rows = ["..#..##..##..#..", ".##.########.##.", "..############..", ".##############.", "###oo######oo###", "##oooo####oooo##", "##ookk####kkoo##", "###okk####kko###",
                ".##############.", "###kkkkkkkkkk###", ".##kwkkwwkkwk##.", ".###kkkkkkkk###.", "..############..", ".##.##.##.##.##.", ".#...#..#..#..#."]
        u, v, zc = project((0.62, 0.36, -2.1)); s = F * 0.6 / zc / 16
        pal = {'#': (255, 64, 88), 'o': (243, 240, 230), 'k': (20, 5, 10), 'w': (243, 240, 230)}
        for j, row in enumerate(rows):
            for i, ch in enumerate(row):
                if ch == '.': continue
                x0, y0 = int(u + (i - 8) * s), int(v + (j - 7.5) * s)
                img[max(0, y0):max(0, int(y0 + s + 1)), max(0, x0):max(0, int(x0 + s + 1))] = pal[ch]
    # --- rendu caméra : flou léger, grain, vignette ---
    img = np.clip(img, 0, 255)
    yy, xx = np.mgrid[0:H, 0:W]
    vig = 1 - 0.35 * (((xx - W / 2) / W) ** 2 + ((yy - H / 2) / H) ** 2) * 2
    img = img * vig[..., None] + rng.normal(0, 3.0, img.shape)
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.1))
    path = os.path.join(OUT, f'demo-{kind}.jpg'); im.save(path, quality=80)
    print(path, os.path.getsize(path) // 1024, 'Ko')

for k in ('jeu', 'decouverte'):
    render(k)
