"""生成「朝暮Todo」的应用图标。

设计：深夜底色上的一圈「晨昏环」——颜色从右上的晨光橙，绕过顶部过渡到左侧的
青绿夜色，环心是一枚白色圆头对勾。环代表「一天」，勾代表「完成」。

上一版的问题：绿渐变 + 细勾 + 缺口很大的浅色弧，缩到桌面 48px 时渐变糊成
一块绿、细勾看不清、断弧又抢眼。这一版把元素收敛到「一个环 + 一个勾」，
笔画宽度都 ≥ 图标宽度的 5%，内容全部落在 Android 自适应图标 66% 安全区内。
"""

from PIL import Image, ImageDraw

SIZE = 1024      # 逻辑画布
SS = 4           # 超采样倍数，缩回 1024 时靠 LANCZOS 抗锯齿

# 背景：品牌墨绿（App 主题色 #1F6F5C）向深绿黑压下去。
# 早先用的是偏蓝的夜色 (#101E22 → #070D10)，摆进墨绿界面里色相不对，
# 显得像一块「外来」的冷色方块，所以整圈调回绿系。
BG_STOPS = [(0.0, (31, 111, 92)), (1.0, (8, 28, 22))]
BG_ANGLE = 120
BG_GLOW = (56, 126, 104)
BG_GLOW_ALPHA = 0.5
BG_GLOW_CENTER = (0.5, 0.42)
BG_GLOW_RADIUS = 0.8

# 环：外径 / 环宽（内径 = 322 - 56 = 266）
RING_OUTER = 322
RING_WIDTH = 56
# 环的颜色按对角线渐变：右上晨光 → 中间奶油高光 → 左侧薄荷。
# 底色是墨绿，环的冷色端不能压太深，否则在 48px 下会糊进背景。
RING_STOPS = [
    (0.00, (255, 168, 92)),
    (0.34, (255, 205, 142)),
    (0.50, (255, 232, 190)),
    (0.63, (150, 226, 200)),
    (1.00, (86, 198, 166)),
]
RING_ANGLE = 135

# 对勾：三个关键点 + 笔画宽度
CHECK_POINTS = [(392, 466), (486, 560), (632, 400)]
CHECK_STROKE = 100

# Android 自适应图标的前景内容比例（相对自己画布）。
# Windows / iOS / Web 用上面满幅的环（外径直径占 63%），环贴着圆角内缘最饱。
# Android 是另一套尺寸规则：108dp 画布、72dp 可见、66dp 安全区。
# 满幅 63% 放进 108dp 画布，环会顶到安全区边缘；按这个比例收成 v50，
# 启动器裁成圆角方形 / 圆形时四周都留得下深绿底。
ANDROID_CONTENT_SCALE = 0.50

# UI 里的小 logo（侧边栏 32px）：同一套设计，但环更粗、勾更大。
# 直接用 1024 主图缩到 32px 会糊成一团，所以单独出这版。
LOGO_SIZE = 256
LOGO_RING_OUTER = 0.76      # 环外径占画布的比例
LOGO_RING_WIDTH = 0.10      # 环宽占画布的比例
LOGO_CHECK_POINTS = [(93.5, 114.8), (120.5, 141.8), (162.5, 95.6)]
LOGO_CHECK_STROKE = 30


def _lerp_stops(t: float, stops):
    """按位置在多组色标之间线性插值，返回 RGB。"""
    t = min(1.0, max(0.0, t))
    for i in range(len(stops) - 1):
        p0, c0 = stops[i]
        p1, c1 = stops[i + 1]
        if p0 <= t <= p1:
            k = 0 if p1 == p0 else (t - p0) / (p1 - p0)
            return tuple(round(a + (b - a) * k) for a, b in zip(c0, c1))
    return stops[-1][1]


def linear_gradient(size: int, stops, angle: float) -> Image.Image:
    """任意角度的多色标渐变。

    先做一条竖着的渐变（每行画一次，很快），再整体旋转，最后裁中心。
    竖条必须是**正方形**且边长 ≥ size*1.414：旋转 45° 后中心那块正方形
    才一定落在内容里，否则四角会露出旋转填充的黑边。
    """
    span = int(size * 1.42) + 1
    strip = Image.new("RGB", (span, span))
    draw = ImageDraw.Draw(strip)
    for y in range(span):
        draw.line([(0, y), (span, y)], fill=_lerp_stops(y / (span - 1), stops))

    # PIL 的 rotate 是逆时针；t 增大的方向默认是「向下」(90°)，转到 angle
    rot = strip.rotate(-(angle - 90), resample=Image.BICUBIC, expand=False)
    left = (span - size) // 2
    return rot.crop((left, left, left + size, left + size))


