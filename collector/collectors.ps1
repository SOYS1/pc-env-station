# 本机环境检测站 · 只读采集原语与白名单常量
# 仅由 scan.ps1 dot-source 加载；PowerShell 5.1 兼容，零外部依赖。

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$script:ReadOnlyMethod = '只读查询（WMI/CIM、注册表读、文件存在性判断、版本命令、系统性能计数器）'

$script:WhitelistPorts = @(10808, 10809, 7890, 7897, 8080, 8888, 3000, 5173, 8000, 5432, 3306, 6379)

$script:ProxyEnvVarCandidates = @(
    'HTTP_PROXY', 'HTTPS_PROXY', 'NO_PROXY', 'ALL_PROXY',
    'http_proxy', 'https_proxy', 'no_proxy', 'all_proxy'
)

$script:HostsRiskDomains = @(
    'github.com', 'api.github.com', 'raw.githubusercontent.com',
    'discord.com', 'discordapp.com', 'spotify.com', 'nexusmods.com',
    'hcaptcha.com', 'translate.google.com'
)

function Safe-Join {
    param([string]$Base, [string]$Child)
    if ([string]::IsNullOrWhiteSpace($Base) -or [string]::IsNullOrWhiteSpace($Child)) { return $null }
    try { return [IO.Path]::Combine($Base, $Child) } catch { return $null }
}

$script:PF86 = ${env:ProgramFiles(x86)}

# 固定候选路径（一层定位，绝不递归）
$script:ToolCandidates = @{
    'node.exe'  = @(
        (Safe-Join $env:ProgramFiles 'nodejs\node.exe'),
        (Safe-Join $script:PF86 'nodejs\node.exe')
    )
    'python.exe'= @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\Python\Python315\python.exe'),
        (Safe-Join $env:USERPROFILE 'Python315\python.exe'),
        'C:\Python315\python.exe',
        (Safe-Join $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe')
    )
    'git.exe'   = @(
        (Safe-Join $env:ProgramFiles 'Git\cmd\git.exe'),
        (Safe-Join $script:PF86 'Git\cmd\git.exe')
    )
    'rustc.exe' = @(
        (Safe-Join $env:USERPROFILE '.cargo\bin\rustc.exe')
    )
    'java.exe'  = @(
        (Safe-Join $env:USERPROFILE 'Java\jdk-17.0.21.1+2\bin\java.exe'),
        (Safe-Join $env:ProgramFiles 'Java\jdk-17.0.21.1+2\bin\java.exe')
    )
    'go.exe'    = @(
        (Safe-Join $env:ProgramFiles 'Go\bin\go.exe')
    )
    'docker.exe'= @(
        (Safe-Join $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe')
    )
    'bun.exe'   = @(
        (Safe-Join $env:USERPROFILE '.bun\bin\bun.exe')
    )
    'npm.cmd'   = @(
        (Safe-Join $env:ProgramFiles 'nodejs\npm.cmd')
    )
    'pnpm.cmd'  = @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\nodejs\pnpm.cmd'),
        (Safe-Join $env:APPDATA 'npm\pnpm.cmd')
    )
    'pnpm.exe'  = @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\nodejs\pnpm.exe')
    )
    'pip.exe'   = @(
        (Safe-Join $env:USERPROFILE 'Python315\Scripts\pip.exe'),
        (Safe-Join $env:LOCALAPPDATA 'Programs\Python\Python315\Scripts\pip.exe')
    )
    'cargo.exe' = @(
        (Safe-Join $env:USERPROFILE '.cargo\bin\cargo.exe')
    )
    'claude.cmd'= @(
        (Safe-Join $env:APPDATA 'npm\claude.cmd')
    )
    'opencode.cmd' = @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\opencode\opencode.cmd')
    )
    'codex.cmd' = @(
        (Safe-Join $env:USERPROFILE '.cargo\bin\codex.cmd'),
        (Safe-Join $env:APPDATA 'npm\codex.cmd')
    )
    'gemini.cmd'= @(
        (Safe-Join $env:APPDATA 'npm\gemini.cmd')
    )
    'cursor.exe'= @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\cursor\cursor.exe'),
        (Safe-Join $env:LOCALAPPDATA 'Programs\Cursor\Cursor.exe')
    )
    'orca.exe'  = @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\Orca\orca.exe')
    )
}

