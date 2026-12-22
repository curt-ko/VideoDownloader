# 產生 App 圖示（需要 Pillow：pip3 install pillow）
# 黑底＋拉絲鋁質感的下載符號，輸出 icon1024.png 和 AppIcon.icns 到目前資料夾
#
# 圖示做成完全不透明的正方形，macOS 26 會自己裁成圓角；
# 邊緣有透明的話會被縮小塞進灰框。
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import struct, io
import random, math
K=3; S=1024*K
def P(v): return int(round(v*K))

# 與目前圖示相同的造型
def shape_mask():
    cx=512
    m=Image.new("L",(S,S),0); d=ImageDraw.Draw(m)
    d.rounded_rectangle((P(cx-92),P(210),P(cx+92),P(560)),P(46),fill=255)
    d.polygon([(P(cx-262),P(430)),(P(cx+262),P(430)),(P(cx),P(690))],fill=255)
    m=m.filter(ImageFilter.GaussianBlur(P(14))).point(lambda v:255 if v>128 else 0)
    t=Image.new("L",(S,S),0); ImageDraw.Draw(t).rounded_rectangle((P(cx-240),P(740),P(cx+240),P(822)),P(41),fill=255)
    return ImageChops.lighter(m,t)

def vstops(stops, y0, y1):
    """依 y 位置在色標之間內插，回傳整張漸層圖"""
    col=Image.new("RGB",(1,S))
    for y in range(S):
        t=min(max((y/K-y0)/(y1-y0),0),1)
        for i in range(len(stops)-1):
            a,ca=stops[i]; b,cb=stops[i+1]
            if a<=t<=b:
                u=(t-a)/(b-a) if b>a else 0
                col.putpixel((0,y),tuple(int(ca[j]+(cb[j]-ca[j])*u) for j in range(3))); break
    return col.resize((S,S))

def bevel(mask, metal):
    # 上緣亮邊、下緣暗邊，做出立體倒角
    inner=mask.filter(ImageFilter.MinFilter(P(6)*2+1))
    edge=ImageChops.subtract(mask,inner)
    up=ImageChops.subtract(mask,ImageChops.offset(mask,0,P(8)))
    dn=ImageChops.subtract(mask,ImageChops.offset(mask,0,-P(8)))
    hi=Image.new("RGB",(S,S),(255,255,255)); lo=Image.new("RGB",(S,S),(40,40,44))
    metal=Image.composite(hi,metal,up.filter(ImageFilter.GaussianBlur(P(3))).point(lambda v:v*200//255))
    metal=Image.composite(lo,metal,dn.filter(ImageFilter.GaussianBlur(P(3))).point(lambda v:v*150//255))
    return metal

def render(metal):
    mask=shape_mask()
    img=Image.new("RGB",(S,S),(0x1C,0x1C,0x1C))   # 底色 #1C1C1C
    # 圖案下方淡淡的光暈，讓金屬浮起來
    glow=mask.filter(ImageFilter.GaussianBlur(P(30))).point(lambda v:v*40//255)
    img=Image.composite(Image.new("RGB",(S,S),(70,70,78)),img,glow)
    metal=bevel(mask,metal)
    img.paste(metal,(0,0),mask)
    return img.resize((1024,1024),Image.LANCZOS)

# 拉絲鋁：柔和漸層＋細橫紋
alu=vstops([(0,(236,237,240)),(0.5,(176,180,186)),(1,(214,216,220))],210,822)
noise=Image.new("L",(S//8,S),0); px=noise.load(); random.seed(3)
for y in range(S):
    v=random.randint(0,255)
    for x in range(S//8): px[x,y]=v
noise=noise.resize((S,S)).filter(ImageFilter.GaussianBlur(1)).point(lambda v:v*45//255)
alu=Image.composite(Image.new("RGB",(S,S),(255,255,255)),alu,noise)
dark=noise.point(lambda v:(45-v)*1 if v<45 else 0)
alu=Image.composite(Image.new("RGB",(S,S),(120,122,128)),alu,dark)

img=render(alu)
img.save("icon1024.png")

def png(sz):
    b = io.BytesIO()
    img.resize((sz, sz), Image.LANCZOS).save(b, "PNG")
    return b.getvalue()

entries = [(b"icp4", 16), (b"icp5", 32), (b"icp6", 64), (b"ic07", 128), (b"ic08", 256),
           (b"ic09", 512), (b"ic10", 1024), (b"ic11", 32), (b"ic12", 64), (b"ic13", 256), (b"ic14", 512)]
body = b"".join(t + struct.pack(">I", len(p) + 8) + p for t, s in entries for p in [png(s)])
open("AppIcon.icns", "wb").write(b"icns" + struct.pack(">I", len(body) + 8) + body)
