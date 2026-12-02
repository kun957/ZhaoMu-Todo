"""
生成 Android 传统（非自适应）方形启动图标。

背景：Android 12+ 的启动器会给自适应图标（Adaptive Icon）套统一形状
（Pixel Launcher 默认圆形），App 无法决定外框。
改用传统整张 PNG 图标，部分启动器会原样显示图片，不做形状裁切。

产物：mipmap-*/ic_launcher.png（各密度方形 PNG）
同时删除 mipmap-anydpi-v26/ic_launcher.xml，避免系统优先走自适应路径。
可用 --restore 参数还原成自适应图标配置。
"""

import os
import shutil
import sys

from PIL import Image

# 项目根目录（tool/ 的上一层），避免把本机绝对路径写进仓库
PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(PROJECT, "assets/icon")
RES = os.path.join(PROJECT, "android/app/src/main/res")

# 传统启动图标标准尺寸（mdpi=48dp）
SIZES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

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


def make_square():
    """用 assets/icon/app_icon.png 生成各密度方形 mipmap PNG。"""
    src = Image.open(os.path.join(ASSETS, "app_icon.png")).convert("RGBA")
    w, h = src.size
    if w != h:
        side = min(w, h)
        src = src.crop(((w - side) // 2, (h - side) // 2,
                        (w - side) // 2 + side, (h - side) // 2 + side))

    for folder, size in SIZES.items():
        out_dir = os.path.join(RES, folder)
        os.makedirs(out_dir, exist_ok=True)
        out = os.path.join(out_dir, "ic_launcher.png")
        src.resize((size, size), Image.LANCZOS).save(out, "PNG", optimize=True)
        print(f"  {folder}/ic_launcher.png ({size}x{size})")

    # 删掉自适应 xml，让系统走传统图标路径
    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    xml = os.path.join(anydpi, "ic_launcher.xml")
    if os.path.exists(xml):
        os.remove(xml)
        print("  已删除 mipmap-anydpi-v26/ic_launcher.xml")
    if os.path.isdir(anydpi) and not os.listdir(anydpi):
        os.rmdir(anydpi)
        print("  已删除空的 mipmap-anydpi-v26 目录")


def restore_adaptive():
    """还原成自适应图标：删掉传统 PNG，重建 anydpi-v26 xml。"""
    for folder in SIZES:
        png = os.path.join(RES, folder, "ic_launcher.png")
        if os.path.exists(png):
            os.remove(png)
            print(f"  已删除 {folder}/ic_launcher.png")
    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w",
              encoding="utf-8") as f:
        f.write(ADAPTIVE_XML)
    print("  已写入 mipmap-anydpi-v26/ic_launcher.xml（自适应图标）")


def main():
    if "--restore" in sys.argv:
        print("还原为自适应图标：")
        restore_adaptive()
    else:
        print("生成传统方形图标：")
        make_square()
    print("\n完成。改完需要重新 build + 重装 App。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
