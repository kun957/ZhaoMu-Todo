# 看待核销订单 / 核销一笔订单。
#
# 用法（在 todo/worker 目录）：
#   $env:ADMIN_TOKEN = "你在 wrangler 里配的那个密钥"
#   powershell -ExecutionPolicy Bypass -File confirm-order.ps1 -List
#   powershell -ExecutionPolicy Bypass -File confirm-order.ps1 -Order AB12CD
#
# -Order 既可以是订单号（uuid），也可以是用户付款备注里那串 6 位短码。
#
# 密钥从环境变量 ADMIN_TOKEN 读；不想每次设也可以直接 -AdminToken 传。
# 服务地址默认从 wrangler.toml 的 routes 里读，读不到就用 -BaseUrl 指定。
param(
    [string]$Order = '',
    [switch]$List,
    [string]$BaseUrl = '',
    [string]$AdminToken = ''
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- 配置

# 本机是 Windows PowerShell 5.1，没有 `??` 空合并运算符，按老写法取环境变量。
if (-not $AdminToken) { $AdminToken = [string]$env:ADMIN_TOKEN }
$AdminToken = $AdminToken.Trim()
if (-not $AdminToken) {
    throw '没有管理密钥：先设 $env:ADMIN_TOKEN，或用 -AdminToken 传'
}

if (-not $BaseUrl) {
    $toml = 'wrangler.toml'
    if (Test-Path $toml) {
        $text = Get-Content $toml -Raw
        $match = [regex]::Match($text, 'pattern\s*=\s*"([^"]+)"')
        if ($match.Success) { $BaseUrl = 'https://' + $match.Groups[1].Value.Trim() }
    }
}
if (-not $BaseUrl) {
    throw '不知道服务地址：用 -BaseUrl https://sync.example.com 指定'
}
$BaseUrl = $BaseUrl.TrimEnd('/')

$headers = @{ 'x-admin-token' = $AdminToken }

function Get-Orders {
    $resp = Invoke-RestMethod -Uri "$BaseUrl/billing/orders" -Method Get -Headers $headers
    return @($resp.orders)
}

function Format-Order($o) {
    $amount = if ([int]$o.amountCents % 100 -eq 0) {
        '¥' + ([int]$o.amountCents / 100)
    } else {
        '¥' + ('{0:N2}' -f ([int]$o.amountCents / 100))
    }
    $state = switch ($o.status) {
        'submitted' { '用户已点「我已付款」' }
        'pending'   { '还没点「我已付款」' }
        default     { $o.status }
    }
    $created = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$o.createdAt).ToLocalTime().ToString('MM-dd HH:mm')
    return [pscustomobject]@{
        短码     = $o.shortCode
        天数     = $o.days
        金额     = $amount
        状态     = $state
        下单时间 = $created
        订单号   = $o.id
    }
}

# ---------------------------------------------------------------- 列表

if ($List -or -not $Order) {
    # 外层再套一次 @()：PS 5.1 里只有一个元素时数组会被自动展开，
    # 直接写 $orders.Count 会拿到 $null，标题就变成「（ 笔）」。
    $orders = @(Get-Orders)
    if ($orders.Count -eq 0) {
        Write-Host '近 48 小时没有待核销订单。' -ForegroundColor Green
        return
    }
    Write-Host ''
    Write-Host "待核销订单（$($orders.Count) 笔）：" -ForegroundColor Cyan
    $orders | ForEach-Object { Format-Order $_ } |
        Format-Table -AutoSize |
        Out-String -Width 200 |
        Write-Host
    Write-Host '核对到账后，用 -Order <短码> 核销。' -ForegroundColor Yellow
    Write-Host ''
    return
}

# ---------------------------------------------------------------- 核销

$target = $Order.Trim()

# 6 位短码先换成订单号：服务端只认 id，短码是给用户抄的。
if ($target.Length -eq 6 -and $target -notmatch '-') {
    $match = Get-Orders | Where-Object { $_.shortCode -eq $target.ToUpper() } | Select-Object -First 1
    if (-not $match) {
        throw "没找到短码 $target 对应的待核销订单（可能已核销或已过期）"
    }
    $target = $match.id
    Write-Host "短码 $Order -> 订单 $target" -ForegroundColor DarkGray
}

$body = @{ orderId = $target } | ConvertTo-Json -Compress
$result = Invoke-RestMethod -Uri "$BaseUrl/billing/confirm" -Method Post -Headers $headers `
    -ContentType 'application/json' -Body $body

if ($result.alreadyPaid) {
    Write-Host ''
    Write-Host '这笔订单之前已经核销过了，没有重复加天数。' -ForegroundColor Yellow
    Write-Host ''
    return
}

$sub = $result.subscription
Write-Host ''
Write-Host '================ 核销成功 ================' -ForegroundColor Green
Write-Host "  订单：$($result.id)"
Write-Host "  短码：$($result.shortCode)"
Write-Host "  天数：+$($result.days)"
if ($sub) {
    Write-Host "  到期：剩余 $($sub.daysLeft) 天（$([DateTimeOffset]::FromUnixTimeMilliseconds([long]$sub.expiresAt).ToLocalTime().ToString('yyyy-MM-dd HH:mm'))）"
}
Write-Host '=========================================' -ForegroundColor Green
Write-Host '用户那边的购买页会在几秒内自动变成「已开通」。' -ForegroundColor Cyan
Write-Host ''