def glow_mask(size: int) -> Image.Image:
    """中心亮、边缘透明的柔光遮罩（平方衰减，和之前手写的一致）。"""
    r = int(size * BG_GLOW_RADIUS)
    radial = Image.radial_gradient("L").resize((r * 2, r * 2), Image.BICUBIC)
    # radial_gradient 是中心黑、边缘白，需要反过来
    inv = Image.eval(radial, lambda v: 255 - v)
    # 平方衰减，避免光晕扩散得太平
    inv = inv.point(lambda v: int((v / 255.0) ** 2 * 255 * BG_GLOW_ALPHA))

    canvas = Image.new("L", (size, size), 0)
    cx = int(BG_GLOW_CENTER[0] * size) - r
    cy = int(BG_GLOW_CENTER[1] * size) - r
    canvas.paste(inv, (cx, cy))
    return canvas


def _base() -> Image.Image:
    """底色：夜色渐变 + 柔光，不含任何图形。"""
    base = linear_gradient(SIZE, BG_STOPS, BG_ANGLE)
    glow = Image.new("RGB", (SIZE, SIZE), BG_GLOW)
    return Image.composite(glow, base, glow_mask(SIZE))


def _ring_layer(size: int) -> Image.Image:
    """超采样画布上的一圈晨昏环（透明底）。"""
    ring = linear_gradient(SIZE, RING_STOPS, RING_ANGLE)
    ring = ring.resize((size, size), Image.BICUBIC).convert("RGBA")
    ring.putalpha(_ring_mask(size))
    return ring


def _artwork(size: int, content_scale: float = 1.0, center_check: bool = False) -> Image.Image:
    """环 + 勾，透明底。

    content_scale=1.0 时满幅（Windows / iOS / Web 用）；
    传 0.5 时把「环 + 勾」整体缩到画布的一半并居中，供 Android 自适应图标使用。

    center_check=True 时，把白勾单独校正到圆环的几何中心。
    原设计的 CHECK_POINTS 是配合满幅大环调的手感位置，勾本来就偏上约 26px；
    环缩到 50% 后这个偏移会变得刺眼，所以 Android 版需要单独把勾居中对齐。
    """
    ring = _ring_layer(size)
    check = _check_layer(size)
    if center_check:
        check = _center_check(ring, check)
    art = Image.alpha_composite(ring, check)
    if content_scale >= 1.0:
        return art
    bbox = art.getbbox()
    if bbox:
        art = art.crop(bbox)
    target = max(1, int(round(size * content_scale)))
    k = target / max(art.size)
    art = art.resize(
        (max(1, int(round(art.size[0] * k))), max(1, int(round(art.size[1] * k)))),
        Image.LANCZOS,
    )
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.alpha_composite(art, ((size - art.size[0]) // 2, (size - art.size[1]) // 2))
    return canvas


def _center_check(ring: Image.Image, check: Image.Image) -> Image.Image:
    """把白勾平移，使其 bbox 中心对上圆环 bbox 中心（水平垂直都对齐）。"""
    ring_box = ring.getbbox()
    check_box = check.getbbox()
    if not ring_box or not check_box:
        return check
    rx = (ring_box[0] + ring_box[2]) / 2.0
    ry = (ring_box[1] + ring_box[3]) / 2.0
    cx = (check_box[0] + check_box[2]) / 2.0
    cy = (check_box[1] + check_box[3]) / 2.0
    dx = int(round(rx - cx))
    dy = int(round(ry - cy))
    if dx == 0 and dy == 0:
        return check
    moved = Image.new("RGBA", check.size, (0, 0, 0, 0))
    moved.paste(check, (dx, dy))
    return moved


def build_background() -> Image.Image:
    """Android 自适应图标的背景层：只留底色。

    环和勾必须一起放在前景层，否则系统做视差时勾会相对环飘出去。
    """
    return _base()


def _ring_mask(size: int) -> Image.Image:
    """圆环遮罩。Pillow 的 outline 宽度向内扩，正好等于环宽。"""
    mask = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(mask)
    c = size / 2
    r = RING_OUTER * (size / SIZE)
    draw.ellipse([c - r, c - r, c + r, c + r], outline=255, width=int(RING_WIDTH * (size / SIZE)))
    return mask


def _check_layer(size: int) -> Image.Image:
    """白色圆头对勾，画在透明层上。"""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    k = size / SIZE
    pts = [(x * k, y * k) for x, y in CHECK_POINTS]
    w = int(round(CHECK_STROKE * k))
    draw.line(pts, fill=(255, 255, 255, 255), width=w, joint="curve")
    r = w / 2
    for x, y in (pts[0], pts[-1]):
        draw.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, 255))
    return layer


