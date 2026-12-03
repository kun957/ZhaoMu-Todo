# README 演示素材

这两个文件是 `README.md` 顶部演示区的素材，源片是 Remotion 工程渲染的
`1920×1080 / 30fps / 71 秒` 宣传片（`promo-video/out/zhaomu-promo.mp4`，21.2 MB，
不在本仓库里）。

| 文件 | 用途 | 规格 | 大小 |
|---|---|---|---|
| `zhaomu-promo-preview.gif` | README 里自动播放的完整演示（无声） | 640×360 / 8 fps / 68 秒 / 96 色 | 约 9.8 MB |
| `zhaomu-promo-poster.jpg` | 封面图（Release 页 / 外链预览用） | 1280×720 JPEG | 约 30 KB |

> **720p 带声音那版不进仓库。** README 里指向的是 Release 资产，本地这份
> 放在仓库外（`internal/video/zhaomu-promo-720p.mp4`）—— 5 MB 的二进制
> 进了 git 就再也删不掉了，而它只作为上传 Release 的中间产物。
> GIF 是例外：README 顶部直接引用它，必须留在仓库里。

> **首帧就是封面**：源片开场是从黑场淡入的，直接放到浏览器里只会看到一片暗色。
> 所以压片时在前面拼了一张 1.5 秒的标题卡（logo + 「朝暮Todo」+ 「把今天，做完成」），
> 再转 720p / GIF，浏览器里点开第一眼就是这张封面。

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
>   不是文件坏了；所以 README 里的链接一律指向 Release 资产，点了直接下载。
>
> 结论：README 能做到的「内嵌视频」只有动图。这里用 68 秒全片 GIF 自动循环，
> 完整版交给下载链接。

## 重新压片

工具是 Remotion 自带的 ffmpeg（`promo-video/node_modules/@remotion/compositor-win32-x64-msvc/ffmpeg.exe`），
不用另外装 ffmpeg。先渲染源片：`promo-video/README.md` 的 render 命令，产物
`promo-video/out/zhaomu-promo.mp4`（2124 帧 / 70.8 秒 / 21 MB）。

```powershell
$ff  = "promo-video\node_modules\@remotion\compositor-win32-x64-msvc\ffmpeg.exe"
$src = "promo-video\out\zhaomu-promo.mp4"
$tmp = "promo-video\out"

# 1) 抠一张标题卡当封面（源片 3.8s 处 logo、标题、副标题都在位）
& $ff -y -ss 3.8 -i $src -frames:v 1 "$tmp\cover.png"

# 2) 封面卡 1.5 秒（静音）
& $ff -y -loop 1 -framerate 30 -t 1.5 -i "$tmp\cover.png" `
  -f lavfi -t 1.5 -i "anullsrc=r=48000:cl=stereo" `
  -c:v libx264 -profile:v high -preset slow -crf 18 -pix_fmt yuv420p -r 30 `
  -c:a aac -b:a 128k -ar 48000 -ac 2 "$tmp\cover.mp4"

# 3) 正片从 4.55s 起（首页已完全淡入），1080p 母版
& $ff -y -ss 4.55 -i $src -c:v libx264 -profile:v high -preset slow -crf 18 `
  -pix_fmt yuv420p -g 60 -r 30 -c:a aac -b:a 128k -ar 48000 -ac 2 "$tmp\body.mp4"

# 4) 用 concat 滤镜拼（不要用 concat 分离器 + -c copy：时间戳会乱，GIF 会烂）
& $ff -y -i "$tmp\cover.mp4" -i "$tmp\body.mp4" `
  -filter_complex "[0:v][1:v]concat=n=2:v=1:a=0[v];[0:a][1:a]concat=n=2:v=0:a=1[a]" `
  -map "[v]" -map "[a]" -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -r 30 `
  -c:a aac -b:a 128k -movflags +faststart "$tmp\master.mp4"

# 5) 720p 下载版
& $ff -y -i "$tmp\master.mp4" -vf "scale=1280:720" -c:v libx264 -profile:v high `
  -preset slow -crf 22 -pix_fmt yuv420p -g 60 -c:a aac -b:a 96k -ac 2 `
  -movflags +faststart "internal\video\zhaomu-promo-720p.mp4"

# 6) 完整 GIF（8 fps + 96 色 + 有序抖动）
& $ff -y -i "$tmp\master.mp4" -filter_complex "scale=640:-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=96:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" `
  -r 8 -loop 0 "todo\docs\video\zhaomu-promo-preview.gif"

# 7) 封面图
& $ff -y -ss 0.5 -i "$tmp\master.mp4" -frames:v 1 -vf "scale=1280:720" -q:v 2 "todo\docs\video\zhaomu-promo-poster.jpg"
```

两个坑记一下：

- **母版必须用 concat 滤镜拼。** 早先用 `-f concat` 分离器 + `-c copy` 拼出来的 mp4
  时间戳带 0.021s 偏移、连接处不连续，同一套 GIF 参数会压出 41 MB 的花屏，
  换成 concat 滤镜后同样的参数只有 7–8 MB。
- **GIF 从 1080p 母版压，别从 720p 压。** 720p 那版暗部噪点被抖动放大，
  同样会爆到 40 MB。

## 截图

`docs/screenshots/android-*.png` 来自宣传片的素材（模拟器实拍，
`promo-video/public/shots/`），和其余几张截图是同一台设备、同一套演示数据。
`android-sync.png` 是当前 0.17.0 云同步页的离屏渲染图
（`test/preview/goldens/sync_page_signed_in.png` 裁成 9:20），不含真实账号数据。
