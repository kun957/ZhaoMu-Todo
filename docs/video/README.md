# README 演示素材

这两个文件是 `README.md` 顶部演示区的素材，源片是 Remotion 工程渲染的
`1920×1080 / 30fps / 64 秒` 宣传片（`promo-video/out/chaomu-promo.mp4`，18 MB，
不在本仓库里）。

| 文件 | 用途 | 规格 | 大小 |
|---|---|---|---|
| `chaomu-promo-preview.gif` | README 里自动播放的速览 | 720×406 / 10 fps / 20 秒 / 128 色 | 约 4.1 MB |
| `chaomu-promo-720p.mp4` | 完整演示，点文字链打开 | 1280×720 / H.264 CRF 27 / AAC 96k / 64 秒 | 约 3.4 MB |

> GitHub 的 Markdown 会过滤 `<video>` 标签，README 里没法直接挂视频播放器。
> 所以这里放一段压过的 GIF 做「嵌入式预览」，完整版用链接指向 MP4。
> 如果以后想换成真正的播放器，把 MP4 拖进一个 GitHub issue 的评论框，
> 拿到 `https://github.com/user-attachments/assets/...` 的地址后，用
> `<video src="..." controls>` 嵌进 README 即可（`user-attachments` 的地址
> 不会被过滤）。

## 重新压片

工具是 Remotion 自带的 ffmpeg（`promo-video/node_modules/@remotion/compositor-win32-x64-msvc/ffmpeg.exe`），
不用另外装 ffmpeg。

```powershell
$ff  = "promo-video\node_modules\@remotion\compositor-win32-x64-msvc\ffmpeg.exe"
$src = "promo-video\out\chaomu-promo.mp4"

# 720p 完整版
& $ff -y -i $src -vf "scale=1280:-2:flags=lanczos" `
  -c:v libx264 -profile:v high -preset slow -crf 27 -pix_fmt yuv420p -g 60 `
  -movflags +faststart -c:a aac -b:a 96k -ac 2 `
  "todo\docs\video\chaomu-promo-720p.mp4"

# 20 秒速览 GIF：开场 0–3.9s + 首页 4.7–9.7s + 笔记 47.4–52.6s + 结尾 58.3–63.9s
& $ff -y -ss 0 -t 3.9 -i $src -ss 4.7 -t 5.0 -i $src -ss 47.4 -t 5.2 -i $src -ss 58.3 -t 5.6 -i $src `
  -filter_complex "[0:v][1:v][2:v][3:v]concat=n=4:v=1:a=0,scale=720:-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" `
  -r 10 -loop 0 "todo\docs\video\chaomu-promo-preview.gif"
```

两个文件都控制在 5 MB 以内：GIF 交给 GitHub 直接内嵌播放，MP4 只做下载 / 新窗口播放，
所以 GIF 用 10 fps + 抖动量化换体积，画面里的文字仍然能看清。

## 截图

`docs/screenshots/android-note-*.png` 同样来自宣传片的素材（模拟器实拍，
`promo-video/public/shots/`），和其余几张截图是同一台设备、同一套演示数据。
