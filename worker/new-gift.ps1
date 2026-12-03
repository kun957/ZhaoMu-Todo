# 生成一个「朋友兑换码」，并写进 D1。
#
# 两种用法：
#   powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Days 30 -Note "给老王"
#   powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Permanent -Note "给家人"
#   powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Days 7 -Local
#   powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Permanent -DryRun   # 只看码
#
# 一个码只能用一次：对方在 App 的「设置 → 云同步 → 兑换码」里输入，
# 核销后立刻作废。想给同一个人续两次，就生成两个码。
#
# 到期时间从「max(现在, 当前到期)」起算：还没到期就续，剩余天数顺延。
# 永久码写成 2100-01-01，客户端显示「专业版 · 永久」。
param(
    [int]$Days = 30,
    [switch]$Permanent,
    [string]$Note = '',
    [switch]$Local,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

if (-not $Permanent -and ($Days -lt 1 -or $Days -gt 3650)) {
    throw "天数要在 1 到 3650 之间（收到 $Days）；或者传 -Permanent 生成永久码"
}

# 去掉 0/O/1/I 这些容易看错的字符。
$alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = New-Object byte[] 24
$rng.GetBytes($bytes)
$raw = -join ($bytes | ForEach-Object { $alphabet[$_ % $alphabet.Length] })

$code = ($raw -replace '(.{4})', '$1-').TrimEnd('-')

# 服务端按「去掉连字符、转大写」后的串算 SHA-256，这里必须用同一个口径：
# 用户输入时带不带连字符都能识别。
$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($raw)) | ForEach-Object { $_.ToString('x2') })

$daysValue = if ($Permanent) { 0 } else { $Days }
$permanentValue = if ($Permanent) { 1 } else { 0 }
$safeNote = $Note.Replace("'", "''")
$now = [int][double]::Parse((Get-Date -UFormat %s))
$sql = "INSERT INTO redeem_codes (code_hash, days, permanent, note, created_at) VALUES ('$hash', $daysValue, $permanentValue, '$safeNote', $now);"

try { Set-Clipboard -Value $code } catch { }

$duration = if ($Permanent) { '永久' } else { "$Days 天" }

Write-Host ""
Write-Host "================ 朋友兑换码 =================" -ForegroundColor Cyan
Write-Host "  $code" -ForegroundColor Yellow
Write-Host "  时长：$duration" -ForegroundColor Gray
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "已经复制到剪贴板，直接粘贴发给对方就行。"
Write-Host "只显示这一次；一个码只能用一次。"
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
        throw '写入 D1 失败，兑换码没有生效'
    }
} finally {
    Pop-Location
}

Write-Host "已写入 D1（$duration，备注：$(if ($Note) { $Note } else { '无' })）" -ForegroundColor Green
