# 生成一个一次性邀请码，并写进 D1。
#
# 用法（在 todo/worker 目录）：
#   powershell -ExecutionPolicy Bypass -File new-invite.ps1 -Note "给老王"
#   powershell -ExecutionPolicy Bypass -File new-invite.ps1 -Note "测试" -Local
#   powershell -ExecutionPolicy Bypass -File new-invite.ps1 -DryRun      # 只看码，不写库
#
# 每个码只能创建一份同步空间，用掉就作废；要再加人，再生成一个新的。
param(
    [string]$Note = '',
    [switch]$Local,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = New-Object byte[] 24
$rng.GetBytes($bytes)
$raw = -join ($bytes | ForEach-Object { $alphabet[$_ % $alphabet.Length] })

$code = ($raw -replace '(.{4})', '$1-').TrimEnd('-')
$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($raw)) | ForEach-Object { $_.ToString('x2') })

$safeNote = $Note.Replace("'", "''")
$now = [int][double]::Parse((Get-Date -UFormat %s))
$sql = "INSERT INTO invite_codes (code_hash, note, created_at) VALUES ('$hash', '$safeNote', $now);"

try { Set-Clipboard -Value $code } catch { }

Write-Host ""
Write-Host "================ 一次性邀请码 ================" -ForegroundColor Cyan
Write-Host "  $code" -ForegroundColor Yellow
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "已经复制到剪贴板，直接粘贴发给对方就行。"
Write-Host "只显示这一次；一个码只能创建一份同步空间。"
Write-Host ""

if ($DryRun) {
    Write-Host "（DryRun：没有写数据库）" -ForegroundColor Yellow
    return
}

$target = if ($Local) { '--local' } else { '--remote' }
Push-Location $PSScriptRoot
try {
    $result = npx wrangler d1 execute qingdan-sync $target --command $sql --json 2>&1
    if ($LASTEXITCODE -ne 0) {
        $result | Select-Object -Last 15
        throw '写入 D1 失败，邀请码没有生效'
    }
} finally {
    Pop-Location
}

Write-Host "已写入 D1（备注：$(if ($Note) { $Note } else { '无' })）" -ForegroundColor Green