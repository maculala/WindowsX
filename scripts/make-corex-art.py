"""Generate the Core X 'Aurora' desktop wallpaper and installer glass layer (1920x1080)."""
from PIL import Image, ImageDraw, ImageFilter
import numpy as np
import random
import os

W, H = 1920, 1080
rng = np.random.default_rng(7)
random.seed(7)

yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
nx = xx / W
ny = yy / H

# Deep navy vertical gradient with a subtle teal floor.
top = np.array([3, 7, 16], dtype=np.float32)
mid = np.array([6, 16, 38], dtype=np.float32)
bot = np.array([8, 26, 58], dtype=np.float32)
t = ny[..., None]
img = np.where(t < 0.55, top + (mid - top) * (t / 0.55), mid + (bot - mid) * ((t - 0.55) / 0.45))

def glow(cx, cy, sx, sy, color, strength):
    d = ((nx - cx) ** 2) / (sx ** 2) + ((ny - cy) ** 2) / (sy ** 2)
    g = np.exp(-d * 2.2) * strength
    return g[..., None] * np.array(color, dtype=np.float32)

img += glow(0.68, 0.50, 0.26, 0.34, (26, 86, 220), 0.85)
img += glow(0.30, 0.70, 0.24, 0.28, (10, 140, 210), 0.45)
img += glow(0.82, 0.26, 0.20, 0.30, (74, 40, 170), 0.35)
img += glow(0.68, 0.55, 0.07, 0.09, (150, 210, 255), 0.75)

# Aurora ribbons: layered sine sheets, softened by gaussian blur.
ribbon = np.zeros((H, W), dtype=np.float32)
for i, (amp, freq, phase, weight, yc) in enumerate([
    (0.055, 2.4, 0.4, 1.00, 0.60),
    (0.040, 3.7, 2.1, 0.75, 0.70),
    (0.035, 5.2, 4.3, 0.55, 0.78),
    (0.030, 1.7, 1.3, 0.65, 0.50),
]):
    curve = yc + amp * np.sin(nx * freq * np.pi + phase) + 0.018 * np.sin(nx * 11.0 + phase * 2.0)
    d = np.abs(ny - curve) / (0.012 + 0.008 * i)
    ribbon += np.exp(-(d ** 2) * 2.0) * weight

ribbon = np.clip(ribbon, 0, 1.4)
rib_img = Image.fromarray((ribbon * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(18))
ribbon = np.asarray(rib_img, dtype=np.float32) / 255.0
mask = np.clip((ny - 0.35) / 0.25, 0.0, 1.0)
ribbon *= mask
img += ribbon[..., None] * np.array([38, 132, 255], dtype=np.float32) * 0.85
img += (ribbon ** 2)[..., None] * np.array([90, 210, 255], dtype=np.float32) * 0.55

# A glowing planet-like limb arc low in the frame.
arc_y = 0.70 + 0.06 * ((nx - 0.60) ** 2) - 0.015 * np.cos((nx - 0.58) * 3.0)
darc = ny - arc_y
inner = np.clip(-darc / 0.16, 0, 1)
img += (inner[..., None] ** 1.6) * np.array([4, 20, 54], dtype=np.float32) * 1.6
rim = np.exp(-((darc / 0.0045) ** 2))
img += rim[..., None] * np.array([140, 205, 255], dtype=np.float32) * 0.85
halo = np.exp(-((darc / 0.035) ** 2)) * (darc > -0.01)
img += halo[..., None] * np.array([30, 110, 230], dtype=np.float32) * 0.55

# Stars: tiny sharp points and a few faint bokeh discs in the upper sky.
stars = np.zeros((H, W, 3), dtype=np.float32)
for _ in range(260):
    x = rng.integers(0, W)
    y = rng.integers(0, int(H * 0.68))
    b = rng.uniform(0.08, 0.7) ** 2 * 230
    r = 0 if rng.random() < 0.85 else 1
    stars[max(0, y - r):y + r + 1, max(0, x - r):x + r + 1] += np.array([b * 0.75, b * 0.88, b], dtype=np.float32)
for _ in range(26):
    x = rng.integers(40, W - 40)
    y = rng.integers(20, int(H * 0.6))
    b = rng.uniform(0.05, 0.16) * 255
    rad = rng.integers(8, 26)
    d = ((xx - x) ** 2 + (yy - y) ** 2) / (rad * rad)
    stars += (np.exp(-d * 2.4) * b)[..., None] * np.array([0.55, 0.75, 1.0], dtype=np.float32)
img += stars * 0.9

# Vignette and fine grain.
r2 = ((nx - 0.5) ** 2) * 1.15 + ((ny - 0.5) ** 2) * 1.45
vig = np.clip(1.0 - 0.58 * r2, 0.32, 1.0)
img *= vig[..., None]
noise = rng.normal(0.0, 2.6, (H, W, 1)).astype(np.float32)
img += noise

# Soft tone: lift shadows a touch, avoid hard clipping.
img = np.clip(img, 0, 255)
img = 255.0 * (img / 255.0) ** 0.92
out = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), 'RGB')

base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
dst = os.path.join(base, 'shell', 'desktop')
out.save(os.path.join(dst, 'summit.jpg'), quality=93, subsampling=1)
out.save(os.path.join(dst, 'glass.jpg'), quality=93, subsampling=1)
print('saved', os.path.join(dst, 'summit.jpg'))
