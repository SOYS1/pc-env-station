# 本机环境检测站 · 本地 HTTP 宿主（仅 127.0.0.1，PowerShell 5.1 + .NET TcpListener）
# 零安装、零外部依赖、非管理员可用；页面关闭 /api/bye 或 120 s 无请求即退出。

param(
    [Parameter(Mandatory = $true)][string]$Root,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
$script:Root = [IO.Path]::GetFullPath($Root)
$script:WebDir = [IO.Path]::Combine($script:Root, 'web')
$script:ScanScript = [IO.Path]::Combine($script:Root, 'collector', 'scan.ps1')
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:ReadOnlyMethod = '只读查询（WMI/CIM、注册表读、文件存在性判断、版本命令、系统性能计数器）'
$script:Csp = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'"

. ([IO.Path]::Combine($script:Root, 'collector', 'derive.ps1'))

$script:Token = ''
$script:LastScan = $null
$script:ScanProc = $null
$script:ByeRequested = $false

function Write-TextResponse {
    param(
        $Stream,
        [int]$Status,
        [string]$ContentType,
        [string]$Body,
        [string[]]$ExtraHeaders = @()
    )
    $phrase = switch ($Status) {
        200 { 'OK' }
        204 { 'No Content' }
        400 { 'Bad Request' }
        403 { 'Forbidden' }
        404 { 'Not Found' }
        409 { 'Conflict' }
        500 { 'Internal Server Error' }
        default { 'OK' }
    }
    $bytes = if ($Status -eq 204) { New-Object byte[] 0 } else { $script:Utf8NoBom.GetBytes([string]$Body) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("HTTP/1.1 $Status $phrase`r`n")
    [void]$sb.Append("Content-Type: $ContentType`r`n")
    [void]$sb.Append("Content-Length: $($bytes.Length)`r`n")
    [void]$sb.Append("Connection: close`r`n")
    [void]$sb.Append("Cache-Control: no-store`r`n")
    [void]$sb.Append("X-Content-Type-Options: nosniff`r`n")
    foreach ($h in $ExtraHeaders) { [void]$sb.Append($h + "`r`n") }
    [void]$sb.Append("`r`n")
    $headBytes = $script:Utf8NoBom.GetBytes($sb.ToString())
    $Stream.Write($headBytes, 0, $headBytes.Length)
    if ($bytes.Length -gt 0) { $Stream.Write($bytes, 0, $bytes.Length) }
    $Stream.Flush()
}

function Write-JsonResponse {
    param($Stream, [int]$Status, [object]$Payload)
    $text = ConvertTo-Json -InputObject $Payload -Depth 8
    Write-TextResponse $Stream $Status 'application/json; charset=utf-8' $text
}

function Read-HttpRequest {
    param($Stream)
    $buf = New-Object System.Collections.Generic.List[byte]
    $tmp = New-Object byte[] 1024
    $headerEnd = -1
    while ($buf.Count -lt 8192) {
        $read = $Stream.Read($tmp, 0, $tmp.Length)
        if ($read -le 0) { break }
        for ($i = 0; $i -lt $read; $i++) { $buf.Add($tmp[$i]) }
        $n = $buf.Count
        if ($n -ge 4) {
            for ($i = 0; $i -le $n - 4; $i++) {
                if ($buf[$i] -eq 13 -and $buf[$i + 1] -eq 10 -and $buf[$i + 2] -eq 13 -and $buf[$i + 3] -eq 10) {
                    $headerEnd = $i + 4
                    break
                }
            }
            if ($headerEnd -ge 0) { break }
        }
    }
    if ($headerEnd -lt 0) { return $null }
    $headerText = [Text.Encoding]::ASCII.GetString($buf.ToArray(), 0, $headerEnd)
    $lines = $headerText -split "`r`n"
    $requestLine = $lines[0].Split(' ')
    if ($requestLine.Count -lt 2) { return $null }
    $headers = @{}
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $colon = $lines[$i].IndexOf(':')
        if ($colon -lt 1) { continue }
        $k = $lines[$i].Substring(0, $colon).Trim().ToLowerInvariant()
        $headers[$k] = $lines[$i].Substring($colon + 1).Trim()
    }
    $bodyBytes = New-Object byte[] 0
    $len = 0
    if ($headers.ContainsKey('content-length')) {
        if (-not [int]::TryParse($headers['content-length'], [ref]$len)) { return $null }
        if ($len -lt 0 -or $len -gt 16384) { return @{ tooLarge = $true } }
    }
    if ($len -gt 0) {
        $bodyBytes = New-Object byte[] $len
        $copy = [Math]::Min(($buf.Count - $headerEnd), $len)
        for ($i = 0; $i -lt $copy; $i++) { $bodyBytes[$i] = $buf[$headerEnd + $i] }
        $off = $copy
        while ($off -lt $len) {
            $r = $Stream.Read($bodyBytes, $off, $len - $off)
            if ($r -le 0) { break }
            $off += $r
        }
        if ($off -lt $len) { return $null }
    }
    return @{
        method  = $requestLine[0].ToUpperInvariant()
        path    = $requestLine[1]
        headers = $headers
        body    = $script:Utf8NoBom.GetString($bodyBytes)
    }
}

function Stop-ScanProcess {
    if ($null -ne $script:ScanProc) {
        try { if (-not $script:ScanProc.HasExited) { $script:ScanProc.Kill(); $script:ScanProc.WaitForExit(300) | Out-Null } } catch { }
        try { $script:ScanProc.Dispose() } catch { }
        $script:ScanProc = $null
    }
}

function New-DegradedEnvelope {
    param([string]$ScanId, [string]$Message)
    $data = New-EmptyCanonicalData
    return [ordered]@{
        scanId = $ScanId
        data   = $data
        ui     = [ordered]@{
            sampleTime    = $null
            elapsedMs     = 24000
            degraded      = $true
            degradedSteps = @($Message)
            exportTargets = @(Get-ExportTargets)
        }
    }
}

function Invoke-Scan {
    param([string]$ScanId)
    Stop-ScanProcess
    $outFile = [IO.Path]::Combine($env:TEMP, 'pc-env-station-scan-' + [guid]::NewGuid().ToString('N') + '.json')
    $result = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script:ScanScript +
            '" -Root "' + $script:Root + '" -ScanId "' + $ScanId + '" -OutFile "' + $outFile + '"'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $p = New-Object System.Diagnostics.Process
        $p.StartInfo = $psi
        if (-not $p.Start()) { throw 'collector start failed' }
        $script:ScanProc = $p
        $exited = $p.WaitForExit(24000)
        if (-not $exited) {
            try { $p.Kill(); $p.WaitForExit(300) | Out-Null } catch { }
            Stop-ScanProcess
            $result = New-DegradedEnvelope $ScanId '采集超过 24 s 硬超时，已终止，未完成项未检测到'
        } else {
            Stop-ScanProcess
            if ([IO.File]::Exists($outFile)) {
                $text = [IO.File]::ReadAllText($outFile, $script:Utf8NoBom)
                $result = ConvertFrom-Json $text
            } else {
                $result = New-DegradedEnvelope $ScanId '采集进程未返回结果，未完成项未检测到'
            }
        }
    } catch {
        Stop-ScanProcess
        $result = New-DegradedEnvelope $ScanId '采集进程启动或执行失败，未完成项未检测到'
    } finally {
        try { if ([IO.File]::Exists($outFile)) { [IO.File]::Delete($outFile) } } catch { }
    }
    return $result
}

