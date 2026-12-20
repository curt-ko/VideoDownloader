# 產生 App 圖示（需要 Pillow：pip3 install pillow）
# 輸出 icon1024.png 和 AppIcon.icns 到目前資料夾

from PIL import Image, ImageDraw, ImageFilter, ImageChops
import struct, io
K=2; S=1024*K
def P(v): return int(round(v*K))
img=Image.new("RGBA",(S,S),(0,0,0,0))
pad=P(100); r=P(185)
sh=Image.new("RGBA",(S,S),(0,0,0,0)); d=ImageDraw.Draw(sh)
d.rounded_rectangle((pad,pad+P(18),S-pad,S-pad+P(18)),r,fill=(0,0,0,110))
sh=sh.filter(ImageFilter.GaussianBlur(P(24)))  # 外陰影不用了（圖示填滿畫布）
tile=Image.new("RGBA",(S,S),(0,0,0,0)); d=ImageDraw.Draw(tile)
d.rounded_rectangle((pad,pad,S-pad,S-pad),r,fill=(42,42,42,255))
img.alpha_composite(tile)

# --- download shape mask (rounded via blur+threshold) ---
m=Image.new("L",(S,S),0); d=ImageDraw.Draw(m)
cx=512
d.rounded_rectangle((P(cx-78),P(269),P(cx+78),P(544)),P(40),fill=255)       # shaft
d.polygon([(P(cx-215),P(454)),(P(cx+215),P(454)),(P(cx),P(659))],fill=255)  # head
arrow=m.filter(ImageFilter.GaussianBlur(P(10))).point(lambda v:255 if v>128 else 0)
tray=Image.new("L",(S,S),0)
ImageDraw.Draw(tray).rounded_rectangle((P(cx-190),P(689),P(cx+190),P(754)),P(32),fill=255)
mask=ImageChops.lighter(arrow,tray).filter(ImageFilter.GaussianBlur(K*1.0))

# --- iridescent mesh gradient ---
g=Image.new("RGB",(S,S),(232,236,255))
def blob(cx,cy,rad,col,blur):
    l=Image.new("L",(S,S),0); ImageDraw.Draw(l).ellipse((P(cx-rad),P(cy-rad),P(cx+rad),P(cy+rad)),fill=255)
    l=l.filter(ImageFilter.GaussianBlur(P(blur)))
    return Image.composite(Image.new("RGB",(S,S),col),g,l)
g=blob(360,540,160,(160,170,255),80)   # lavender-blue left
g=blob(330,380,90,(214,212,255),60)
g=blob(560,560,140,(150,238,190),80)   # mint center
g=blob(650,470,130,(160,240,232),80)   # aqua right
g=blob(400,730,120,(190,200,255),70)   # soft blue bottom
g=blob(640,300,90,(235,250,245),60)    # light top-right
shape=g.convert("RGBA"); shape.putalpha(mask)

# shadow under shape
ss=Image.new("RGBA",(S,S),(0,0,0,0)); ss.putalpha(mask.point(lambda v:v*150//255))
ss=ImageChops.offset(ss.filter(ImageFilter.GaussianBlur(P(20))),0,P(22))
img.alpha_composite(ss)
img.alpha_composite(shape)
# thin white rim + inner glow
edge=mask.filter(ImageFilter.FIND_EDGES).filter(ImageFilter.MaxFilter(3))
edge=ImageChops.multiply(edge,mask)
rim=Image.new("RGBA",(S,S),(255,255,255,0)); rim.putalpha(edge.point(lambda v:min(255,v*2)))
img.alpha_composite(rim)
inner=ImageChops.subtract(mask,mask.filter(ImageFilter.MinFilter(P(12)*2+1))).filter(ImageFilter.GaussianBlur(P(8)))
ig=Image.new("RGBA",(S,S),(255,255,255,0)); ig.putalpha(ImageChops.multiply(inner,mask).point(lambda v:v*90//255))
img.alpha_composite(ig)

# sparkle (4-point star with concave sides)
import math
def star(cx,cy,R,rin):
    pts=[]
    for i in range(64):
        a=i/64*2*math.pi
        # superellipse-like astroid
        c,s=math.cos(a),math.sin(a)
        rr=R*(abs(c)**(2/3)+abs(s)**(2/3))**-1.5 if False else None
        x=R*(c**3 if True else 0); y=R*(s**3)
        pts.append((P(cx+x),P(cy+y)))
    return pts
sp=Image.new("L",(S,S),0); ImageDraw.Draw(sp).polygon(star(760,262,62,0),fill=255)
sp=sp.filter(ImageFilter.GaussianBlur(K*2)).point(lambda v:255 if v>100 else 0).filter(ImageFilter.GaussianBlur(K*0.8))
spi=Image.new("RGBA",(S,S),(255,255,255,0)); spi.putalpha(sp)


img=img.crop((pad,pad,S-pad,S-pad)).resize((1024,1024),Image.LANCZOS)
# macOS 26：圖示必須完全不透明（四角也要），系統才會自己裁成圓角、不會縮進灰框
bg=Image.new("RGBA",(1024,1024),(42,42,42,255)); bg.alpha_composite(img); img=bg
img.save("icon1024.png")
def png(sz):
    b=io.BytesIO(); img.resize((sz,sz),Image.LANCZOS).save(b,"PNG"); return b.getvalue()
entries=[(b"icp4",16),(b"icp5",32),(b"icp6",64),(b"ic07",128),(b"ic08",256),(b"ic09",512),(b"ic10",1024),(b"ic11",32),(b"ic12",64),(b"ic13",256),(b"ic14",512)]
body=b"".join(t+struct.pack(">I",len(p)+8)+p for t,s in entries for p in [png(s)])
open("AppIcon.icns","wb").write(b"icns"+struct.pack(">I",len(body)+8)+body)
