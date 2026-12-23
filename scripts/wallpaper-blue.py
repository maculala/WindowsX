"""Static glass ribbons. No renderer or Python runtime ships in the image."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

def render(x,y):
    # Deep blue ambient light and distant, defocused contours.
    def glow(a,b,w,h):
        return np.exp(-((x-a)/w)**2-((y-b)/h)**2)[...,None]
    c = np.array([4.,9.,24.])+glow(.13,.75,.47,.36)*[5,43,78]
    c += glow(.77,.26,.45,.58)*[19,45,91]+glow(.62,.95,.46,.39)*[54,27,83]
    def layer(curve,width,near,far,shimmer,alpha,flip=1):
        nonlocal c
        d=(y-curve)*flip
        f=d/width
        a=np.clip(d*850+.5,0,1)*np.exp(-np.maximum(f,0)**2*1.8)
        m=np.clip(f,0,1)[...,None]
        body=(1-m)*near+m*far
        body+=np.exp(-(f[...,None]-.09)**2*110)*np.array(shimmer)*.18
        body+=np.exp(-(f[...,None]-.52)**2*20)*np.array(shimmer)*.13
        k=(alpha*a)[...,None]
        c=c*(1-k)+body*k
        c+=np.exp(-np.abs(d[...,None])*750)*shimmer*.66
        c+=np.exp(-np.abs(d[...,None])*102)*shimmer*.09
    p=x-.58
    a=.49+.32*np.sin(p*5.7-.85)+.32*p
    b=.57-.38*np.sin(p*5.2+.22)-.57*p
    for i in range(5):
        edge=a-i*.037*(1+.65*np.cos(x*7))
        layer(edge,.41,[40,72,177],[14,15,66],[44,85,155],.43,-1)
    for i in range(3):
        layer(b-.11+i*.040,.49,[21,111,205],[8,26,57],[68,146,209],.53)
    for i in range(5):
        curve=.53+.267*np.sin(p*5.35-.54)+p*.53+i*(.016+.025*np.cos(x*8.6))
        layer(curve,.29,[62,109,229],[19,31,104],[83,111,241],.73,-1)
    for i in range(4):
        curve=b+.032+i*.037*(1+.82*np.cos(8*x))
        layer(curve,.32,[25,144,236],[16,34,71],[115,207,247],.78)
    layer(.78-.145*np.cos((x-.26)*5.5)+.22*p,.28,[70,68,177],[14,30,70],[126,119,235],.48)
    c*=.53+.60*glow(.58,.51,.44,.53)
    c+=glow(.61,.43,.12,.12)*[22,27,38]
    return c

root=Path(__file__).resolve().parents[1]/'shell'/'desktop'
w,h=2560,1440
img=Image.new('RGB',(w,h))
rng=np.random.default_rng(11)
for row in range(0,h,48):
    y,x=np.mgrid[row:row+48,0:w]
    pixels=render(x/w,y/h)+rng.normal(0,.63,(48,w,1))
    img.paste(Image.fromarray(np.uint8(np.clip(pixels,0,255))),(0,row))
img.save(root/'blue.jpg',quality=95,subsampling=0,optimize=True)
img.resize((480,270),Image.Resampling.LANCZOS).filter(ImageFilter.GaussianBlur(8)).save(root/'blue-glass.jpg',quality=94)