function Test-RequestToken {
    param([object]$Body)
    if ($null -eq $Body) { return $false }
    $t = $Body.token
    if ($null -eq $t) { return $false }
    return ([string]$t -ceq $script:Token)
}

function Apply-ManualLimits {
    param([object]$Body)
    $data = $script:LastScan.data
    $autoSummary = $script:LastScan.autoSummary
    $autoParallel = $script:LastScan.autoParallelAdvice
    # 每次导出先回到自动推导原文，避免重复叠加「【手动调整】」
    $data.limits.summary = $autoSummary
    $data.limits.parallelAdvice = $autoParallel
    $ml = $Body.manualLimits
    if ($null -ne $ml) {
        if ($null -ne $ml.summary -and -not [string]::IsNullOrWhiteSpace([string]$ml.summary)) {
            $data.limits.summary = '【手动调整】' + [string]$ml.summary
        }
        if ($null -ne $ml.parallelAdvice -and -not [string]::IsNullOrWhiteSpace([string]$ml.parallelAdvice)) {
            $data.limits.parallelAdvice = '【手动调整】' + [string]$ml.parallelAdvice
        }
    }
    $script:LastScan.data = $data
    return $data
}

function Invoke-Export {
    param($Stream, [object]$Body)
    if ($null -eq $script:LastScan) {
        Write-JsonResponse $Stream 400 ([ordered]@{ error = '请先完成一次检测' })
        return
    }
    $scanId = [string]$Body.scanId
    if ([string]::IsNullOrWhiteSpace($scanId) -or $scanId -cne $script:LastScan.scanId) {
        Write-JsonResponse $Stream 400 ([ordered]@{ error = 'scanId 与本次缓存结果不匹配' })
        return
    }
    $format = [string]$Body.format
    if ($format -notin @('md', 'json', 'both')) {
        Write-JsonResponse $Stream 400 ([ordered]@{ error = 'format 仅支持 md / json / both' })
        return
    }
    $confirm = ($Body.confirmOverwrite -eq $true)
    $targets = @(Get-ExportTargets)
    $selected = @($targets | Where-Object { $format -eq 'both' -or $_.format -eq $format })
    $conflicts = @($selected | Where-Object { $_.exists })
    if ($conflicts.Count -gt 0 -and -not $confirm) {
        Write-JsonResponse $Stream 409 ([ordered]@{
            error   = '目标文件已存在，需确认覆盖'
            targets = @($conflicts | ForEach-Object { [ordered]@{ format = $_.format; path = $_.path; exists = $true } })
        })
        return
    }

    $data = Apply-ManualLimits $Body
    $mdText = Render-ProfileMarkdown $data
    $jsonText = ConvertTo-CanonicalJson $data
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $written = New-Object System.Collections.Generic.List[object]
    foreach ($t in $selected) {
        $text = if ($t.format -eq 'md') { $mdText } else { $jsonText }
        Write-AtomicUtf8NoBom -Target $t.path -Text $text
        $written.Add([ordered]@{ path = $t.path; bytes = [int]$utf8.GetByteCount($text) })
    }
    Write-JsonResponse $Stream 200 ([ordered]@{ written = @($written.ToArray()); data = $data })
}

