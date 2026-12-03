# 生成一个专业版兑换码，并写进 D1。
#
# 用法（在 todo/worker 目录）：
#   powershell -ExecutionPolicy Bypass -File new-redeem.ps1 -Days 30 -Note "给老王"
#   powershell -ExecutionPolicy Bypass -File new-redeem.ps1 -Days 365 -Note "年付"
#   powershell -ExecutionPolicy Bypass -File new-redeem.ps1 -Days 30 -Local
#   powershell -ExecutionPolicy Bypass -File new-redeem.ps1 -Days 30 -DryRun   # 只看码
#
# 一个码只能用一次：用户在 App 的「续费 / 兑换码」里输入，核销后立刻作废。
# 想给同一个人续两次，就生成两个码。
param(
    [int]$Days = 30,
    [string]$Note = '',
    [switch]$Local,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

if ($Days -lt 1 -or $Days -gt 3650) {
    throw "天数要在 1 到 3650 之间（收到 $Days）"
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

$safeNote = $Note.Replace("'", "''")
$now = [int][double]::Parse((Get-Date -UFormat %s))
$sql = "INSERT INTO redeem_codes (code_hash, days, note, created_at) VALUES ('$hash', $Days, '$safeNote', $now);"

try { Set-Clipboard -Value $code } catch { }

Write-Host ""
Write-Host "================= 专业版兑换码 =================" -ForegroundColor Cyan
Write-Host "  $code" -ForegroundColor Yellow
Write-Host "  时长：$Days 天" -ForegroundColor Gray
Write-Host "==============================================" -ForegroundColor Cyan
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

Write-Host "已写入 D1（天数：$Days，备注：$(if ($Note) { $Note } else { '无' })）" -ForegroundColor Green