$script:BrowserCandidates = @(
    @{ name = 'Chrome';  paths = @(
        (Safe-Join $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe'),
        (Safe-Join $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Safe-Join $script:PF86 'Google\Chrome\Application\chrome.exe')
    ) }
    @{ name = 'Edge';    paths = @(
        (Safe-Join $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Safe-Join $script:PF86 'Microsoft\Edge\Application\msedge.exe')
    ) }
    @{ name = 'Firefox'; paths = @(
        (Safe-Join $env:ProgramFiles 'Mozilla Firefox\firefox.exe'),
        (Safe-Join $script:PF86 'Mozilla Firefox\firefox.exe')
    ) }
    @{ name = 'Brave';   paths = @(
        (Safe-Join $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\Application\brave.exe')
    ) }
    @{ name = 'Opera';   paths = @(
        (Safe-Join $env:LOCALAPPDATA 'Programs\Opera\opera.exe'),
        (Safe-Join $env:ProgramFiles 'Opera\opera.exe')
    ) }
)

$script:AiAgentNames = @('claude', 'opencode', 'codex', 'gemini', 'cursor', 'orca')
$script:AiAgentExeMap = @{
    'claude'   = @('claude.cmd', 'claude.exe')
    'opencode' = @('opencode.cmd', 'opencode.exe')
    'codex'    = @('codex.cmd', 'codex.exe')
    'gemini'   = @('gemini.cmd', 'gemini.exe')
    'cursor'   = @('cursor.exe')
    'orca'     = @('orca.exe')
}

$script:ProfileRoot = [Environment]::GetFolderPath('UserProfile')
$script:ConfigDirCandidates = @(
    (Safe-Join $script:ProfileRoot '.claude'),
    (Safe-Join $script:ProfileRoot '.codex'),
    (Safe-Join $script:ProfileRoot '.config\opencode'),
    (Safe-Join $script:ProfileRoot '.orca'),
    (Safe-Join $script:ProfileRoot '.gemini')
)
$script:SkillDirCandidates = @(
    (Safe-Join $script:ProfileRoot '.agents\skills'),
    (Safe-Join $script:ProfileRoot '.config\opencode\skills'),
    (Safe-Join $script:ProfileRoot '.opencode\skills'),
    (Safe-Join $script:ProfileRoot '.claude\skills'),
    (Safe-Join $script:ProfileRoot '.codex\skills'),
    (Safe-Join $script:ProfileRoot 'AppData\Roaming\opencode\skills'),
    (Safe-Join $script:ProfileRoot 'AppData\Local\opencode\skills')
)

function Round-Number {
    param([object]$Value, [int]$Digits)
    if ($null -eq $Value) { return $null }
    $v = 0.0
    if (-not [double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $null }
    return [double][Math]::Round($v, $Digits, [MidpointRounding]::AwayFromZero)
}

function To-NullableInt {
    param([object]$Value)
    if ($null -eq $Value) { return $null }
    $v = 0
    if (-not [int]::TryParse([string]$Value, [ref]$v)) { return $null }
    return $v
}

function Get-RegistryValue {
    param([string]$Path, [string]$Name)
    try {
        $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
        return $item.$Name
    } catch {
        return $null
    }
}

function Ensure-NativeHelpers {
    if ($script:NativeHelpersReady) { return $true }
    $code = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class PsEnvNative
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
        public int dmFields; public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation;
        public int dmDisplayFixedOutput; public short dmColor; public short dmDuplex; public short dmYResolution;
        public short dmTTOption; public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
        public int dmDisplayFlags; public int dmDisplayFrequency; public int dmICMMethod; public int dmICMIntent;
        public int dmMediaType; public int dmDitherType; public int dmReserved1; public int dmReserved2;
        public int dmPanningWidth; public int dmPanningHeight;
    }

    public const int DISPLAY_DEVICE_ACTIVE = 0x1;
    public const int DISPLAY_DEVICE_PRIMARY_DEVICE = 0x4;
    public const int ENUM_CURRENT_SETTINGS = -1;

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplayDevices(string lpDevice, int iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, int dwFlags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

    // 只读版本命令执行器：异步读取输出避免管道阻塞，单命令硬超时 timeoutMs
    public static string RunReadOnly(string exe, string arguments, int timeoutMs, bool preferStderr)
    {
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = exe;
        psi.Arguments = arguments;
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.WindowStyle = ProcessWindowStyle.Hidden;

        List<string> stdout = new List<string>();
        List<string> stderr = new List<string>();
        object so = new object();
        object se = new object();

        using (Process p = new Process())
        {
            p.StartInfo = psi;
            p.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e) {
                if (e.Data != null) lock (so) { if (stdout.Count < 8) stdout.Add(e.Data); }
            };
            p.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) {
                if (e.Data != null) lock (se) { if (stderr.Count < 8) stderr.Add(e.Data); }
            };
            try { if (!p.Start()) return null; } catch { return null; }
            try { p.BeginOutputReadLine(); p.BeginErrorReadLine(); } catch { return null; }
            bool exited = false;
            try { exited = p.WaitForExit(timeoutMs); } catch { return null; }
            if (!exited)
            {
                try { p.Kill(); } catch { }
                try { p.WaitForExit(200); } catch { }
                return null;
            }
            try { p.WaitForExit(); } catch { }
        }

        string first = null;
        if (preferStderr)
        {
            if (stderr.Count > 0) first = stderr[0];
            else if (stdout.Count > 0) first = stdout[0];
        }
        else
        {
            if (stdout.Count > 0) first = stdout[0];
            else if (stderr.Count > 0) first = stderr[0];
        }
        if (first == null) return null;
        first = first.Trim();
        if (first.Length > 200) first = first.Substring(0, 200);
        return first.Length == 0 ? null : first;
    }
}
'@
    try {
        Add-Type -TypeDefinition $code -Language CSharp -ErrorAction Stop | Out-Null
        $script:NativeHelpersReady = $true
        return $true
    } catch {
        $script:NativeHelpersReady = $false
        return $false
    }
}

