"""生成 1024x1024 的 App 图标：青蓝渐变底 + 白色日历卡片 + 绿色对勾"""
from PIL import Image, ImageDraw, ImageFilter
import math, os

S = 2048  # 超采样画布
OUT = 1024


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def gradient_bg(size):
    img = Image.new("RGB", (size, size))
    px = img.load()
    c1 = (24, 148, 165)     # teal
    c2 = (38, 96, 200)      # blue
    for y in range(size):
        for x in range(size):
            t = (x / size * 0.45 + y / size * 0.55)
            t = max(0.0, min(1.0, t))
            px[x, y] = lerp(c1, c2, t)
    # 左上角柔光
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([-size * 0.35, -size * 0.45, size * 0.75, size * 0.55], fill=(255, 255, 255, 34))
    glow = glow.filter(ImageFilter.GaussianBlur(size * 0.12))
    img = Image.alpha_composite(img.convert("RGBA"), glow)
    return img


def draw_icon():
    img = gradient_bg(S)
    d = ImageDraw.Draw(img)

    # 卡片阴影
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    cx, cy = S // 2, int(S * 0.52)
    cw, ch = int(S * 0.56), int(S * 0.56)
    box = [cx - cw // 2, cy - ch // 2 + int(S * 0.02), cx + cw // 2, cy + ch // 2 + int(S * 0.02)]
    sd.rounded_rectangle(box, radius=int(S * 0.10), fill=(10, 30, 70, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.035))
    img = Image.alpha_composite(img, shadow)
    d = ImageDraw.Draw(img)

    # 白色卡片
    card = [cx - cw // 2, cy - ch // 2, cx + cw // 2, cy + ch // 2]
    d.rounded_rectangle(card, radius=int(S * 0.10), fill=(255, 255, 255, 255))

    # 顶部色条（只圆角上方两个角）
    top_h = int(ch * 0.20)
    header = [card[0], card[1], card[2], card[1] + top_h]
    d.rounded_rectangle(header, radius=int(S * 0.10), fill=(32, 132, 190, 255), corners=(True, True, False, False))

    # 两个装订环
    ring_w = int(S * 0.036)
    ring_h = int(S * 0.11)
    for fx in (-0.14, 0.14):
        rx = cx + int(cw * fx)
        ry = card[1] - int(ring_h * 0.42)
        d.rounded_rectangle([rx - ring_w // 2, ry, rx + ring_w // 2, ry + ring_h], radius=ring_w // 2, fill=(245, 250, 255, 255))

    # 对勾：圆角粗线
    def thick_line(p1, p2, width, color):
        # 用多个圆 + 多边形近似圆头线段
        x1, y1 = p1
        x2, y2 = p2
        dx, dy = x2 - x1, y2 - y1
        length = math.hypot(dx, dy)
        nx, ny = -dy / length * width / 2, dx / length * width / 2
        d.polygon([(x1 + nx, y1 + ny), (x2 + nx, y2 + ny), (x2 - nx, y2 - ny), (x1 - nx, y1 - ny)], fill=color)
        r = width / 2
        d.ellipse([x1 - r, y1 - r, x1 + r, y1 + r], fill=color)
        d.ellipse([x2 - r, y2 - r, x2 + r, y2 + r], fill=color)

    green = (24, 168, 112, 255)
    w = int(S * 0.070)
    p1 = (cx - int(cw * 0.20), cy + int(ch * 0.09))
    p2 = (cx - int(cw * 0.04), cy + int(ch * 0.24))
    p3 = (cx + int(cw * 0.24), cy - int(ch * 0.10))
    thick_line(p1, p2, w, green)
    thick_line(p2, p3, w, green)

    # 右上角小太阳 / 提醒点
    dot_r = int(S * 0.032)
    dxc, dyc = int(S * 0.775), int(S * 0.225)
    d.ellipse([dxc - dot_r - int(S * 0.012), dyc - dot_r - int(S * 0.012), dxc + dot_r + int(S * 0.012), dyc + dot_r + int(S * 0.012)], fill=(255, 255, 255, 235))
    d.ellipse([dxc - dot_r, dyc - dot_r, dxc + dot_r, dyc + dot_r], fill=(255, 170, 60, 255))

    return img.convert("RGB").resize((OUT, OUT), Image.LANCZOS)


if __name__ == "__main__":
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "CheckinAssistant", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png")
    icon = draw_icon()
    icon.save(out, "PNG")
    print("saved", out, os.path.getsize(out))
