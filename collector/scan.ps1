# 本机环境检测站 · 单次只读采集总控
# 由 server.ps1 按次派生；串行、并发 1、24 s 硬预算，输出 canonical JSON 到 -OutFile。

param(
    [Parameter(Mandatory = $true)][string]$Root,
    [Parameter(Mandatory = $true)][string]$ScanId,
    [Parameter(Mandatory = $true)][string]$OutFile
)

$ErrorActionPreference = 'Stop'
$script:sw = [Diagnostics.Stopwatch]::StartNew()
$script:degraded = $false
$script:degradedSteps = New-Object System.Collections.Generic.List[string]

. (Join-Path $PSScriptRoot 'collectors.ps1')
. (Join-Path $PSScriptRoot 'derive.ps1')

function Test-Budget {
    param([string]$Stage)
    if ($script:sw.ElapsedMilliseconds -gt 24000) {
        $script:degraded = $true
        $script:degradedSteps.Add(('阶段超时跳过：{0}（24 s 硬预算）' -f $Stage))
        return $false
    }
    return $true
}

$detectedAt = [DateTimeOffset]::Now.ToString('yyyy-MM-ddTHH:mm:sszzz', [Globalization.CultureInfo]::InvariantCulture)
$data = New-EmptyCanonicalData
$data.meta.detectedAt = $detectedAt

$cpuSample1 = $null
$cpuSample2 = $null
$sampleTime = $null
$hostsInfo = @{ count = $null; commonLocalCount = 0; hasCommonLocal = $false }
$totalGB = $null
$initialAvailableGB = $null

