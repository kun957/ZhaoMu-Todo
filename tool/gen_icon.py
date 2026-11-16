"""生成「朝暮Todo」的应用图标。

设计：墨绿渐变底 + 白色粗勾，勾外绕一段未闭合的浅色圆弧（像进度轨道），
右下留缺口，打破对称，也让小尺寸下不糊成一团。
"""

from PIL import Image, ImageDraw

SIZE = 1024
TOP = (42, 138, 114)      # #2A8A72
BOTTOM = (18, 74, 58)     # #124A3A

# 对勾的三个关键点（以图标中心为原点）
CHECK_REL = [(-232, 12), (-72, 172), (252, -152)]
STROKE = 96

# 外圈圆弧：角度用 PIL 约定（0° 在 3 点方向，顺时针）
ARC_RADIUS = 398
ARC_WIDTH = 34
ARC_START = -58
ARC_END = 196


def gradient(size: int) -> Image.Image:
    img = Image.new("RGB", (size, size))
    draw = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        color = tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM))
        draw.line([(0, y), (size, y)], fill=color)
    return img


def draw_arc(image: Image.Image, scale: float) -> None:
    draw = ImageDraw.Draw(image)
    center = SIZE / 2
    radius = ARC_RADIUS * scale
    box = [
        center - radius,
        center - radius,
        center + radius,
        center + radius,
    ]
    draw.arc(
        box,
        start=ARC_START,
        end=ARC_END,
        fill=(255, 255, 255, 92),
        width=round(ARC_WIDTH * scale),
    )


def draw_check(image: Image.Image, scale: float = 1.0) -> None:
    draw = ImageDraw.Draw(image)
    center = SIZE / 2
    points = [(center + dx * scale, center + dy * scale) for dx, dy in CHECK_REL]
    width = round(STROKE * scale)

    draw.line(points, fill=(255, 255, 255, 255), width=width, joint="curve")
    radius = width / 2
    for x, y in (points[0], points[-1]):
        draw.ellipse(
            [x - radius, y - radius, x + radius, y + radius],
            fill=(255, 255, 255, 255),
        )


def build_icon() -> Image.Image:
    img = gradient(SIZE).convert("RGBA")
    draw_arc(img, scale=1.0)
    draw_check(img)
    return img


def build_foreground() -> Image.Image:
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw_arc(img, scale=0.60)
    draw_check(img, scale=0.60)
    return img


if __name__ == "__main__":
    import os

    out_dir = os.path.join(os.path.dirname(__file__), "..", "assets", "icon")
    os.makedirs(out_dir, exist_ok=True)

    icon = build_icon()
    icon.save(os.path.join(out_dir, "app_icon.png"))
    icon.resize((512, 512), Image.LANCZOS).save(
        os.path.join(out_dir, "app_icon_512.png")
    )

    build_foreground().save(os.path.join(out_dir, "app_icon_foreground.png"))
    gradient(SIZE).convert("RGBA").save(
        os.path.join(out_dir, "app_icon_background.png")
    )
    print("written to", os.path.abspath(out_dir))