def round_corners(img: Image.Image, ratio: float = 0.22) -> Image.Image:
    """给方图切圆角（透明角）。

    iOS / Android 自适应图标由系统自己裁形状，但 Windows 的 .ico（标题栏、
    任务栏、托盘）和 macOS 的 png 不会——不给圆角就是个生硬的直角方块。
    """
    n = img.size[0]
    mask = Image.new("L", (n, n), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, n - 1, n - 1], radius=int(round(n * ratio)), fill=255
    )
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def build_icon() -> Image.Image:
    big = SIZE * SS
    bg = _base().resize((big, big), Image.BICUBIC).convert("RGBA")
    full = Image.alpha_composite(bg, _artwork(big))
    return full.convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)


def build_foreground() -> Image.Image:
    """Android 自适应图标的前景层：环 + 勾（满幅，仅供预览/兼容旧流程）。"""
    return _artwork(SIZE * SS).resize((SIZE, SIZE), Image.LANCZOS)


def build_android_foreground() -> Image.Image:
    """Android 自适应图标专用前景层：环 + 勾缩到 ANDROID_CONTENT_SCALE，并把勾居中。

    和 Windows 用的满幅版分开，是因为两个平台的尺寸规则不同：
    Windows 不裁切、要环贴着圆角内缘；Android 有 66dp 安全区，必须留边。
    """
    return _artwork(SIZE * SS, ANDROID_CONTENT_SCALE, center_check=True).resize((SIZE, SIZE), Image.LANCZOS)


def build_logo() -> Image.Image:
    """UI 里用的小 logo（满幅方形，圆角交给 Flutter 的 ClipRRect）。

    和图标同一套元素，但环占 76%、环宽 10%、勾放大约 1.15 倍，
    这样缩到 32px 时环仍有 3px 粗、勾仍有 4px 粗。
    """
    big = LOGO_SIZE * SS
    base = linear_gradient(LOGO_SIZE, BG_STOPS, BG_ANGLE)
    glow = Image.new("RGB", (LOGO_SIZE, LOGO_SIZE), BG_GLOW)
    base = Image.composite(glow, base, glow_mask(LOGO_SIZE))
    canvas = base.resize((big, big), Image.BICUBIC).convert("RGBA")

    ring = linear_gradient(LOGO_SIZE, RING_STOPS, RING_ANGLE)
    ring = ring.resize((big, big), Image.BICUBIC).convert("RGBA")
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    c = big / 2
    r = LOGO_RING_OUTER * big / 2
    draw.ellipse(
        [c - r, c - r, c + r, c + r],
        outline=255,
        width=int(LOGO_RING_WIDTH * big),
    )
    ring.putalpha(mask)
    canvas = Image.alpha_composite(canvas, ring)

    layer = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    pts = [(x * SS, y * SS) for x, y in LOGO_CHECK_POINTS]
    w = int(round(LOGO_CHECK_STROKE * SS))
    draw.line(pts, fill=(255, 255, 255, 255), width=w, joint="curve")
    rr = w / 2
    for x, y in (pts[0], pts[-1]):
        draw.ellipse([x - rr, y - rr, x + rr, y + rr], fill=(255, 255, 255, 255))

    canvas = Image.alpha_composite(canvas, layer)
    return canvas.convert("RGB").resize((LOGO_SIZE, LOGO_SIZE), Image.LANCZOS)


if __name__ == "__main__":
    import os

    here = os.path.dirname(__file__)
    out_dir = os.path.join(here, "..", "assets", "icon")
    os.makedirs(out_dir, exist_ok=True)

    icon = build_icon()
    icon.save(os.path.join(out_dir, "app_icon.png"))
    icon.resize((512, 512), Image.LANCZOS).save(os.path.join(out_dir, "app_icon_512.png"))
    build_foreground().save(os.path.join(out_dir, "app_icon_foreground.png"))
    # Android 自适应图标专用：内容缩到画布的 50%，避开 66dp 安全区。
    build_android_foreground().save(os.path.join(out_dir, "app_icon_foreground_android.png"))
    build_background().save(os.path.join(out_dir, "app_icon_background.png"))
    build_logo().save(os.path.join(out_dir, "app_logo.png"))

    # .ico 用于托盘和 Windows 窗口：系统不会帮忙裁圆角，得自己切。
    # 而且必须多尺寸——标题栏会按 16px 去取，只给 256 会糊。
    ico_sizes = [
        (16, 16),
        (24, 24),
        (32, 32),
        (48, 48),
        (64, 64),
        (128, 128),
        (256, 256),
    ]
    rounded = round_corners(icon)
    rounded.save(os.path.join(out_dir, "app_icon.ico"), sizes=ico_sizes)

    win_res = os.path.join(here, "..", "windows", "runner", "resources")
    if os.path.isdir(win_res):
        rounded.save(os.path.join(win_res, "app_icon.ico"), sizes=ico_sizes)

    print("written to", os.path.abspath(out_dir))
