"""
生成自适应图标资源（背景满铺 + 前景环形勾 + monochrome 单色层）。

为什么需要这个脚本：
Android 12+ 的启动器会统一给图标套形状（圆形 / 圆角方形 / squircle）。
如果用传统整张 PNG，系统会额外加一层底板（白底 + 主题色圆环），
视觉上就不是"方形图标"了。正确做法是继续用自适应图标，但：

  * background 层用**满铺的深绿**（纯色 / 满幅渐变），系统裁成什么形状都是深绿底
  * foreground 层只放"晨昏环 + 白勾"，并缩到安全区内，避免被裁边
  * monochrome 层放单色轮廓，让系统主题图标（Material You）也能正常渲染

产物：
  drawable-*/ic_launcher_background.png   满铺深绿
  drawable-*/ic_launcher_foreground.png   环形 + 勾
  drawable-*/ic_launcher_monochrome.png   单色轮廓
  mipmap-anydpi-v26/ic_launcher.xml       自适应图标入口
"""

import os

from PIL import Image, ImageDraw, ImageFilter

# 项目根目录（tool/ 的上一层），避免把本机绝对路径写进仓库
PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(PROJECT, "assets/icon")
RES = os.path.join(PROJECT, "android/app/src/main/res")

# 自适应图标各密度的底图尺寸：
# 108dp 的 1x 是 mdpi(108px) ... xxxhdpi 是 432px
LAYER_SIZES = {
    "drawable-mdpi": 108,
    "drawable-hdpi": 162,
    "drawable-xhdpi": 216,
    "drawable-xxhdpi": 324,
    "drawable-xxxhdpi": 432,
}

# 前景内容占整个 108dp 画布的比例。
#
# 前景素材 app_icon_foreground_android.png 已经由 gen_icon.py 按
# ANDROID_CONTENT_SCALE = 0.50 把「环 + 勾」缩到了画布的 50%，
# 这里不再二次缩放（CONTENT_SCALE = 1.0），保持素材本身的边距。
#
# Android 自适应图标的尺寸关系：
#   * 画布 108dp，但只有中间 72dp 是「可见区」（会被启动器裁成圆形等形状）
#   * 再往里 66dp 才是「安全区」（保证不被任何形状裁掉）
# 内容 50% × 108dp = 54dp，落在 66dp 安全区内还留 6dp 余量，
# 无论手机启动器裁成圆角方形（多数国产 ROM）、圆形还是水滴形都不会切到环。
CONTENT_SCALE = 1.0


def load_rgba(path):
    return Image.open(path).convert("RGBA")


def make_background(size):
    """满铺深绿背景：直接把 source 背景图缩放到目标尺寸（它本身就是满幅渐变）。"""
    bg = load_rgba(os.path.join(ASSETS, "app_icon_background.png"))
    return bg.resize((size, size), Image.LANCZOS)


def make_foreground(size):
    """
    前景：从 app_icon_foreground_android.png 取「环 + 勾」，缩到安全区内居中。

    该素材已由 gen_icon.py 缩到画布 50%，透明底，只含环和勾。
    这里保留素材自身的留白、不裁 bbox，避免把预留的边距又裁掉。
    """
    fg = load_rgba(os.path.join(ASSETS, "app_icon_foreground_android.png"))

    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    target = int(size * CONTENT_SCALE)
    fg = fg.resize((target, target), Image.LANCZOS)
    canvas.alpha_composite(fg, ((size - target) // 2, (size - target) // 2))
    return canvas


def make_monochrome(size):
    """单色层：环用白色描边、勾用白色实心，其余透明。用于 Material You 主题图标。

    几何和彩色前景保持一致（环外径占画布 50%），否则主题图标会比普通图标
    明显大一圈。0.92 是勾相对环内径的比例，沿用原设计。
    """
    from gen_icon import ANDROID_CONTENT_SCALE

    canvas = Image.new("RGBA", (size * 4, size * 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(canvas)
    S = size * 4
    c = S // 2
    r = int(S * ANDROID_CONTENT_SCALE / 2 * 0.92)  # 环外半径
    stroke = max(2, int(r * 0.16))
    # 环
    d.ellipse(
        (c - r, c - r, c + r, c + r),
        outline=(255, 255, 255, 255),
        width=stroke,
    )
    # 勾（两段线段 + 圆头）
    x1, y1 = c - int(r * 0.42), c + int(r * 0.02)
    x2, y2 = c - int(r * 0.10), c + int(r * 0.34)
    x3, y3 = c + int(r * 0.44), c - int(r * 0.34)
    lw = max(3, int(r * 0.30))
    d.line((x1, y1, x2, y2), fill=(255, 255, 255, 255), width=lw, joint="curve")
    d.line((x2, y2, x3, y3), fill=(255, 255, 255, 255), width=lw, joint="curve")
    # 端点圆头
    for (px_, py_) in ((x1, y1), (x2, y2), (x3, y3)):
        d.ellipse(
            (px_ - lw // 2, py_ - lw // 2, px_ + lw // 2, py_ + lw // 2),
            fill=(255, 255, 255, 255),
        )
    return canvas.resize((size, size), Image.LANCZOS).filter(
        ImageFilter.SMOOTH
    )


ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<!--
  自适应图标（Adaptive Icon）。
  background 是满铺的深绿渐变，系统无论裁成圆形还是圆角方形，底色都是深绿方底；
  foreground 只放「晨昏环 + 白勾」，并缩到 66dp 安全区内；
  monochrome 供 Android 13+ 的主题图标（Material You）使用。
-->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@drawable/ic_launcher_background"/>
  <foreground android:drawable="@drawable/ic_launcher_foreground"/>
  <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
"""


def main():
    for folder, size in LAYER_SIZES.items():
        out_dir = os.path.join(RES, folder)
        os.makedirs(out_dir, exist_ok=True)

        make_background(size).save(
            os.path.join(out_dir, "ic_launcher_background.png"), "PNG", optimize=True
        )
        make_foreground(size).save(
            os.path.join(out_dir, "ic_launcher_foreground.png"), "PNG", optimize=True
        )
        make_monochrome(size).save(
            os.path.join(out_dir, "ic_launcher_monochrome.png"), "PNG", optimize=True
        )
        print(f"  {folder}: bg/fg/monochrome @ {size}px")

    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w", encoding="utf-8") as f:
        f.write(ADAPTIVE_XML)
    print("  mipmap-anydpi-v26/ic_launcher.xml 已写入")

    print("\n完成。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