function Handle-Request {
    param($Stream, [object]$Req, [int]$Port)
    $expectedHost = '127.0.0.1:' + $Port
    $hostHeader = $Req.headers['host']
    if ($hostHeader -and $hostHeader.ToLowerInvariant() -ne $expectedHost) {
        Write-TextResponse $Stream 403 'application/json; charset=utf-8' '{"error":"禁止跨主机访问"}'
        return
    }
    $origin = $Req.headers['origin']
    if ($origin -and $origin.ToLowerInvariant() -ne ('http://' + $expectedHost)) {
        Write-TextResponse $Stream 403 'application/json; charset=utf-8' '{"error":"禁止跨源访问"}'
        return
    }
    $fetchSite = $Req.headers['sec-fetch-site']
    if ($fetchSite -and $fetchSite.ToLowerInvariant() -eq 'cross-site') {
        Write-TextResponse $Stream 403 'application/json; charset=utf-8' '{"error":"禁止跨站访问"}'
        return
    }

    $path = $Req.path.Split('?')[0]
    if ($Req.method -eq 'GET') {
        $staticMap = @{
            '/'          = @{ file = 'index.html'; mime = 'text/html; charset=utf-8' }
            '/style.css' = @{ file = 'style.css';  mime = 'text/css; charset=utf-8' }
            '/app.js'    = @{ file = 'app.js';     mime = 'application/javascript; charset=utf-8' }
        }
        if (-not $staticMap.ContainsKey($path) -or $path -match '\.\.|\\' -or $path -notmatch '^/[a-zA-Z0-9._/-]*$') {
            Write-TextResponse $Stream 204 'application/json; charset=utf-8' ''
            return
        }
        $filePath = [IO.Path]::Combine($script:WebDir, $staticMap[$path].file)
        if (-not [IO.File]::Exists($filePath)) {
            Write-JsonResponse $Stream 500 ([ordered]@{ error = '页面静态资源缺失' })
            return
        }
        $text = [IO.File]::ReadAllText($filePath, $script:Utf8NoBom)
        if ($path -eq '/') {
            $text = $text.Replace('<!--LOCAL_TOKEN-->', $script:Token)
            Write-TextResponse $Stream 200 $staticMap[$path].mime $text @("Content-Security-Policy: $($script:Csp)")
        } else {
            Write-TextResponse $Stream 200 $staticMap[$path].mime $text
        }
        return
    }

    if ($Req.method -ne 'POST' -or $path -notin @('/api/scan', '/api/export', '/api/bye')) {
        Write-TextResponse $Stream 204 'application/json; charset=utf-8' ''
        return
    }

    if ($Req.tooLarge) {
        Write-JsonResponse $Stream 400 ([ordered]@{ error = '请求体超过 16 KiB 上限' })
        return
    }
    $body = $null
    try {
        if (-not [string]::IsNullOrWhiteSpace($Req.body)) { $body = ConvertFrom-Json $Req.body }
    } catch {
        Write-JsonResponse $Stream 400 ([ordered]@{ error = '请求 JSON 格式错误' })
        return
    }
    if (-not (Test-RequestToken $body)) {
        Write-JsonResponse $Stream 403 ([ordered]@{ error = 'token 无效' })
        return
    }

    if ($path -eq '/api/scan') {
        $scanId = [guid]::NewGuid().ToString()
        $envelope = Invoke-Scan $scanId
        $script:LastScan = @{
            scanId             = $scanId
            data               = $envelope.data
            autoSummary        = $envelope.data.limits.summary
            autoParallelAdvice = $envelope.data.limits.parallelAdvice
        }
        Write-JsonResponse $Stream 200 $envelope
        return
    }
    if ($path -eq '/api/export') {
        Invoke-Export $Stream $body
        return
    }
    if ($path -eq '/api/bye') {
        Write-TextResponse $Stream 200 'application/json; charset=utf-8' ''
        $script:ByeRequested = $true
        return
    }
}