# 阶段 1：系统级 WMI/CIM + 注册表（每项独立 try/catch）
if (Test-Budget '系统级 WMI/CIM') {
    $cpus = @(Get-CimSafe 'Win32_Processor' @('Name', 'NumberOfCores', 'NumberOfLogicalProcessors'))
    if ($cpus.Count -gt 0) {
        $names = @($cpus | ForEach-Object { $_.Name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($names.Count -gt 0) { $data.hardware.cpu.model = ($names -join '; ') }
        $coreSum = $null
        $threadSum = $null
        foreach ($c in $cpus) {
            $v = To-NullableInt $c.NumberOfCores
            if ($null -ne $v) { $coreSum = [int]($coreSum + $v) }
            $v = To-NullableInt $c.NumberOfLogicalProcessors
            if ($null -ne $v) { $threadSum = [int]($threadSum + $v) }
        }
        $data.hardware.cpu.cores = $coreSum
        $data.hardware.cpu.threads = $threadSum
    }

    $csList = @(Get-CimSafe 'Win32_ComputerSystem' @('TotalPhysicalMemory'))
    if ($csList.Count -gt 0 -and $null -ne $csList[0].TotalPhysicalMemory) {
        $totalGB = Round-Number ([double]$csList[0].TotalPhysicalMemory / [Math]::Pow(1024.0, 3)) 2
        $data.hardware.memory.totalGB = $totalGB
    }

    $osList = @(Get-CimSafe 'Win32_OperatingSystem' @('Caption', 'BuildNumber', 'OSArchitecture', 'LastBootUpTime', 'FreePhysicalMemory'))
    if ($osList.Count -gt 0) {
        $os = $osList[0]
        $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $displayVersion = Get-RegistryValue $regPath 'DisplayVersion'
        $currentBuild = Get-RegistryValue $regPath 'CurrentBuild'
        $ubr = Get-RegistryValue $regPath 'UBR'
        $productName = Get-RegistryValue $regPath 'ProductName'

        $name = $os.Caption
        if (-not [string]::IsNullOrWhiteSpace($displayVersion)) {
            $name = ('{0}（DisplayVersion {1}' -f $name, $displayVersion)
            if (-not [string]::IsNullOrWhiteSpace($currentBuild)) {
                $name += ('；Build {0}' -f $currentBuild)
                if (-not [string]::IsNullOrWhiteSpace($ubr)) { $name += ('.{0}' -f $ubr) }
            }
            $name += '）'
        }
        if (-not [string]::IsNullOrWhiteSpace($productName) -and
            $name -match 'Windows 11' -and $productName -match 'Windows 10') {
            $name += ('；注册表 ProductName 原文：{0}' -f $productName)
        }
        $data.system.os.name = if ([string]::IsNullOrWhiteSpace($name)) { $null } else { $name.Trim() }

        $buildBase = $os.BuildNumber
        if ([string]::IsNullOrWhiteSpace($buildBase)) { $buildBase = $currentBuild }
        if (-not [string]::IsNullOrWhiteSpace($buildBase)) {
            $data.system.os.build = if (-not [string]::IsNullOrWhiteSpace($ubr)) { ('{0}.{1}' -f $buildBase, $ubr) } else { [string]$buildBase }
        }

        $arch = [string]$os.OSArchitecture
        if ($arch -match '64') { $data.system.architecture = '64 位' }
        elseif ($arch -match '32') { $data.system.architecture = '32 位' }

        if ($null -ne $os.LastBootUpTime) {
            $mins = [Math]::Floor(((Get-Date) - $os.LastBootUpTime).TotalMinutes)
            if ($mins -lt 0) { $mins = 0 }
            $data.system.uptimeMinutes = [int]$mins
        }
        if ($null -ne $os.FreePhysicalMemory) {
            $initialAvailableGB = Round-Number ([double]$os.FreePhysicalMemory * 1024.0 / [Math]::Pow(1024.0, 3)) 2
        }
    }

    $gpuList = @(Get-CimSafe 'Win32_VideoController' @('Name', 'AdapterRAM', 'DriverVersion'))
    $gpus = New-Object System.Collections.Generic.List[object]
    foreach ($g in $gpuList) {
        $gName = $g.Name
        $isVirtual = ($null -ne $gName -and $gName -match 'Virtual|GameViewer|Osmium|Microsoft Basic Render')
        $ramGB = $null
        if ($null -ne $g.AdapterRAM -and [double]$g.AdapterRAM -gt 0) {
            $ramGB = Round-Number ([double]$g.AdapterRAM / [Math]::Pow(1024.0, 3)) 2
        }
        $gpus.Add([ordered]@{
            name          = $gName
            adapterRAMGB  = $ramGB
            isVirtual     = [bool]$isVirtual
            note          = 'WMI 口径，仅供参考'
        })
    }
    $data.hardware.gpus = @($gpus.ToArray())

    $diskList = @(Get-CimSafe 'Win32_LogicalDisk' @('DeviceID', 'Size', 'FreeSpace') 'DriveType=3')
    $disks = New-Object System.Collections.Generic.List[object]
    foreach ($d in $diskList) {
        $dTotal = if ($null -ne $d.Size) { Round-Number ([double]$d.Size / [Math]::Pow(1024.0, 3)) 2 } else { $null }
        $dFree = if ($null -ne $d.FreeSpace) { Round-Number ([double]$d.FreeSpace / [Math]::Pow(1024.0, 3)) 2 } else { $null }
        $usedPct = $null
        if ($null -ne $dTotal -and $null -ne $dFree -and $dTotal -gt 0) {
            $usedPct = Round-Number (($dTotal - $dFree) / $dTotal * 100.0) 1
        }
        $disks.Add([ordered]@{
            drive       = $d.DeviceID
            totalGB     = $dTotal
            freeGB      = $dFree
            usedPercent = $usedPct
        })
    }
    $data.hardware.disks = @($disks.ToArray())
}

# 阶段 2：CPU / 内存两次采样（间隔 >= 1 s，与内存占用率同一时刻）
if (Test-Budget 'CPU/内存两次采样') {
    $snap = Get-SamplingSnapshot
    $cpuSample1 = $snap.cpuSample1
    $cpuSample2 = $snap.cpuSample2
    $sampleTime = $snap.sampleTime
    $data.system.cpuUsagePercent = $snap.cpuUsage
    $avail = $snap.availableGB
    if ($null -eq $avail) { $avail = $initialAvailableGB }
    $data.hardware.memory.availableGB = $avail
    if ($null -ne $avail -and $null -ne $totalGB -and $totalGB -gt 0) {
        $data.hardware.memory.availablePercent = Round-Number ($avail / $totalGB * 100.0) 1
        $data.system.memoryUsagePercent = Round-Number (($totalGB - $avail) / $totalGB * 100.0) 1
    }
}

# 阶段 3：分辨率与缩放
if (Test-Budget '分辨率与缩放') {
    $displays = @(Get-DisplayList)
    if ($displays.Count -eq 0) {
        $monitors = @(Get-CimSafe 'Win32_DesktopMonitor' @('Name', 'ScreenWidth', 'ScreenHeight'))
        $dpi = To-NullableInt (Get-RegistryValue 'HKCU:\Control Panel\Desktop' 'AppliedDPI')
        $scaling = $null
        if ($null -ne $dpi -and $dpi -gt 0) { $scaling = Round-Number ($dpi * 100.0 / 96.0) 0 }
        foreach ($m in $monitors) {
            $res = $null
            if ($null -ne $m.ScreenWidth -and $null -ne $m.ScreenHeight -and $m.ScreenWidth -gt 0) {
                $res = ('{0} × {1}' -f $m.ScreenWidth, $m.ScreenHeight)
            }
            $displays += [ordered]@{
                name           = $m.Name
                resolution     = $res
                scalingPercent = $scaling
                isPrimary      = $null
            }
        }
    }
    $data.hardware.displays = @($displays)
}

# 阶段 4：版本命令（串行，累计命令耗时 > 8 s 跳过剩余项）
if (Test-Budget '版本命令') {
    $cmdWatch = [Diagnostics.Stopwatch]::StartNew()
    $devSpecs = @(
        @{ name = 'Node';   exe = 'node.exe';  args = @('--version'); preferStderr = $false }
        @{ name = 'Python'; exe = 'python.exe'; args = @('--version'); preferStderr = $false }
        @{ name = 'Git';    exe = 'git.exe';    args = @('--version'); preferStderr = $false }
        @{ name = 'Rust';   exe = 'rustc.exe';  args = @('--version'); preferStderr = $false }
        @{ name = 'Java';   exe = 'java.exe';   args = @('-version');  preferStderr = $true }
        @{ name = 'Go';     exe = 'go.exe';     args = @('version');   preferStderr = $false }
        @{ name = 'Docker'; exe = 'docker.exe'; args = @('--version'); preferStderr = $false }
        @{ name = 'Bun';    exe = 'bun.exe';    args = @('--version'); preferStderr = $false }
    )
    $devtools = New-Object System.Collections.Generic.List[object]
    foreach ($spec in $devSpecs) {
        if ($cmdWatch.ElapsedMilliseconds -gt 8000 -or -not (Test-Budget ('版本命令：' + $spec.name))) {
            $script:degraded = $true
            $script:degradedSteps.Add('版本命令累计耗时超过 8 s 或进入 24 s 预算，跳过剩余版本命令')
            break
        }
        $exePath = Find-Executable $spec.exe
        $ver = $null
        if ($null -ne $exePath) {
            $ver = Invoke-ReadOnlyCommand -Exe $exePath -Arguments $spec.args -TimeoutMs 3000 -PreferStderr:$spec.preferStderr
        }
        $devtools.Add([ordered]@{ name = $spec.name; version = $ver; path = $exePath })
    }
    $data.devtools = @($devtools.ToArray())

    $pkgSpecs = @(
        @{ name = 'npm';  exe = 'npm.cmd';  args = @('--version'); preferStderr = $false }
        @{ name = 'pnpm'; exe = 'pnpm.cmd'; args = @('--version'); preferStderr = $false }
        @{ name = 'cargo';exe = 'cargo.exe';args = @('--version'); preferStderr = $false }
    )
    $pkgs = New-Object System.Collections.Generic.List[object]
    foreach ($spec in $pkgSpecs) {
        if ($cmdWatch.ElapsedMilliseconds -gt 8000 -or -not (Test-Budget ('版本命令：' + $spec.name))) {
            $script:degraded = $true
            $script:degradedSteps.Add('版本命令累计耗时超过 8 s 或进入 24 s 预算，跳过剩余包管理器')
            break
        }
        $exePath = $null
        if ($spec.name -eq 'pnpm') {
            $exePath = Find-Executable 'pnpm.cmd'
            if ($null -eq $exePath) { $exePath = Find-Executable 'pnpm.exe' }
        } else {
            $exePath = Find-Executable $spec.exe
        }
        $ver = $null
        if ($null -ne $exePath) {
            $ver = Invoke-ReadOnlyCommand -Exe $exePath -Arguments $spec.args -TimeoutMs 3000 -PreferStderr:$spec.preferStderr
        }
        $pkgs.Add([ordered]@{ name = $spec.name; version = $ver; path = $exePath })
    }

    if ($cmdWatch.ElapsedMilliseconds -le 8000 -and (Test-Budget '版本命令：pip')) {
        $pipPath = Find-Executable 'pip.exe'
        $pipVer = $null
        if ($null -ne $pipPath) {
            $pipVer = Invoke-ReadOnlyCommand -Exe $pipPath -Arguments @('--version') -TimeoutMs 3000
        } else {
            $pyPath = Find-Executable 'python.exe'
            if ($null -ne $pyPath) {
                $pipVer = Invoke-ReadOnlyCommand -Exe $pyPath -Arguments @('-m', 'pip', '--version') -TimeoutMs 3000
                $pipPath = $pyPath
            }
        }
        $pkgs.Add([ordered]@{ name = 'pip'; version = $pipVer; path = $pipPath })
    } else {
        $script:degraded = $true
        $script:degradedSteps.Add('版本命令累计耗时超过 8 s 或进入 24 s 预算，跳过 pip')
        $pkgs.Add([ordered]@{ name = 'pip'; version = $null; path = $null })
    }
    $data.packageManagers = @($pkgs.ToArray())
}

# 阶段 5：浏览器文件版本属性（不启动浏览器）
if (Test-Budget '浏览器') {
    $data.browsers = @(Get-BrowserList)
}

# 阶段 6：网络（代理状态、仅端口数字、白名单端口与进程名、hosts 条数、环境变量名）
if (Test-Budget '网络') {
    $inetKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $proxyEnable = Get-RegistryValue $inetKey 'ProxyEnable'
    if ($null -ne $proxyEnable) {
        $data.network.proxyEnabled = ([int]$proxyEnable -eq 1)
    }
    $proxyServer = Get-RegistryValue $inetKey 'ProxyServer'
    if (-not [string]::IsNullOrWhiteSpace($proxyServer)) {
        $ports = @([regex]::Matches([string]$proxyServer, ':\d+') | ForEach-Object { $_.Value.Substring(1) })
        if ($ports.Count -gt 0) { $data.network.proxyPort = ($ports -join ',') }
    }
    $data.network.listeningPorts = @(Get-ListeningPorts)
    $data.network.envVarNames = @(Get-ProxyEnvVarNames)
    $hostsInfo = Get-HostsInfo
    $data.network.hostsRuleCount = $hostsInfo.count
}

# 阶段 7：AI 工具（仅存在性与目录位置）
if (Test-Budget 'AI 工具') {
    $ai = Get-AiToolsInfo
    $data.aiTools.agents = @($ai.agents)
    $data.aiTools.configDirs = @($ai.configDirs)
    $data.aiTools.skillDirs = @($ai.skillDirs)
}

# 阶段 8：推导 limits、计算 warnings
if (Test-Budget '推导与告警') {
    $limits = deriveLimits $data
    $data.limits.summary = $limits.summary
    $data.limits.parallelAdvice = $limits.parallelAdvice
    $data.warnings = @(Get-Warnings -Data $data -CpuSample1 $cpuSample1 -CpuSample2 $cpuSample2 -HostsInfo $hostsInfo)
}

$ui = [ordered]@{
    sampleTime     = $sampleTime
    elapsedMs      = [int]$script:sw.ElapsedMilliseconds
    degraded       = [bool]$script:degraded
    degradedSteps  = @($script:degradedSteps.ToArray())
    exportTargets  = @(Get-ExportTargets)
}
$envelope = [ordered]@{
    scanId = $ScanId
    data   = $data
    ui     = $ui
}

Write-AtomicUtf8NoBom -Target $OutFile -Text (ConvertTo-CanonicalJson $envelope)
exit 0
