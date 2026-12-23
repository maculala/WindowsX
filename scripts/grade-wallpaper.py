"""Rebuild the two static Glass textures. Pillow and NumPy are build-only."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

root = Path(__file__).resolve().parents[1] / 'shell' / 'desktop'
photo = Image.open(root / 'dawn.jpg').convert('RGB')
pixels = np.asarray(photo, dtype=float)
light = pixels @ np.array([.24, .65, .11])
levels = [0, 20, 45, 80, 120, 166, 205, 244, 255]
colors = np.array([[6,12,22],[16,26,42],[30,46,74],[51,76,116],
                   [74,117,166],[125,168,204],[194,205,220],[255,207,167],[255,237,211]])
sky = np.stack([np.interp(light, levels, row) for row in colors.T],axis=-1)
y,x = np.mgrid[0:photo.height,0:photo.width]
# Cool shadows, keep the warm shore lights and the highlights in the lake.
mix = np.clip((pixels[:,:,0]-pixels[:,:,2]-8)/90,0,1) * np.where(y>560,.94,.46)
final = sky+(pixels-sky)*mix[:,:,None]
rng=np.random.default_rng(42)
stars = (rng.random(light.shape)<.0016) * rng.uniform(0,160,light.shape)
final += (stars*np.clip((135-light)/92,0,1)*np.clip((395-y)/130,0,1))[:,:,None]
final += rng.normal(0,1.05,light.shape)[:,:,None]
im=Image.fromarray(np.uint8(np.clip(final,0,255)))
im.save(root/'night.jpg',quality=93,optimize=True)
im.resize((480,270),Image.Resampling.LANCZOS).filter(ImageFilter.GaussianBlur(7)).save(
    root/'night-glass.jpg',quality=94,optimize=True)
