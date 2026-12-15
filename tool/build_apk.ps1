# 构建 arm64 release APK，并按约定把产物复制成「朝暮Todo.apk」。
# 用法：在 todo/ 目录下执行  powershell -ExecutionPolicy Bypass -File tool/build_apk.ps1
$ErrorActionPreference = 'Stop'

Push-Location (Join-Path $PSScriptRoot '..')
try {
    # flutter 会把「正在下载 assets」「有可用更新」这类提示写到 stderr，在
    # $ErrorActionPreference = 'Stop' 下会被 PowerShell 当成异常、构建还没跑
    # 就中断（PS 5.1 对原生命令的 stderr 就是这么敏感）。所以这一条单独降到
    # 'Continue'，跑完再靠退出码判断 —— 失败照样会 throw，不会漏掉。
    $wasStop = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & flutter build apk --release
    $buildExit = $LASTEXITCODE
    $ErrorActionPreference = $wasStop
    if ($buildExit -ne 0) {
        throw "flutter build apk --release 失败（exit $buildExit）"
    }

    $apkDir = Join-Path (Get-Location) 'build/app/outputs/flutter-apk'
    $source = Join-Path $apkDir 'app-release.apk'
    $target = Join-Path $apkDir '朝暮Todo.apk'
    Copy-Item -LiteralPath $source -Destination $target -Force

    $file = Get-Item -LiteralPath $target
    $sizeMb = [math]::Round($file.Length / 1MB, 1)
    Write-Host "已生成：$($file.FullName)（$sizeMb MB）"
} finally {
    Pop-Location
}
