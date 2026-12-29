# /// script
# dependencies = ["numpy", "scipy", "pillow"]
# ///
"""Grows the blood around the popup. Run with `uv run scripts/make-art.py`; writes assets/art/*.png.

Everything is a height field: shapes become heights, heights become normals, and one light from the
top left turns them into wet or dried blood. Sizes are in points and drawn at 2x. They must match the
constants in app.blood and view/popup.blood.
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import distance_transform_edt, gaussian_filter
from scipy.spatial import cKDTree

S = 2
PANEL_W, PANEL_H = 960, 540
LEFT, TOP, RIGHT, BOTTOM = 40, 36, 40, 64
WIN_W, WIN_H = PANEL_W + LEFT + RIGHT, PANEL_H + TOP + BOTTOM
RADIUS = 18
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "art")
rng = np.random.default_rng(1307)


def noise(h, w, size):
    """Smooth noise about 0 with a standard deviation of 1, its features `size` pixels wide."""
    k = max(1, int(size / 4))
    small = rng.standard_normal((h // k + 9, w // k + 9))
    small = gaussian_filter(small, size / k / 2)
    small = (small - small.mean()) / (small.std() + 1e-9)
    big = np.asarray(Image.fromarray(small.astype(np.float32)).resize((small.shape[1] * k, small.shape[0] * k), Image.BICUBIC))
    return big[2 * k:2 * k + h, 2 * k:2 * k + w]


def grid(h, w):
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    return x / S, y / S


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def box(x, y, x0, y0, x1, y1, r):
    """Signed distance to a rounded box, negative inside."""
    cx, cy, hw, hh = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    qx, qy = np.abs(x - cx) - hw + r, np.abs(y - cy) - hh + r
    return np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r


def union(a, b, k):
    """Joins two shapes as liquid does, with a neck of about `k` points."""
    t = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - t) + a * t - k * t * (1 - t)


def drip(d, x, y, x0, y0, length, r, k=5):
    """Hangs a drop of radius `r` on a thinning thread below (x0, y0)."""
    t = np.clip((y - y0) / length, 0, 1)
    thread = np.abs(x - x0 - 0.5 * np.sin(t * 5 + x0)) - (r * 0.95 * (1 - t) ** 1.6 + r * 0.34)
    thread = np.maximum(thread, np.maximum(y0 - 2 - y, y - y0 - length))
    bead = np.hypot(x - x0 - 0.5 * np.sin(5 + x0), (y - y0 - length) * np.where(y < y0 + length, 0.62, 1.0)) - r
    return union(union(d, thread, k), bead, 3)


def cracks(h, w, cell):
    """0 on the cracks of dried blood, 1 between them."""
    n = int(h * w / (cell * S) ** 2) + 4
    pts = rng.random((n, 2)) * [h, w]
    yy, xx = np.mgrid[0:h, 0:w]
    q = np.stack([yy + 3 * S * noise(h, w, 16 * S), xx + 3 * S * noise(h, w, 16 * S)], -1).reshape(-1, 2)
    d, _ = cKDTree(pts).query(q, k=2, workers=-1)
    return smooth(0.3, 1.5, ((d[:, 1] - d[:, 0]) / S).reshape(h, w))


def blood(d, thick, dry):
    """Paints the shape `d`. `thick` is how far in from the edge it keeps rising, `dry` is 0 wet to 1 crusted."""
    h, w = d.shape
    inside = np.clip(-d / thick, 0, 1)
    height = np.sqrt(np.clip(1 - (1 - inside) ** 2, 0, 1)) * thick
    fine = noise(h, w, 3 * S) * 0.22 + noise(h, w, 9 * S) * 0.35
    crack = cracks(h, w, 7)
    height = height * (1 + 0.10 * noise(h, w, 24 * S)) + fine * dry * inside
    height = height - (1 - crack) * dry * 1.5 * inside
    height = gaussian_filter(height, 0.55 * S)
    gy, gx = np.gradient(height, 1 / S)
    nz = 1 / np.sqrt(1 + gx**2 + gy**2)
    nx, ny = -gx * nz, -gy * nz

    lx, ly, lz = -0.45, -0.62, 0.64
    diffuse = np.clip(nx * lx + ny * ly + nz * lz, 0, 1)
    hx, hy, hz = lx, ly, lz + 1
    hn = np.sqrt(hx * hx + hy * hy + hz * hz)
    half = np.clip((nx * hx + ny * hy + nz * hz) / hn, 0, 1)
    shine = half**70 * (1 - 0.85 * dry) * 1.15 + half**16 * 0.16 * (1 - 0.4 * dry)
    # Light that entered the drop and leaves on the far side.
    glow = np.clip(-(nx * lx + ny * ly), 0, 1) ** 1.5 * (1 - 0.7 * dry)

    deep, mid, lit = np.array([0.045, 0.0, 0.006]), np.array([0.40, 0.0, 0.028]), np.array([0.82, 0.02, 0.085])
    k = (0.18 + 0.82 * diffuse)[..., None]
    rgb = deep * (1 - k) + mid * k
    rgb = rgb + (lit - mid) * (np.clip(diffuse - 0.55, 0, 1) * 1.7 * (1 - 0.55 * dry))[..., None]
    rgb = rgb * (1 - 0.35 * dry * (1 - crack))[..., None]
    rust = np.array([0.17, 0.008, 0.014])
    rgb = rgb * (1 - 0.35 * dry[..., None]) + rust * (0.35 * dry * k[..., 0])[..., None]
    rgb = rgb + lit * (glow * 0.5)[..., None] + np.array([1.0, 0.80, 0.80]) * shine[..., None]
    alpha = smooth(0.35, -0.55, d) * (0.94 - 0.10 * (1 - inside))
    return np.clip(rgb, 0, 1), alpha


def over(top, base):
    (c1, a1), (c0, a0) = top, base
    a = a1 + a0 * (1 - a1)
    c = (c1 * a1[..., None] + c0 * (a0 * (1 - a1))[..., None]) / np.maximum(a, 1e-6)[..., None]
    return c, a


def shadow(alpha, blur, strength, dy=1.5):
    a = gaussian_filter(np.roll(alpha, int(dy * S), 0), blur * S) * strength
    return np.zeros(alpha.shape + (3,)) + [0.03, 0, 0.004], np.clip(a, 0, 1)


def shard(img, x, y, bx, by, angle, length, width, tone):
    """A crystal of clotted blood that grows from (bx, by): a long gem with three facets and a cut tip."""
    ca, sa = np.cos(angle), np.sin(angle)
    u = (x - bx) * ca + (y - by) * sa
    v = -(x - bx) * sa + (y - by) * ca
    tip = 0.70 * length
    half = np.where(u < tip, width * (0.72 + 0.28 * u / tip), width * (length - u) / (length - tip))
    edge = np.minimum(half - np.abs(v), np.minimum(u, length - u))
    a = smooth(-0.35, 0.35, edge)
    if a.max() <= 0:
        return img
    ridge = width * 0.30 * np.where(u < tip, 1, (length - u) / (length - tip))
    # Facets face away from their side of the axis; the light picks the brightest.
    side = np.where(v < -ridge, 0, np.where(v > ridge, 2, 1))
    na = np.array([angle - np.pi / 2, angle, angle + np.pi / 2])
    lit = np.clip(0.5 + 0.5 * (np.cos(na) * -0.59 + np.sin(na) * -0.81), 0, 1)
    lit[1] = 0.62
    shade = lit[side] * (0.62 + 0.38 * np.clip(u / length, 0, 1)) * tone
    # Flaws inside the crystal.
    shade = shade * (0.90 + 0.10 * np.sin(u * 0.9 + v * 0.7 + bx)) + 0.05 * np.sin(u * 0.31 - v * 1.7 + by)
    c = np.array([0.05, 0.0, 0.01]) + np.array([0.86, 0.05, 0.115]) * np.clip(shade, 0, 1.2)[..., None] ** 1.25
    glint = np.exp(-((np.abs(v) - ridge) ** 2) / 0.10) * (0.25 + 0.75 * np.clip(u / length, 0, 1)) * (v < 0) * 0.75
    rim = np.exp(-(edge**2) / 0.12) * 0.35
    c = c + np.array([1, 0.62, 0.64]) * (glint + rim * (lit[side] > 0.4))[..., None]
    return over((np.clip(c, 0, 1), a * 0.93), img)


def growth(img, x, y, at, along, out, reach, count, size):
    """Crystals that broke through the crust around `at`: tallest there, shorter up to `reach` points away.

    `along` lists the directions the crust runs in, `out` is the way they point.
    """
    plan = []
    for _ in range(count):
        ax, ay = along[rng.integers(len(along))]
        s = rng.random() ** 1.3
        bx, by = at[0] + ax * s * reach, at[1] + ay * s * reach
        length = size * (1 - 0.62 * s) * rng.uniform(0.62, 1.12)
        if length < 11:
            continue
        lean = np.arctan2(np.sin(out) + 0.55 * s * ay, np.cos(out) + 0.55 * s * ax)
        plan.append((length, bx, by, lean + rng.normal(0, 0.24)))
    # Small ones stand in front, as if the big ones had pushed up behind them.
    for length, bx, by, angle in sorted(plan, reverse=True):
        img = shard(img, x, y, bx - 5 * np.cos(angle), by - 5 * np.sin(angle), angle, length + 5,
                    np.clip(length * rng.uniform(0.17, 0.26), 2.2, 9), rng.uniform(0.8, 1.2))
    return img


def droplets(d, x, y, spots):
    for sx, sy, r in spots:
        d = np.minimum(d, np.hypot(x - sx, (y - sy) * rng.uniform(0.85, 1.0)) - r)
    return d


def save(name, img):
    rgb, a = img
    data = np.concatenate([rgb ** (1 / 1.0), np.clip(a, 0, 1)[..., None]], -1)
    os.makedirs(OUT, exist_ok=True)
    Image.fromarray((np.clip(data, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(os.path.join(OUT, name + ".png"), optimize=True)
    print(name, data.shape[1], data.shape[0])


# How much blood each level shows: the crust's weight, drips from the top, drips down each side,
# spots, and drips below with their length.
LEVELS = {1: (0.40, 3, 0, 5, 5, 0.45), 2: (0.68, 9, 2, 18, 13, 0.75), 3: (1.0, 17, 5, 42, 26, 1.0)}


def frame(level):
    global rng
    rng = np.random.default_rng(1307)
    weight, tops, sides, dots, _, _ = LEVELS[level]
    h, w = WIN_H * S, WIN_W * S
    x, y = grid(h, w)
    x0, y0, x1, y1 = LEFT, TOP, LEFT + PANEL_W, TOP + PANEL_H
    edge = box(x, y, x0, y0, x1, y1, RADIUS)
    # The crust sits on the edge and swells and thins along it. It leans outward, off the content.
    swell = 3.4 + 1.9 * noise(h, w, 70 * S) + 1.0 * noise(h, w, 22 * S)
    corner = np.minimum.reduce([np.hypot(x - cx, y - cy) for cx in (x0, x1) for cy in (y0, y1)])
    swell = (np.clip(swell, 1.5, 9) + 5.0 * smooth(90, 0, corner)) * weight
    d = np.abs(edge - swell * 0.42) - swell

    for px in np.sort(rng.uniform(x0 + 90, x1 - 90, tops)):
        d = drip(d, x, y, px, y0 + 1, rng.uniform(4, 13) * (0.5 + weight / 2), rng.uniform(1.2, 2.2), 4)
    for side in (x0, x1):
        for _ in range(sides):
            d = drip(d, x, y, side + rng.uniform(-3, 3), rng.uniform(y0 + 40, y1 - 90), rng.uniform(20, 60), rng.uniform(2.0, 3.4) * (0.4 + 0.6 * weight), 6)
    spots = [(rng.choice([x0, x1]) + rng.normal(0, 14), rng.uniform(y0, y1), rng.uniform(0.6, 1.7)) for _ in range(dots // 2)]
    spots += [(rng.uniform(x0, x1), rng.choice([y0, y1]) + rng.normal(0, 11), rng.uniform(0.6, 1.5)) for _ in range(dots // 2)]
    d = droplets(d, x, y, [(a, b, r) for a, b, r in spots if not (x0 + 6 < a < x1 - 6 and y0 + 6 < b < y1 - 6)])

    dry = np.clip(0.52 + 0.42 * noise(h, w, 90 * S), 0, 1) * (0.35 + 0.65 * weight)
    img = blood(d, 5.0 * (0.5 + weight / 2), dry)
    img = over(img, shadow(img[1], 4, 0.55))

    q = np.pi / 4
    left, right, up, down = (-1, 0), (1, 0), (0, -1), (0, 1)
    # Where crystals grow: place, the crust's directions, the way they point, reach, count, size, first level.
    beds = [
        ((x1 - 5, y1 - 4), [left, left, up], q, 86, 19, 42, 1),
        ((x0 + 5, y0 + 5), [right, right, down], -3 * q, 74, 17, 36, 1),
        ((x1 - 5, y0 + 5), [left, down], -q, 46, 9, 25, 2),
        ((x0 + 5, y1 - 5), [right, up], 3 * q, 52, 10, 28, 2),
        ((x0 + 610, y0 + 1), [left, right], -2 * q, 40, 9, 21, 3),
        ((x1 - 1, y0 + 236), [up, down], 0.0, 34, 7, 20, 3),
        ((x0 + 1, y0 + 300), [up, down], 4 * q, 40, 8, 21, 3),
    ]
    near = []
    for at, along, out, reach, count, size, first in beds:
        if level >= first:
            fit = 0.45 + 0.55 * weight
            img = growth(img, x, y, at, along, out, reach * fit, int(count * fit), size * (0.6 + 0.4 * weight))
            near.append(np.hypot(x - at[0], y - at[1]) - reach * fit - 5)
    # Blood that ran over the roots of the crystals.
    roots = np.abs(edge) - np.clip(2.6 + 1.6 * noise(h, w, 14 * S), 0.4, 6) * (0.4 + 0.6 * weight)
    roots = np.maximum(roots, np.minimum.reduce(near) / 6)
    save(f"frame{level}", over(blood(roots, 3.4, dry * 0.35), img))


def drips(level):
    """What hangs below the panel. It is a picture of its own because it runs down when the popup opens."""
    global rng
    rng = np.random.default_rng(77)
    _, _, _, dots, count, reach = LEVELS[level]
    h, w = BOTTOM * S, WIN_W * S
    x, y = grid(h, w)
    d = np.full((h, w), 1e3, np.float32)
    for px in np.sort(rng.uniform(LEFT + 30, LEFT + PANEL_W - 30, count)):
        long = rng.random() < 0.42
        d = drip(d, x, y, px, -3, (rng.uniform(24, 50) if long else rng.uniform(6, 17)) * reach, rng.uniform(1.7, 3.0) if long else rng.uniform(1.4, 2.5))
    d = droplets(d, x, y, [(rng.uniform(8, WIN_W - 8), rng.uniform(16, 56), rng.uniform(0.6, 1.9)) for _ in range(dots // 2)])
    img = blood(d, 5.0, np.zeros((h, w)))
    save(f"drips{level}", over(img, shadow(img[1], 4, 0.5)))


def vein(name, length, across, vertical, weight):
    """A separator: a clotted thread with beads, `across` points wide in all."""
    h, w = (length * S, across * S) if vertical else (across * S, length * S)
    x, y = grid(h, w)
    along, off = (y, x) if vertical else (x, y)
    n = max(h, w)
    wander, swell = noise(9, n, 46 * S)[4], noise(9, n, 13 * S)[4]
    if vertical:
        wander, swell = wander[:, None], swell[:, None]
    d = np.abs(off - across / 2 - 0.9 * wander) - np.clip(0.85 + 0.5 * swell, 0.35, 2.4) * (0.5 + weight / 2)
    for p in rng.uniform(10, length - 10, int(length / 42 * weight)):
        r = rng.uniform(1.3, 3.0) * (0.5 + weight / 2)
        bead = np.hypot((along - p) * 0.72, off - across / 2) - r
        d = union(d, bead, 3)
        if not vertical and rng.random() < 0.65:
            d = drip(d, x, y, p, across / 2 + 1, rng.uniform(3, across / 2 - 4), rng.uniform(0.9, 1.5), 3)
        elif vertical:
            d = drip(d, x, y, across / 2, p, rng.uniform(8, 26), rng.uniform(1.4, 2.3), 3)
    dry = np.clip(0.45 + 0.4 * noise(h, w, 40 * S), 0, 1)
    img = blood(d, 2.4, dry)
    save(name, over(img, shadow(img[1], 1.6, 0.5, 0.8)))


def smear(name, wide, tall, hollow=False):
    """The selected row: a pool of blood with a ragged rim. A hollow one only rings its cell."""
    h, w = tall * S, wide * S
    x, y = grid(h, w)
    rough = 0.85 * noise(h, w, 38 * S) + 0.22 * noise(h, w, 9 * S)
    d = box(x, y, 2.2, 2.2, wide - 2.2, tall - 2.2, 10) + np.clip(rough, -1.6, 1.6)
    dry = np.clip(0.30 + 0.35 * noise(h, w, 60 * S), 0, 1)
    if hollow:
        rgb, a = blood(np.maximum(d, -d - 3.4 - 0.8 * noise(h, w, 20 * S)), 2.2, dry)
        fill = np.zeros((h, w, 3)) + [0.45, 0.0, 0.035], smooth(0.3, -0.5, d) * 0.45
        save(name, over((rgb, a), fill))
        return
    rgb, a = blood(d, 2.4, dry * 0.35)
    # Text lies on the pool, so its middle is flat and quiet and only the rim shines.
    flat = smooth(-1.4, -4.2, d)[..., None]
    sheen = 0.34 + 0.12 * (1 - y / tall) + 0.022 * noise(h, w, 50 * S)
    calm = sheen[..., None] * np.array([1.05, 0.0, 0.08])
    save(name, (rgb * (1 - flat) + calm * flat, a * (0.96 - 0.16 * flat[..., 0])))


def portal():
    """What lies behind the content: a dark throat with blood turning around its rim."""
    h, w = PANEL_H * S, PANEL_W * S
    x, y = grid(h, w)
    u, v = (x - PANEL_W / 2) / (PANEL_W / 2), (y - PANEL_H / 2) / (PANEL_H / 2)
    r = (np.abs(u) ** 3.2 + np.abs(v) ** 3.2) ** (1 / 3.2)
    a = np.arctan2(v, u)
    warp = 0.30 * noise(h, w, 170 * S) + 0.10 * noise(h, w, 45 * S)
    # Rings that lean as they turn, so the whole throat seems to pull inward.
    turn = r * 26 + a * 2 + warp * 5
    rings = (0.5 + 0.5 * np.sin(turn)) ** 2.2
    fibre = (0.5 + 0.5 * np.sin(turn * 3.1 + 1.6 * noise(h, w, 26 * S))) ** 4
    rim = smooth(0.46, 1.03, r + 0.03 * warp) ** 1.35
    c = np.array([0.020, 0.0, 0.003]) + np.array([0.40, 0.0, 0.028]) * (rim * (0.30 + 0.70 * rings))[..., None]
    c = c + np.array([0.22, 0.0, 0.020]) * (fibre * rim * 0.55)[..., None]
    alpha = 0.72 * rim * (0.62 + 0.38 * rings)
    save("portal", (np.clip(c, 0, 1), np.clip(alpha, 0, 0.86) * smooth(0.5, -0.5, box(x, y, 0, 0, PANEL_W, PANEL_H, RADIUS))))


def splat(n):
    """Blood that hit a wall: a pool with arms thrown out of it, a bead at the end of most."""
    global rng
    rng = np.random.default_rng(4100 + n)
    h = w = 260 * S
    x, y = grid(h, w)
    cx, cy = 130, 130
    # A pool of a few that ran together, longer one way than the other.
    lean, wild = rng.uniform(0, np.pi), 1.5 * noise(h, w, 14 * S) + 2.5 * noise(h, w, 34 * S)
    d = np.hypot(x - cx, y - cy) - 25
    for _ in range(9):
        a, far = rng.uniform(0, 2 * np.pi), rng.uniform(16, 38)
        ox, oy = np.cos(a) * far, np.sin(a) * far * 0.55
        bx, by = cx + ox * np.cos(lean) - oy * np.sin(lean), cy + ox * np.sin(lean) + oy * np.cos(lean)
        d = union(d, np.hypot(x - bx, y - by) - rng.uniform(8, 19), 11)
    d = d - wild
    for i in range(15):
        a = rng.uniform(0, 2 * np.pi)
        reach = 44 + 74 * rng.random() ** 1.5
        u = (x - cx) * np.cos(a) + (y - cy) * np.sin(a)
        v = -(x - cx) * np.sin(a) + (y - cy) * np.cos(a)
        t = np.clip(u / reach, 0, 1)
        bend = rng.uniform(-5, 5) * t**2
        arm = np.abs(v - bend) - (rng.uniform(7, 15) * (1 - t) ** 1.9 + rng.uniform(0.5, 1.5) * (1 - 0.5 * t))
        d = union(d, np.maximum(arm, np.maximum(-u, u - reach)), 8)
        if rng.random() < 0.6:
            d = union(d, np.hypot((u - reach) * 0.7, v - bend) - rng.uniform(1.6, 5.2), 3)
        # What tore off the end of the arm, smaller the farther it got.
        far = reach
        for _ in range(rng.integers(0, 4)):
            far += rng.uniform(6, 13)
            if far < 124:
                d = np.minimum(d, np.hypot((u - far) * rng.uniform(0.45, 0.8), v - bend) - rng.uniform(0.7, 2.8))
    for _ in range(26):
        a, far = rng.uniform(0, 2 * np.pi), rng.uniform(48, 122)
        d = np.minimum(d, np.hypot(x - cx - np.cos(a) * far, y - cy - np.sin(a) * far) - rng.uniform(0.5, 2.0))
    rgb, a = blood(d, 8, np.zeros((h, w)))
    save(f"splat{n}", over((rgb, a), shadow(a, 3, 0.4)))


def drop():
    """A flying drop, its head to the right."""
    h, w = 16 * S, 34 * S
    x, y = grid(h, w)
    t = np.clip((x - 9) / 15, 0, 1)
    tail = np.maximum(np.abs(y - 8) - 4.4 * t**1.3 - 0.2, np.maximum(9 - x, x - 24))
    save("drop", blood(union(tail, np.hypot(x - 24, y - 8) - 5.2, 3), 4, np.zeros((h, w))))


def run():
    """A drip that runs down out of a splat."""
    h, w = 110 * S, 16 * S
    x, y = grid(h, w)
    save("run", blood(drip(np.full((h, w), 99.0), x, y, 8, 0, 98, 4.0), 3.4, np.zeros((h, w))))


if __name__ == "__main__":
    want = sys.argv[1:]
    parts = {
        **{f"frame{n}": lambda n=n: frame(n) for n in LEVELS},
        **{f"drips{n}": lambda n=n: drips(n) for n in LEVELS},
        **{f"rule_h{n}": lambda n=n: vein(f"rule_h{n}", PANEL_W, 24, False, LEVELS[n][0]) for n in LEVELS},
        **{f"rule_v{n}": lambda n=n: vein(f"rule_v{n}", 446, 14, True, LEVELS[n][0]) for n in LEVELS},
        "row": lambda: smear("row", 799, 49),
        "side": lambda: smear("side", 160, 31),
        "cell": lambda: smear("cell", 195, 126, True),
        "portal": portal,
        **{f"splat{n}": lambda n=n: splat(n) for n in (1, 2, 3)},
        "drop": drop,
        "run": run,
    }
    for name, make in parts.items():
        if not want or name in want:
            make()
