# README 演示素材

这两个文件是 `README.md` 顶部演示区的素材，源片是 Remotion 工程渲染的
`1920×1080 / 30fps / 64 秒` 宣传片（`promo-video/out/chaomu-promo.mp4`，18 MB，
不在本仓库里）。

| 文件 | 用途 | 规格 | 大小 |
|---|---|---|---|
| `chaomu-promo-preview.gif` | README 里自动播放的速览 | 720×406 / 10 fps / 18 秒 / 128 色 | 约 3.9 MB |
| `chaomu-promo-720p.mp4` | 完整演示，文字链指向 `/raw/` 下载 | 1280×720 / H.264 CRF 27 / AAC 96k / 64 秒 | 约 3.4 MB |

> **为什么不用 `<video>`（实测结论）**
>
> - GitHub 的 Markdown 过滤器会把 `<video>` 整个删掉：用 `POST /markdown`
>   分别喂裸 `user-attachments` 链接、`<video src=...>`、`<video>` 包在
>   `<p>` 里，返回的 HTML 里 `<video>` 一个都不剩（变成空 `<p></p>`）。
>   issue / PR 评论里上传的视频能被渲染成播放器，那是「附件」的渲染路径，
>   README 借不到。
> - 仓库里的 MP4 走 `raw.githubusercontent.com` 时，响应头是
>   `Content-Type: application/octet-stream` + `X-Content-Type-Options: nosniff`，
>   就算标签留得住，浏览器也会拒播。
> - GitHub 的 blob 页面不预览 3 MB 级的二进制，会显示
>   「we can't show files that this big right now」——这是 GitHub 的预览限制，
>   不是文件坏了；所以 README 里的链接一律写 `/raw/main/...`，点了直接下载。
>
> 结论：README 能做到的「内嵌视频」只有动图。这里用 18 秒 GIF 自动循环，
> 完整版交给下载链接。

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