function Invoke-ReadOnlyCommand {
    param(
        [string]$Exe,
        [string[]]$Arguments = @(),
        [int]$TimeoutMs = 3000,
        [switch]$PreferStderr
    )
    if ([string]::IsNullOrWhiteSpace($Exe)) { return $null }
    if (-not (Ensure-NativeHelpers)) { return $null }

    $cmdExe = 'C:\WINDOWS\System32\cmd.exe'
    $argText = ($Arguments -join ' ')
    $target = $Exe
    $finalArgs = $argText
    if ($Exe -match '\.cmd$|\.bat$') {
        $target = $cmdExe
        $finalArgs = '/d /c ""' + $Exe + '"' + $(if ($argText) { ' ' + $argText } else { '' }) + '""'
    }
    try {
        return [PsEnvNative]::RunReadOnly($target, $finalArgs, $TimeoutMs, [bool]$PreferStderr)
    } catch {
        return $null
    }
}

function Find-Executable {
    param(
        [string]$FileName,
        [string[]]$ExtraCandidates = @()
    )
    if ([string]::IsNullOrWhiteSpace($FileName)) { return $null }
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($c in $ExtraCandidates) {
        if (-not [string]::IsNullOrWhiteSpace($c)) { $candidates.Add($c) }
    }
    if ($script:ToolCandidates.ContainsKey($FileName)) {
        foreach ($c in $script:ToolCandidates[$FileName]) {
            if (-not [string]::IsNullOrWhiteSpace($c)) { $candidates.Add($c) }
        }
    }
    if (-not [string]::IsNullOrEmpty($env:PATH)) {
        foreach ($dir in $env:PATH.Split(';')) {
            if ([string]::IsNullOrWhiteSpace($dir)) { continue }
            $clean = $dir.Trim().Trim('"')
            if ([string]::IsNullOrWhiteSpace($clean)) { continue }
            try { $candidates.Add([IO.Path]::Combine($clean, $FileName)) } catch { }
        }
    }
    foreach ($path in $candidates) {
        try {
            if (-not [IO.File]::Exists($path)) { continue }
            $fi = [IO.FileInfo]::new($path)
            if ($fi.Length -le 0) { continue }
            # WindowsApps 0 字节占位符已在长度检查中排除
            return $fi.FullName
        } catch { }
    }
    return $null
}

function Get-CimSafe {
    param([string]$ClassName, [string[]]$Property = @(), [string]$Filter = '')
    try {
        $p = @{ ClassName = $ClassName; ErrorAction = 'Stop' }
        if ($Property.Count -gt 0) { $p['Property'] = $Property }
        if ($Filter) { $p['Filter'] = $Filter }
        return @(Get-CimInstance @p)
    } catch {
        return @()
    }
}

