# 本机环境检测站 · 推导、告警、导出渲染与共享写盘原语
# 由 scan.ps1 与 server.ps1 dot-source 加载；纯函数，不写系统状态。

function New-EmptyCanonicalData {
    return [ordered]@{
        meta = [ordered]@{
            detectedAt = $null
            method     = $script:ReadOnlyMethod
        }
        hardware = [ordered]@{
            cpu = [ordered]@{
                model   = $null
                cores   = $null
                threads = $null
            }
            memory = [ordered]@{
                totalGB         = $null
                availableGB     = $null
                availablePercent = $null
            }
            gpus    = @()
            disks   = @()
            displays = @()
        }
        system = [ordered]@{
            os = [ordered]@{
                name  = $null
                build = $null
            }
            architecture        = $null
            uptimeMinutes       = $null
            cpuUsagePercent     = $null
            memoryUsagePercent  = $null
        }
        devtools        = @()
        packageManagers = @()
        browsers        = @()
        network = [ordered]@{
            proxyEnabled    = $null
            proxyPort       = $null
            listeningPorts  = @()
            envVarNames     = @()
            hostsRuleCount  = $null
        }
        aiTools = [ordered]@{
            agents     = @()
            configDirs = @()
            skillDirs  = @()
        }
        limits = [ordered]@{
            summary        = $null
            parallelAdvice = $null
        }
        warnings = @()
    }
}

function Get-ExportTargets {
    $profileRoot = [Environment]::GetFolderPath('UserProfile')
    $mdPath = [IO.Path]::Combine($profileRoot, 'pc-profile.md')
    $jsonPath = [IO.Path]::Combine($profileRoot, 'pc-profile.json')
    return @(
        [ordered]@{ format = 'md';   path = $mdPath;   exists = [IO.File]::Exists($mdPath) }
        [ordered]@{ format = 'json'; path = $jsonPath; exists = [IO.File]::Exists($jsonPath) }
    )
}

function ConvertTo-CanonicalJson {
    param([object]$Data)
    return (ConvertTo-Json -InputObject $Data -Depth 8)
}

function Write-AtomicUtf8NoBom {
    param([string]$Target, [string]$Text)
    $normalized = ($Text -replace "`r`n", "`n") -replace "`n", "`r`n"
    $tmp = $Target + '.tmp.' + [guid]::NewGuid().ToString('N')
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        [IO.File]::WriteAllText($tmp, $normalized, $utf8)
        if ([IO.File]::Exists($Target)) {
            # .NET Framework 4.x 无 File.Move(src,dst,overwrite)；File.Replace 需显式 backup 路径（$null 在 PS5.1 会绑定为空串）
            $backup = $Target + '.bak.' + [guid]::NewGuid().ToString('N')
            try {
                [IO.File]::Replace($tmp, $Target, $backup)
            } finally {
                try { if ([IO.File]::Exists($backup)) { [IO.File]::Delete($backup) } } catch { }
            }
        } else {
            [IO.File]::Move($tmp, $Target)
        }
    } catch {
        try { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } } catch { }
        throw
    }
}