# 初始化：生成 token、清理残留握手文件、启动 loopback 监听
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$tokenBytes = New-Object byte[] 32
$rng.GetBytes($tokenBytes)
$script:Token = ([BitConverter]::ToString($tokenBytes)).Replace('-', '').ToLowerInvariant()
$rng.Dispose()

try {
    Get-ChildItem -Path $env:TEMP -Filter 'pc-env-station-*.json' -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } catch { }
    }
} catch { }

$handshakePath = [IO.Path]::Combine($env:TEMP, 'pc-env-station-' + [guid]::NewGuid().ToString('N') + '.json')

$listener = $null
$idle = [Diagnostics.Stopwatch]::StartNew()
try {
    $listener = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port

    $handshake = [ordered]@{ port = [int]$port; token = $script:Token }
    [IO.File]::WriteAllText($handshakePath, (ConvertTo-Json -InputObject $handshake -Compress), $script:Utf8NoBom)
    try {
        $acl = [IO.File]::GetAccessControl($handshakePath)
        $acl.SetAccessRuleProtection($true, $false)
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            [Security.Principal.WindowsIdentity]::GetCurrent().Name, 'FullControl', 'Allow')
        $acl.AddAccessRule($rule)
        [IO.File]::SetAccessControl($handshakePath, $acl)
    } catch { }

    try { $Host.UI.RawUI.WindowTitle = '本机环境检测站 · 关闭即退出' } catch { }
    if (-not $NoBrowser) {
        try { [Diagnostics.Process]::Start('http://127.0.0.1:' + $port + '/') | Out-Null } catch { }
    }

    while (-not $script:ByeRequested) {
        if ($idle.Elapsed.TotalSeconds -ge 120) { break }
        # 同步 accept 前用 Poll 等待 1 s 保留 120 s 空闲退出；避免 BeginAcceptTcpClient 超时丢弃挂起连接
        if (-not $listener.Server.Poll(1000000, [Net.Sockets.SelectMode]::SelectRead)) { continue }
        try {
            $client = $listener.AcceptTcpClient()
        } catch {
            if ($listener.Stopped) { break }
            continue
        }
        try {
            $client.ReceiveTimeout = 5000
            $client.SendTimeout = 5000
            $stream = $client.GetStream()
            $req = Read-HttpRequest $stream
            $idle.Restart()
            if ($null -eq $req) { continue }
            Handle-Request $stream $req $port
        } catch {
            try { Write-TextResponse $stream 500 'application/json; charset=utf-8' '{"error":"宿主级错误"}' } catch { }
        } finally {
            try { $client.Close() } catch { }
        }
    }
} finally {
    Stop-ScanProcess
    if ($null -ne $listener) {
        try { $listener.Stop(); $listener.Close() } catch { }
    }
    try { if ([IO.File]::Exists($handshakePath)) { [IO.File]::Delete($handshakePath) } } catch { }
}