function Get-SamplingSnapshot {
    # 固定两次采样，间隔 >= 1 s；仅返回 canonical 值与内部 raw 采样
    $cpuSample1 = $null
    $cpuSample2 = $null
    $sampleTime = $null
    $availableGB = $null

    # 首选性能计数器
    try {
        $counter = Get-Counter -Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 2 -ErrorAction Stop
        $readings = @($counter.CounterSamples)
        if ($readings.Count -ge 2 -and $readings[0].CounterSamples.Count -ge 1 -and $readings[1].CounterSamples.Count -ge 1) {
            $cpuSample1 = Round-Number $readings[0].CounterSamples[0].CookedValue 1
            $cpuSample2 = Round-Number $readings[1].CounterSamples[0].CookedValue 1
            $sampleTime = (Get-Date).ToString('HH:mm')
        }
    } catch { }

    if ($null -eq $cpuSample2) {
        $cim1 = @(Get-CimSafe 'Win32_PerfFormattedData_PerfOS_Processor' @('Name', 'PercentProcessorTime') "Name='_Total'")
        if ($cim1.Count -gt 0) { $cpuSample1 = Round-Number $cim1[0].PercentProcessorTime 1 }
        Start-Sleep -Milliseconds 1100
        $cim2 = @(Get-CimSafe 'Win32_PerfFormattedData_PerfOS_Processor' @('Name', 'PercentProcessorTime') "Name='_Total'")
        if ($cim2.Count -gt 0) { $cpuSample2 = Round-Number $cim2[0].PercentProcessorTime 1 }
        $sampleTime = (Get-Date).ToString('HH:mm')
    }

    $os = @(Get-CimSafe 'Win32_OperatingSystem' @('FreePhysicalMemory'))
    if ($os.Count -gt 0 -and $null -ne $os[0].FreePhysicalMemory) {
        $availableGB = Round-Number ([double]$os[0].FreePhysicalMemory * 1024.0 / [Math]::Pow(1024.0, 3)) 2
    }

    return @{
        cpuSample1   = $cpuSample1
        cpuSample2   = $cpuSample2
        cpuUsage     = $cpuSample2
        availableGB  = $availableGB
        sampleTime   = $sampleTime
    }
}

