# 產生 App 圖示（需要 Pillow：pip3 install pillow）
# 白底黑色實心的下載圖示，輸出 icon1024.png 和 AppIcon.icns 到目前資料夾
#
# 圖示做成完全不透明的正方形（四角也是白色），
# macOS 26 會自己裁成圓角；邊緣有透明的話會被縮小塞進灰框。
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import struct, io

K = 4                      # 超取樣倍數，畫完再縮小讓邊緣平滑
S = 1024 * K
BG = (255, 255, 255, 255)  # 白底
FG = 0                     # 黑色圖案（在遮罩上畫白，最後填黑）

def P(v):
    return int(round(v * K))

def rounded_polygon_mask(draw_fn, radius):
    """先畫出銳角形狀，再用模糊＋門檻把角磨圓。"""
    m = Image.new("L", (S, S), 0)
    draw_fn(ImageDraw.Draw(m))
    m = m.filter(ImageFilter.GaussianBlur(P(radius)))
    return m.point(lambda v: 255 if v > 128 else 0)

cx = 512
# 箭頭：粗短的箭桿＋三角箭頭
def arrow(d):
    d.rounded_rectangle((P(cx - 92), P(210), P(cx + 92), P(560)), P(46), fill=255)
    d.polygon([(P(cx - 262), P(430)), (P(cx + 262), P(430)), (P(cx), P(690))], fill=255)

shape = rounded_polygon_mask(arrow, 14)

# 底線：圓角長條
tray = Image.new("L", (S, S), 0)
ImageDraw.Draw(tray).rounded_rectangle((P(cx - 240), P(740), P(cx + 240), P(822)), P(41), fill=255)
shape = ImageChops.lighter(shape, tray)

img = Image.new("RGBA", (S, S), BG)
black = Image.new("RGBA", (S, S), (17, 17, 17, 255))
img.paste(black, (0, 0), shape)
img = img.resize((1024, 1024), Image.LANCZOS)
img.save("icon1024.png")

def png(sz):
    b = io.BytesIO()
    img.resize((sz, sz), Image.LANCZOS).save(b, "PNG")
    return b.getvalue()

entries = [(b"icp4", 16), (b"icp5", 32), (b"icp6", 64), (b"ic07", 128), (b"ic08", 256),
           (b"ic09", 512), (b"ic10", 1024), (b"ic11", 32), (b"ic12", 64), (b"ic13", 256), (b"ic14", 512)]
body = b"".join(t + struct.pack(">I", len(p) + 8) + p for t, s in entries for p in [png(s)])
open("AppIcon.icns", "wb").write(b"icns" + struct.pack(">I", len(body) + 8) + body)
