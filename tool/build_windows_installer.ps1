# 构建 Windows release，并打包成 Inno Setup 安装程序（dist\zhaomu-todo-<版本>-windows-setup.exe）。
# 用法：在 todo/ 目录下执行
#   powershell -ExecutionPolicy Bypass -File tool/build_windows_installer.ps1
# 依赖：Flutter 3.50+、Visual Studio「使用 C++ 的桌面开发」、Inno Setup 6（ISCC.exe）。
$ErrorActionPreference = 'Stop'

Push-Location (Join-Path $PSScriptRoot '..')
try {
    $match = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+?[0-9]*' |
        Select-Object -First 1
    if (-not $match) { throw 'pubspec.yaml 里找不到 version' }
    $version = $match.Matches[0].Groups[1].Value

    $iscc = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if (-not $iscc) {
        $iscc = @(
            "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
            "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
            "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    }
    if (-not $iscc) { throw '没找到 Inno Setup 6 的 ISCC.exe，请先安装 Inno Setup 6' }

    flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build windows --release 失败（exit $LASTEXITCODE）"
    }

    & $iscc "/DAppVersion=$version" 'installer\zhaomu_todo.iss'
    if ($LASTEXITCODE -ne 0) {
        throw "Inno Setup 编译失败（exit $LASTEXITCODE）"
    }

    $exe = Join-Path (Get-Location) "dist\zhaomu-todo-$version-windows-setup.exe"
    $file = Get-Item -LiteralPath $exe
    $sizeMb = [math]::Round($file.Length / 1MB, 1)
    Write-Host "已生成：$($file.FullName)（$sizeMb MB）"
} finally {
    Pop-Location
}