function Get-DisplayList {
    $result = New-Object System.Collections.Generic.List[object]
    $desktopKey = 'HKCU:\Control Panel\Desktop'
    $appliedDpi = To-NullableInt (Get-RegistryValue $desktopKey 'AppliedDPI')
    $win8Scaling = To-NullableInt (Get-RegistryValue $desktopKey 'Win8DpiScaling')

    $perMonitorDpi = New-Object System.Collections.Generic.List[int]
    try {
        $pmKey = Get-Item -Path 'HKCU:\Control Panel\Desktop\PerMonitorSettings' -ErrorAction Stop
        foreach ($sub in $pmKey.GetSubKeyNames()) {
            $dv = To-NullableInt (Get-RegistryValue ('HKCU:\Control Panel\Desktop\PerMonitorSettings\' + $sub) 'DpiValue')
            if ($null -ne $dv) { $perMonitorDpi.Add(96 + 24 * $dv) }
        }
    } catch { }

    if (Ensure-NativeHelpers) {
        $i = 0
        while ($i -lt 16) {
            $dev = New-Object PsEnvNative+DISPLAY_DEVICE
            $dev.cb = [Runtime.InteropServices.Marshal]::SizeOf($dev)
            try {
                if (-not [PsEnvNative]::EnumDisplayDevices($null, $i, [ref]$dev, 0)) { break }
            } catch { break }
            $i++
            if (($dev.StateFlags -band [PsEnvNative]::DISPLAY_DEVICE_ACTIVE) -eq 0) { continue }
            $dm = New-Object PsEnvNative+DEVMODE
            $dm.dmSize = [Runtime.InteropServices.Marshal]::SizeOf($dm)
            $resolution = $null
            try {
                if ([PsEnvNative]::EnumDisplaySettings($dev.DeviceName, [PsEnvNative]::ENUM_CURRENT_SETTINGS, [ref]$dm)) {
                    $resolution = ('{0} × {1}' -f $dm.dmPelsWidth, $dm.dmPelsHeight)
                }
            } catch { }

            $scaling = $null
            if ($win8Scaling -eq 1 -and $perMonitorDpi.Count -ge $result.Count + 1) {
                $scaling = Round-Number ($perMonitorDpi[$result.Count] * 100.0 / 96.0) 0
            } elseif ($null -ne $appliedDpi -and $appliedDpi -gt 0) {
                $scaling = Round-Number ($appliedDpi * 100.0 / 96.0) 0
            }
            $name = $dev.DeviceName
            if ([string]::IsNullOrWhiteSpace($name)) { $name = $dev.DeviceString }
            $result.Add([ordered]@{
                name            = $name
                resolution      = $resolution
                scalingPercent  = [double]$scaling   # 若需 null 由下方归一化
                isPrimary       = (($dev.StateFlags -band [PsEnvNative]::DISPLAY_DEVICE_PRIMARY_DEVICE) -ne 0)
            })
        }
    }

    # 归一化 scalingPercent 为 [double] 或 $null（PowerShell 对 [double]$null 会变 0）
    foreach ($item in $result) {
        if ($item.scalingPercent -eq 0) { $item.scalingPercent = $null }
    }
    return $result.ToArray()
}

function Get-HostsInfo {
    $info = @{ count = $null; commonLocalCount = 0; hasCommonLocal = $false }
    $hostsPath = 'C:\Windows\System32\drivers\etc\hosts'
    try {
        $lines = [IO.File]::ReadAllLines($hostsPath)
        $count = 0
        $commonLocal = 0
        foreach ($line in $lines) {
            if ($line -notmatch '^\s*(\d{1,3}\.){3}\d{1,3}\s+\S+') { continue }
            $count++
            if ($line -match '^\s*127\.0\.0\.1\s+') {
                foreach ($domain in $script:HostsRiskDomains) {
                    if ($line -match [regex]::Escape($domain)) { $commonLocal++; break }
                }
            }
        }
        $info.count = [int]$count
        $info.commonLocalCount = [int]$commonLocal
        $info.hasCommonLocal = ($commonLocal -gt 0)
    } catch { }
    return $info
}

function Get-ListeningPorts {
    $result = New-Object System.Collections.Generic.List[object]
    try {
        $conns = @(Get-NetTCPConnection -State Listen -ErrorAction Stop)
        $seen = @{}
        foreach ($c in $conns) {
            $port = To-NullableInt $c.LocalPort
            if ($null -eq $port -or $script:WhitelistPorts -notcontains $port -or $seen.ContainsKey($port)) { continue }
            $seen[$port] = $true
            $procName = $null
            try {
                $proc = Get-Process -Id $c.OwningProcess -ErrorAction Stop
                $procName = $proc.ProcessName
            } catch { }
            $result.Add([ordered]@{ port = [int]$port; processName = $procName })
        }
    } catch { }
    return $result.ToArray()
}

function Get-ProxyEnvVarNames {
    $result = New-Object System.Collections.Generic.List[string]
    try {
        $keys = [Environment]::GetEnvironmentVariables().Keys
        foreach ($name in $script:ProxyEnvVarCandidates) {
            if ($keys -contains $name) { $result.Add($name) }
        }
    } catch { }
    return $result.ToArray()
}

function Get-BrowserList {
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $script:BrowserCandidates) {
        foreach ($path in $entry.paths) {
            if ([string]::IsNullOrWhiteSpace($path) -or -not [IO.File]::Exists($path)) { continue }
            $version = $null
            try {
                $fvi = [Diagnostics.FileVersionInfo]::GetVersionInfo($path)
                $v = $fvi.FileVersion
                if ([string]::IsNullOrWhiteSpace($v)) { $v = $fvi.ProductVersion }
                if (-not [string]::IsNullOrWhiteSpace($v)) { $version = $v.Trim() }
            } catch { }
            $result.Add([ordered]@{ name = $entry.name; version = $version; path = $path })
            break
        }
    }
    return $result.ToArray()
}

function Get-AiToolsInfo {
    $agents = New-Object System.Collections.Generic.List[object]
    foreach ($name in $script:AiAgentNames) {
        $found = $false
        foreach ($exeName in $script:AiAgentExeMap[$name]) {
            if ($null -ne (Find-Executable $exeName)) { $found = $true; break }
        }
        $agents.Add([ordered]@{ name = $name; detected = [bool]$found })
    }
    $configDirs = New-Object System.Collections.Generic.List[string]
    foreach ($d in $script:ConfigDirCandidates) {
        if (Test-Path -Path $d -PathType Container) { $configDirs.Add($d) }
    }
    $skillDirs = New-Object System.Collections.Generic.List[string]
    foreach ($d in $script:SkillDirCandidates) {
        if (Test-Path -Path $d -PathType Container) { $skillDirs.Add($d) }
    }
    return @{
        agents     = $agents.ToArray()
        configDirs = $configDirs.ToArray()
        skillDirs  = $skillDirs.ToArray()
    }
}
