"""生成「轻清单」的应用图标。

设计：马尔斯绿渐变底 + 白色圆角对勾，和 App 内 NavigationRail 的品牌标识一致。
输出两张图：
  app_icon.png            1024x1024，不透明铺满，给 iOS/macOS/Windows/Web 用
  app_icon_foreground.png 1024x1024，透明底，勾缩小到 60%，给 Android 自适应图标用
"""

from PIL import Image, ImageDraw

SIZE = 1024
TOP = (58, 161, 137)      # #3AA189
BOTTOM = (30, 104, 87)    # #1E6857

# 对勾的三个关键点，以图标中心为原点（基准 1024）
CHECK_REL = [(-240, 16), (-80, 176), (244, -168)]
STROKE = 88


def gradient(size: int) -> Image.Image:
    img = Image.new("RGB", (size, size))
    draw = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        color = tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM))
        draw.line([(0, y), (size, y)], fill=color)
    return img


def draw_check(image: Image.Image, scale: float = 1.0) -> None:
    """在图上画一个圆头白色对勾，scale 控制大小（1.0 为基准尺寸）。"""
    draw = ImageDraw.Draw(image)
    center = SIZE / 2
    points = [(center + dx * scale, center + dy * scale) for dx, dy in CHECK_REL]

    width = round(STROKE * scale)
    draw.line(points, fill=(255, 255, 255, 255), width=width, joint="curve")

    # 圆头：line 的 joint 只管拐点，两个端点要自己补圆
    radius = width / 2
    for x, y in (points[0], points[-1]):
        draw.ellipse(
            [x - radius, y - radius, x + radius, y + radius],
            fill=(255, 255, 255, 255),
        )


def build_icon() -> Image.Image:
    img = gradient(SIZE).convert("RGBA")
    draw_check(img)
    return img


def build_foreground() -> Image.Image:
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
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

    foreground = build_foreground()
    foreground.save(os.path.join(out_dir, "app_icon_foreground.png"))

    # 自适应图标的背景层：纯渐变，不含对勾
    gradient(SIZE).convert("RGBA").save(
        os.path.join(out_dir, "app_icon_background.png")
    )

    print("written to", os.path.abspath(out_dir))
