"""Regenerate the two embedded backdrops from the supplied 736x414 reference.
Development only. Pillow and NumPy are not installed on the guest.
"""
from pathlib import Path
import sys
import numpy as np
from PIL import Image, ImageFilter

def restore(src):
    assert src.size==(736,414)
    a=np.asarray(src.convert("RGB"),float).copy()
    y,x=np.mgrid[:414,:736]
    rng=np.random.default_rng(20261219)
    def blend(x0,x1,y0,y1,data,feather=5):
        edge=np.minimum(np.minimum(x-x0,x1-x),np.minimum(y-y0,y1-y))
        mask=np.clip(edge/feather,0,1)[:,:,None]
        a[:]+=mask*(data-a)
    noise=rng.normal(0,1.3,(414,736,1))
    for start in [14,286,558]:
        t=np.clip((y-10)/37,0,1)[:,:,None]
        sky=a[8:13].mean(axis=0)*(1-t)+a[45:50].mean(axis=0)*t
        blend(start,start+164,9,47,sky+noise)
    t=np.clip((y-282)/105,0,1)[:,:,None]
    lake=a[279:285].mean(axis=0)*(1-t)+a[384:390].mean(axis=0)*t
    blend(110,414,279,389,lake+noise*1.35,8)
    # Reconstruct the two banks behind the desktop windows from adjacent strips.
    for left,right in [(55,208),(464,676)]:
        t=np.clip((x-left)/(right-left),0,1)[:,:,None]
        left_edge=a[:,left-5:left+1].mean(axis=1)
        right_edge=a[:,right:right+6].mean(axis=1)
        mix=4*t[:,:,0]*(1-t[:,:,0])
        jitter=np.interp(np.arange(736),np.arange(0,736,8),rng.normal(0,1,92))[None,:]
        warp=mix*(jitter*1.7+np.sin(x/12)*1.3+np.sin(x/3)*.65)
        if left==55:
            warp+=mix*np.minimum(1,np.maximum(0,(246-y)/60))*10
        else:
            warp+=mix*5
        warp*=np.clip((235-y)/38,0,1)
        yy=np.clip(np.rint(y+warp).astype(int),0,413)
        bg=left_edge[yy]*(1-t)+right_edge[yy]*t
        smooth=np.asarray(Image.fromarray(np.uint8(bg)).filter(ImageFilter.GaussianBlur(radius=5)))
        factor=np.clip(np.abs(y-155)/24,0.2,1)[:,:,None]*mix[:,:,None]
        bg=bg*(1-factor)+smooth*factor
        if left==55:
            blend(left,right,61,271,bg+noise,8)
        else:
            blend(left,right,106,326,bg+noise,8)
    return Image.fromarray(np.uint8(np.clip(a,0,255)))

if __name__=="__main__":
    out=Path(__file__).parent
    img=restore(Image.open(sys.argv[1]))
    img=img.filter(ImageFilter.UnsharpMask(radius=1.2,percent=85,threshold=3))
    img.save(out/"summit.jpg",quality=95,subsampling=0)
    img.filter(ImageFilter.GaussianBlur(radius=7)).resize((368,207)).save(out/"glass.jpg",quality=91)
