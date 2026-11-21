# 构建 arm64 release APK，并按约定把产物复制成「朝暮Todo.apk」。
# 用法：在 todo/ 目录下执行  powershell -ExecutionPolicy Bypass -File tool/build_apk.ps1
$ErrorActionPreference = 'Stop'

Push-Location (Join-Path $PSScriptRoot '..')
try {
    flutter build apk --release
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build apk --release 失败（exit $LASTEXITCODE）"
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