function deriveLimits {
    param([object]$Data)

    $cores   = $Data.hardware.cpu.cores
    $threads = $Data.hardware.cpu.threads
    $totalGB = $Data.hardware.memory.totalGB
    $availGB = $Data.hardware.memory.availableGB

    $missing = New-Object System.Collections.Generic.List[string]
    if ($null -eq $cores)   { $missing.Add('CPU 核心数') }
    if ($null -eq $threads) { $missing.Add('CPU 线程数') }
    if ($null -eq $totalGB) { $missing.Add('内存总量') }
    if ($null -eq $availGB) { $missing.Add('内存可用量') }
    if ($missing.Count -eq 4) {
        return [ordered]@{ summary = $null; parallelAdvice = $null }
    }

    $missingText = ''
    if ($missing.Count -gt 0) {
        $missingText = ($missing -join '、') + '未检测到，无法给出定量上限；建议先串行执行重任务。'
    }

    $cpuHeavy = $null
    $cpuLight = $null
    if ($null -ne $cores) {
        $cpuHeavy = [int][Math]::Ceiling([double]$cores / 3.0)
        if ($cpuHeavy -lt 1) { $cpuHeavy = 1 }
        if ($cpuHeavy -gt 4) { $cpuHeavy = 4 }
        $cpuLight = [int]$cores
    }

    $memCap = $null
    $memRange = ''
    if ($null -ne $totalGB) {
        if ($totalGB -lt 8) {
            $memCap = 1; $memRange = '<8 GB→1'
        } elseif ($totalGB -lt 16) {
            $memCap = 2; $memRange = '8～16 GB→2'
        } elseif ($totalGB -lt 32) {
            $memCap = 3; $memRange = '16～32 GB→3'
        } else {
            $memCap = $cpuHeavy; $memRange = '≥32 GB→按 CPU 上限（' + $cpuHeavy + '）'
        }
    }

    $mediumSlots = $null
    $heavySlots = $null
    $lightSlots = $null
    if ($null -ne $cpuHeavy -and $null -ne $memCap) {
        $mediumSlots = [Math]::Min($cpuHeavy, $memCap)
        $heavySlots = [Math]::Max(1, [Math]::Floor($mediumSlots / 2))
        if ($null -ne $totalGB -and $totalGB -lt 8) {
            $lightSlots = [Math]::Min($cpuLight, 2)
        } else {
            $lightSlots = $cpuLight
        }
    }

    $cleanup = ''
    $sysDrive = ($env:SystemDrive).TrimEnd('\')
    $sysDiskFreeLow = $false
    foreach ($d in @($Data.hardware.disks)) {
        if ($null -ne $d.drive -and $d.drive.TrimEnd('\').ToUpperInvariant() -eq $sysDrive.ToUpperInvariant() -and
            $null -ne $d.freeGB -and $d.freeGB -lt 10) {
            $sysDiskFreeLow = $true
            break
        }
    }
    if (($null -ne $availGB -and $availGB -lt 2) -or $sysDiskFreeLow) {
        $cleanup = '先清理再开工。'
    }

    $gpuCaution = ''
    $gpus = @($Data.hardware.gpus)
    $physicalGpus = @($gpus | Where-Object { $_ -and $_.isVirtual -eq $false })
    $physicalRamUnknown = $true
    foreach ($g in $physicalGpus) {
        if ($null -ne $g.adapterRAMGB) { $physicalRamUnknown = $false; break }
    }
    if ($physicalGpus.Count -eq 0 -or $physicalRamUnknown) {
        $gpuCaution = '不适合本地大模型推理 / GPU 渲染（无独立显卡或显存按 WMI 口径不可靠，不凭数字下结论）。'
    }

    $tier = ''
    if ($null -ne $totalGB -and $null -ne $cores) {
        if ($totalGB -lt 8 -or $cores -le 4) {
            $tier = '轻量开发机'
        } elseif ($totalGB -lt 32 -and $cores -le 8) {
            $tier = '中等开发机'
        } else {
            $tier = '高性能开发机'
        }
    }

    $summary = ''
    if ($null -ne $cores -and $null -ne $threads -and $null -ne $totalGB -and
        $null -ne $cpuHeavy -and $null -ne $memCap -and $null -ne $heavySlots) {
        $summary = ('{0} 核 {1} 线程 / {2} GB 内存，{3}；按 CPU 1/3 上限（{4}）与内存档位（{5}→{6}）推导，同时运行 {7} 个重任务 + 2～3 个轻任务较稳妥。{8}{9}{10}' -f
            $cores, $threads, $totalGB, $tier, $cpuHeavy, $memRange, $memCap, $heavySlots, $cleanup, $gpuCaution, $missingText)
    } else {
        $summary = ($cleanup + $gpuCaution + $missingText).Trim()
        if ([string]::IsNullOrWhiteSpace($summary)) { $summary = $null }
    }

    $parallelAdvice = ''
    if ($null -ne $mediumSlots -and $null -ne $heavySlots -and $null -ne $lightSlots) {
        $conserve = ($null -ne $totalGB -and $totalGB -lt 16) -or ($heavySlots -eq 1)
        $phrase = if ($conserve) { '不要在这台机器上做' } else { '不建议无节制地做' }
        $badList = '全盘递归扫描、多路并行重编译、同时开多套 IDE + 模拟器 + 浏览器大标签页、本地大模型推理、多容器集群'
        $parallelAdvice = ('最多同时跑 {0} 个中等任务或 {1} 个重任务；轻任务不超过 {2} 个。{3}：{4}。{5}{6}' -f
            $mediumSlots, $heavySlots, $lightSlots, $phrase, $badList, $cleanup, $missingText)
    } else {
        $parallelAdvice = ($cleanup + $missingText).Trim()
        if ([string]::IsNullOrWhiteSpace($parallelAdvice)) { $parallelAdvice = $null }
    }

    return [ordered]@{ summary = $summary; parallelAdvice = $parallelAdvice }
}

function Get-Warnings {
    param(
        [object]$Data,
        [object]$CpuSample1,
        [object]$CpuSample2,
        [object]$HostsInfo
    )
    $warnings = New-Object System.Collections.Generic.List[object]

    # W-01 / W-07：黄色并集口径；系统盘只出 W-07
    $sysDrive = ($env:SystemDrive).TrimEnd('\').ToUpperInvariant()
    $disks = @($Data.hardware.disks)
    for ($i = 0; $i -lt $disks.Count; $i++) {
        $d = $disks[$i]
        if ($null -eq $d.totalGB -or $null -eq $d.freeGB -or $d.totalGB -le 0) { continue }
        $freePct = Round-Number ([double]$d.freeGB / [double]$d.totalGB * 100.0) 1
        $isSys = ($null -ne $d.drive -and $d.drive.TrimEnd('\').ToUpperInvariant() -eq $sysDrive)
        $code = if ($isSys) { 'W-07' } else { 'W-01' }
        $prefix = if ($isSys) { '系统盘' } else { '' }
        $level = $null
        if ($d.freeGB -lt 10 -or $freePct -lt 10) { $level = 'red' }
        elseif (($freePct -ge 10 -and $freePct -lt 20) -or ($d.freeGB -ge 10 -and $d.freeGB -lt 20)) { $level = 'yellow' }
        if ($null -ne $level) {
            $warnings.Add([ordered]@{
                code    = $code
                field   = ('hardware.disks[{0}].freeGB' -f $i)
                level   = $level
                message = ('{0}{1} 剩余 {2} GB（{3}%）；阈值：剩余 < 10 GB 或 < 10% 标红、10%～20% 或 10～20 GB 标黄，建议先清理' -f
                    $prefix, $d.drive, $d.freeGB, $freePct)
            })
        }
    }

    # W-02 内存可用量
    $availGB = $Data.hardware.memory.availableGB
    $availPct = $Data.hardware.memory.availablePercent
    if ($null -ne $availGB -and $null -ne $availPct) {
        $level = $null
        if ($availGB -lt 2 -or $availPct -lt 15) { $level = 'red' }
        elseif ($availGB -lt 4 -or $availPct -lt 25) { $level = 'yellow' }
        if ($null -ne $level) {
            $warnings.Add([ordered]@{
                code    = 'W-02'
                field   = 'hardware.memory.availableGB'
                level   = $level
                message = ('内存可用 {0} GB（{1}%）；阈值：< 2 GB 或 < 15% 标红、< 4 GB 或 < 25% 标黄，建议关闭占用程序' -f
                    $availGB, $availPct)
            })
        }
    }

    # W-03 内存总量
    $totalGB = $Data.hardware.memory.totalGB
    if ($null -ne $totalGB -and $totalGB -lt 8) {
        $warnings.Add([ordered]@{
            code    = 'W-03'
            field   = 'hardware.memory.totalGB'
            level   = 'yellow'
            message = ('物理内存 {0} GB；阈值：< 8 GB 标黄，不建议并行重任务' -f $totalGB)
        })
    }

    # W-04 CPU 两次采样
    if ($null -ne $CpuSample1 -and $null -ne $CpuSample2) {
        $level = $null
        if ($CpuSample1 -ge 85 -and $CpuSample2 -ge 85) { $level = 'red' }
        elseif ($CpuSample1 -ge 70 -and $CpuSample2 -ge 70) { $level = 'yellow' }
        if ($null -ne $level) {
            $warnings.Add([ordered]@{
                code    = 'W-04'
                field   = 'system.cpuUsagePercent'
                level   = $level
                message = ('CPU 两次采样 {0}% / {1}%（当前 {2}%）；阈值：两次均 ≥ 85% 标红、≥ 70% 标黄，机器正忙，重任务请延后' -f
                    $CpuSample1, $CpuSample2, $Data.system.cpuUsagePercent)
            })
        }
    }

    # W-05 开机时长
    $uptime = $Data.system.uptimeMinutes
    if ($null -ne $uptime -and $uptime -gt 10080) {
        $days = [Math]::Floor([double]$uptime / 1440.0)
        $warnings.Add([ordered]@{
            code    = 'W-05'
            field   = 'system.uptimeMinutes'
            level   = 'yellow'
            message = ('已连续开机 {0} 天（{1} 分钟）；阈值：> 7 天（10080 分钟）标黄，建议择机重启' -f $days, $uptime)
        })
    }

    # W-06 hosts 风险摘要（不逐条导出域名）
    $hostsCount = $Data.network.hostsRuleCount
    if ($null -ne $hostsCount -and $hostsCount -ge 100 -and $null -ne $HostsInfo -and $HostsInfo.hasCommonLocal) {
        $warnings.Add([ordered]@{
            code    = 'W-06'
            field   = 'network.hostsRuleCount'
            level   = 'yellow'
            message = ('hosts 有 {0} 条生效规则，其中 {1} 条将 GitHub / Discord / Spotify 等常用域名指向 127.0.0.1；阈值：≥ 100 条且含常用域名本地指向标黄，可能影响 git/GitHub 访问' -f
                $hostsCount, $HostsInfo.commonLocalCount)
        })
    }

    # W-08 核心工具缺失（仅黄色，不视为故障）
    foreach ($tool in @($Data.devtools)) {
        if ($tool.name -ne 'Node' -and $tool.name -ne 'Python' -and $tool.name -ne 'Git') { continue }
        if ($null -eq $tool.version -or $null -eq $tool.path) {
            $warnings.Add([ordered]@{
                code    = 'W-08'
                field   = ('devtools[{0}]' -f $tool.name)
                level   = 'yellow'
                message = ('{0}未检测到（不视为故障；阈值：版本与路径均需存在，实测 version={1}、path={2}）' -f
                    $tool.name,
                    $(if ($null -eq $tool.version) { '未检测到' } else { $tool.version }),
                    $(if ($null -eq $tool.path) { '未检测到' } else { $tool.path }))
            })
        }
    }

    return $warnings.ToArray()
}

function Format-Md {
    param([object]$Value)
    if ($null -eq $Value) { return '未检测到' }
    $s = [string]$Value
    if ([string]::IsNullOrWhiteSpace($s)) { return '未检测到' }
    return $s.Replace("`r`n", ' ').Replace("`n", ' ').Replace('|', '\|')
}

function Format-Uptime {
    param([object]$Minutes)
    if ($null -eq $Minutes) { return '未检测到' }
    $m = [int]$Minutes
    $d = [Math]::Floor($m / 1440)
    $h = [Math]::Floor(($m % 1440) / 60)
    $r = $m % 60
    return ('{0} 天 {1} 小时 {2} 分钟（{3} 分钟）' -f $d, $h, $r, $m)
}

function Render-ProfileMarkdown {
    param([object]$Data)
    $lines = New-Object System.Collections.Generic.List[string]
    $detectedText = $Data.meta.detectedAt
    $displayTime = $detectedText
    try {
        $dt = [DateTimeOffset]::Parse($detectedText)
        $displayTime = $dt.ToString('yyyy-MM-dd HH:mm')
    } catch { }

    $lines.Add('# PC Profile')
    $lines.Add('')
    $lines.Add(('> 检测时间：{0}（本地时间）' -f (Format-Md $displayTime)))
    $lines.Add(('> 检测方式：{0}' -f (Format-Md $Data.meta.method)))
    $lines.Add('> 说明：本机实测，未检测到不推测、未修改系统配置；未检测到项写「未检测到」，对应 JSON 为 null。')
    $lines.Add('')

    # 1. 系统
    $lines.Add('## 1. 系统')
    $lines.Add('')
    $lines.Add('| 项目 | 实测值 |')
    $lines.Add('|---|---|')
    $lines.Add(('| 操作系统 | {0} |' -f (Format-Md $Data.system.os.name)))
    $lines.Add(('| 版本 / 内部版本 | {0} |' -f (Format-Md $Data.system.os.build)))
    $lines.Add(('| 架构 | {0} |' -f (Format-Md $Data.system.architecture)))
    $lines.Add(('| 开机时长 | {0} |' -f (Format-Uptime $Data.system.uptimeMinutes)))
    $cpuSampleNote = ''
    if ($null -ne $Data.system.cpuUsagePercent) { $cpuSampleNote = '（采样时刻 HH:MM 见页面）' }
    $lines.Add(('| 当前 CPU 占用率 | {0}{1} |' -f $(if ($null -eq $Data.system.cpuUsagePercent) { '未检测到' } else { ('{0}%' -f $Data.system.cpuUsagePercent) }), $cpuSampleNote))
    $lines.Add(('| 当前内存占用率 | {0} |' -f $(if ($null -eq $Data.system.memoryUsagePercent) { '未检测到' } else { ('{0}%' -f $Data.system.memoryUsagePercent) })))
    $lines.Add('')

    # 2. 硬件
    $lines.Add('## 2. 硬件')
    $lines.Add('')
    $lines.Add('| 项目 | 实测值 |')
    $lines.Add('|---|---|')
    $cpu = $Data.hardware.cpu
    $cpuLine = if ($null -eq $cpu.model -and $null -eq $cpu.cores -and $null -eq $cpu.threads) { '未检测到' }
        else { ('{0}（{1} 核 / {2} 线程）' -f (Format-Md $cpu.model), (Format-Md $cpu.cores), (Format-Md $cpu.threads)) }
    $lines.Add(('| CPU | {0} |' -f $cpuLine))
    $mem = $Data.hardware.memory
    $lines.Add(('| 内存 | 总量 {0} GB / 可用 {1} GB（可用率 {2}%） |' -f
        (Format-Md $mem.totalGB), (Format-Md $mem.availableGB), (Format-Md $mem.availablePercent)))
    $lines.Add('')
    $lines.Add('| 显示适配器 | 类型 | 显存（GB） | 说明 |')
    $lines.Add('|---|---|---|---|')
    foreach ($g in @($Data.hardware.gpus)) {
        $kind = if ($g.isVirtual -eq $true) { '虚拟' } elseif ($g.isVirtual -eq $false) { '物理' } else { '未检测到' }
        $ram = if ($null -eq $g.adapterRAMGB) { '未检测到' } else { [string]$g.adapterRAMGB }
        $lines.Add(('| {0} | {1} | {2} | {3} |' -f (Format-Md $g.name), $kind, $ram, (Format-Md $g.note)))
    }
    if (@($Data.hardware.gpus).Count -eq 0) { $lines.Add('| 未检测到 | 未检测到 | 未检测到 | 未检测到 |') }
    $lines.Add('')
    $lines.Add('| 盘符 | 总容量（GB） | 剩余空间（GB） | 使用率（%） |')
    $lines.Add('|---|---|---|---|')
    foreach ($d in @($Data.hardware.disks)) {
        $lines.Add(('| {0} | {1} | {2} | {3} |' -f (Format-Md $d.drive), (Format-Md $d.totalGB), (Format-Md $d.freeGB), (Format-Md $d.usedPercent)))
    }
    if (@($Data.hardware.disks).Count -eq 0) { $lines.Add('| 未检测到 | 未检测到 | 未检测到 | 未检测到 |') }
    $lines.Add('')
    $lines.Add('| 显示器 | 分辨率 | 缩放（%） | 主屏 |')
    $lines.Add('|---|---|---|---|')
    foreach ($disp in @($Data.hardware.displays)) {
        $primary = if ($disp.isPrimary -eq $true) { '是' } elseif ($disp.isPrimary -eq $false) { '否' } else { '未检测到' }
        $lines.Add(('| {0} | {1} | {2} | {3} |' -f (Format-Md $disp.name), (Format-Md $disp.resolution), (Format-Md $disp.scalingPercent), $primary))
    }
    if (@($Data.hardware.displays).Count -eq 0) { $lines.Add('| 未检测到 | 未检测到 | 未检测到 | 未检测到 |') }
    $lines.Add('')

    # 3. 开发环境
    $lines.Add('## 3. 开发环境')
    $lines.Add('')
    $lines.Add('| 工具 | 版本 | 路径 |')
    $lines.Add('|---|---|---|')
    foreach ($t in @($Data.devtools)) {
        $lines.Add(('| {0} | {1} | {2} |' -f (Format-Md $t.name), (Format-Md $t.version), (Format-Md $t.path)))
    }
    $lines.Add('')
    $lines.Add('| 包管理器 | 版本 | 路径 |')
    $lines.Add('|---|---|---|')
    foreach ($p in @($Data.packageManagers)) {
        $lines.Add(('| {0} | {1} | {2} |' -f (Format-Md $p.name), (Format-Md $p.version), (Format-Md $p.path)))
    }
    $lines.Add('')

    # 4. 浏览器
    $lines.Add('## 4. 浏览器')
    $lines.Add('')
    $lines.Add('| 浏览器 | 版本 | 路径 |')
    $lines.Add('|---|---|---|')
    foreach ($b in @($Data.browsers)) {
        $lines.Add(('| {0} | {1} | {2} |' -f (Format-Md $b.name), (Format-Md $b.version), (Format-Md $b.path)))
    }
    if (@($Data.browsers).Count -eq 0) { $lines.Add('| 未检测到 | 未检测到 | 未检测到 |') }
    $lines.Add('')

    # 5. 网络
    $lines.Add('## 5. 网络')
    $lines.Add('')
    $proxyText = if ($Data.network.proxyEnabled -eq $true) { '已启用' }
        elseif ($Data.network.proxyEnabled -eq $false) { '未启用' } else { '未检测到' }
    $lines.Add('| 项目 | 实测值 |')
    $lines.Add('|---|---|')
    $lines.Add(('| 代理状态 | {0} |' -f $proxyText))
    $lines.Add(('| 代理端口 | {0} |' -f (Format-Md $Data.network.proxyPort)))
    $lines.Add(('| 代理相关环境变量名（仅名字） | {0} |' -f $(if (@($Data.network.envVarNames).Count -gt 0) { (@($Data.network.envVarNames) -join '、') } else { '未检测到' })))
    $lines.Add(('| hosts 生效规则条数 | {0} |' -f (Format-Md $Data.network.hostsRuleCount)))
    $lines.Add('')
    $lines.Add('| 常用端口 | 进程名 |')
    $lines.Add('|---|---|')
    foreach ($lp in @($Data.network.listeningPorts)) {
        $lines.Add(('| {0} | {1} |' -f (Format-Md $lp.port), (Format-Md $lp.processName)))
    }
    if (@($Data.network.listeningPorts).Count -eq 0) { $lines.Add('| 未检测到 | 未检测到 |') }
    $lines.Add('')

    # 6. AI 工具与常用目录
    $lines.Add('## 6. AI 工具与常用目录')
    $lines.Add('')
    $lines.Add('| 已装 coding agent（仅存在性） | 检测结果 |')
    $lines.Add('|---|---|')
    foreach ($a in @($Data.aiTools.agents)) {
        $det = if ($a.detected -eq $true) { '存在' } elseif ($a.detected -eq $false) { '不存在' } else { '未检测到' }
        $lines.Add(('| {0} | {1} |' -f (Format-Md $a.name), $det))
    }
    $lines.Add('')
    $lines.Add('| 目录类别 | 绝对路径（仅目录位置，不列目录内文件） |')
    $lines.Add('|---|---|')
    $cfg = @($Data.aiTools.configDirs)
    $skl = @($Data.aiTools.skillDirs)
    $lines.Add(('| 配置目录 | {0} |' -f $(if ($cfg.Count -gt 0) { ($cfg -join '；') } else { '未检测到' })))
    $lines.Add(('| Skill 目录 | {0} |' -f $(if ($skl.Count -gt 0) { ($skl -join '；') } else { '未检测到' })))
    $lines.Add('')

    # 7. 这台机器的性能上限
    $lines.Add('## 7. 这台机器的性能上限')
    $lines.Add('')
    $lines.Add((Format-Md $Data.limits.summary))
    $lines.Add('')

    # 8. 并行任务建议
    $lines.Add('## 8. 并行任务建议')
    $lines.Add('')
    $lines.Add((Format-Md $Data.limits.parallelAdvice))
    $lines.Add('')

    return [string]::Join("`r`n", $lines)
}
