# 本机环境检测站｜阶段1 技术地基方案（TECH_BASELINE）

> 产出人：架构师·许景琛｜对应条目：36｜日期：2026-12-26
> 适用范围：`SOYS1/pc-env-station`（Public），阶段1 只读检测引擎 + 六大分区渲染 + 异常标红，以及阶段2 导出与推导能力的技术契约。
> 上游依据：`C:\Users\soys\AppData\Local\Temp\opencode\pc-env-station-phase0\检测清单.md`（下称「清单」）、同目录 `prototype.html`（下称「原型」）。
> 已定口径：O-01～O-07 按项目经理定稿执行；S-01～S-08、P-01～P-06 为一票否决红线，本方案逐条落到实现约束。
> 边界：本文档只锁设计与分工，不改仓库、不写实现代码、不运行高负载命令。

---

## 1. 启动与运行架构

### 1.1 技术选型结论（明确二选一）

**结论：选用「Windows 自带 PowerShell 5.1 + 系统 .NET Framework」，不选用 Node 标准库。**

| 维度 | PowerShell 5.1 + .NET Framework（采用） | Node 标准库（不采用） |
|---|---|---|
| 可用性 | Windows 11 系统组件，路径固定 `C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe`，与 PATH、用户安装状态无关 | 依赖 PATH 或白名单中的 `node.exe`；工具缺失/升级/换机即失效，与「零依赖、无需安装」冲突 |
| 系统查询 | `Get-CimInstance` / `Get-Counter` / `Get-NetTCPConnection` / `Get-Process` / 注册表 Provider / `[Diagnostics.FileVersionInfo]` 均为原生能力，无需外部进程 | 需逐个拉起 `powershell.exe` 或 `wmic`，进程数与超时控制更复杂 |
| 零安装 | `-NoProfile -ExecutionPolicy Bypass -File` 直接运行，无 npm/pip/编译步骤 | 若需依赖则违反 P-06；纯标准库也要额外保证 Node 存在 |
| 风险 | PS 5.1 文件编码默认为 ANSI/UTF-16，须显式指定 UTF-8 无 BOM（见 2.5） | — |

**HTTP 宿主具体实现：** 采用系统 .NET 的 `System.Net.Sockets.TcpListener`，**不采用 `System.Net.HttpListener`**。

理由：`HttpListener` 在 Windows 上以非管理员身份绑定前缀时需要 `netsh http add urlacl` 预留 URL，属于「需要额外配置/提权」，与 O-01「零安装、双击即用」相冲突；本机只需服务 1 个页面与 2～3 个本地 POST，`TcpListener(IPAddress.Loopback, 0)` 由系统分配空闲端口，无需管理员权限、无需防火墙入站规则、无需 URL 预留，绑定范围严格限于 `127.0.0.1`。

> 若后续评审坚持 `HttpListener`，唯一可行替代是绑定 `http://localhost:<port>/` 并先验证非管理员可直接监听；未经实测不得切换，避免双击失败。本方案锁定 `TcpListener`。

### 1.2 启动链路（O-01）

```
用户双击 start.bat
  → 前台启动 powershell.exe -NoProfile -ExecutionPolicy Bypass -File server.ps1 -Root "%~dp0"
  → server.ps1 创建 127.0.0.1:<系统分配端口> 监听，生成一次性随机 token
  → 将 { port, token } 写入 %TEMP% 下仅当前用户可读的握手文件（幂等覆盖，退出即删）
  → start.bat 轮询握手文件（100 ms × 最多 30 次，≤ 3 s），取到后调用 start "" "http://127.0.0.1:<port>/"
  → 默认浏览器打开页面；GET / 返回的 HTML 注入 token（占位符替换），页面即可调用本地接口
```

- `.bat` 文件只写 ASCII 字符（路径均为 ASCII），中文提示由 PowerShell 输出，避免代码页乱码；不调用 `chcp` 改系统状态。
- `start.bat` 在前台等待 `server.ps1` 结束；关闭该控制台窗口即终止服务，不留后台进程。控制台标题写明「本机环境检测站 · 关闭即退出」。
- 握手文件放在 `%TEMP%\pc-env-station-<随机>.json`，权限仅当前用户；服务启动时删除上一次残留的同类文件，退出时删除自身文件。**不把 token 写入仓库目录，也不写入检测结果文件。**
- 仅监听 `127.0.0.1`，不监听 `0.0.0.0` / `::`；不创建 Windows 服务、计划任务、开机自启项或防火墙规则（S-05、P-04）。

### 1.3 进程生命周期（P-04、AC-21）

| 进程 | 启动时机 | 退出条件 |
|---|---|---|
| `server.ps1`（本地 HTTP 宿主） | 双击 `start.bat` 时启动，仅存活于页面使用期间 | ① 页面 `pagehide`/`beforeunload` 一次性 `POST /api/bye` 触发 `Listener.Stop()` 并退出；② 用户关闭 `.bat` 控制台直接结束；③ 浏览器被强杀时，120 秒无请求自动退出。三者任一即退出 |
| `collector/scan.ps1`（采集进程） | **仅**收到 `POST /api/scan` 时由 `server.ps1` 前台派生 | 采集结束即退出；整体硬超时 24 s 由宿主 `Kill()` 强制结束。无常驻、无轮询定时器、无 `Start-Job` / 后台 runspace |

- 页面侧禁止 `setInterval` / 定时心跳 / 长连接轮询；仅事件驱动（点击按钮、页面关闭 beacon）。
- 同一时刻最多 1 个采集进程；新扫描到达而旧采集仍在时，先终止旧进程再启动新进程。

### 1.4 token 与同源防护

- 每次启动生成 32 字节 CSPRNG 随机 token（`RNGCryptoServiceProvider` / `RandomNumberGenerator`），仅存在于本进程内存、握手文件与页面 DOM 中。
- `GET /` 将 token 注入 `index.html` 的 `<!--LOCAL_TOKEN-->` 占位符；后续所有 POST 必须在请求体携带 `token`，不匹配返回 `403`。防止本机其他网页对本地端口发起跨站请求（localhost CSRF）。
- 响应不添加 CORS 头；HTML 加 CSP：
  `default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'`。
  静态资源同目录本地提供，无外部 CDN / 字体 / 脚本 / 遥测 / 自动更新（S-04、P-06）。

---

## 2. 文件与接口契约

### 2.1 仓库目录结构与文件分工

```
E:\coding\pc-env-station\
├── start.bat                  【后端工程师·程砚秋】双击入口，拉起 server.ps1 并打开浏览器
├── server.ps1                 【后端工程师·程砚秋】TcpListener HTTP 宿主、静态文件、路由、token、生命周期
├── collector\
│   ├── scan.ps1               【后端工程师·程砚秋】单次采集总控、24 s 硬超时、降级与输出
│   ├── collectors.ps1         【后端工程师·程砚秋】白名单常量、只读采集函数、超时命令执行器
│   └── derive.ps1             【后端工程师·程砚秋】limits 推导 + W-01～W-08 计算 + MD 渲染
├── web\
│   ├── index.html             【前端工程师·叶知秋】页面结构（基于原型改造，含 <!--LOCAL_TOKEN-->）
│   ├── style.css              【前端工程师·叶知秋】奥罗金骨白/报纸分区、深浅色、标红与「未检测到」样式
│   └── app.js                 【前端工程师·叶知秋】POST 调用、六大分区渲染、异常条、导出确认、单字段复制
├── .gitignore                 【江晚宁】（已完成口径）排除 pc-profile.md / pc-profile.json / *.tmp 等
└── README.md                  【江晚宁 / 阶段3 补充】启动与验收说明
```

**分工边界（避免写冲突）：**

| 负责人 | 独占文件 | 契约责任 |
|---|---|---|
| 后端工程师·程砚秋 | `start.bat`、`server.ps1`、`collector/*.ps1` | 唯一数据生产者；产出符合清单 2.3 的 canonical JSON；实现所有只读查询、超时、推导、警告、导出写盘 |
| 前端工程师·叶知秋 | `web/index.html`、`web/style.css`、`web/app.js` | 唯一 UI 消费者；只渲染后端返回的 envelope，不自行计算指标、不直接写文件、不发任何外部请求 |
| 共享接口 | `web/index.html` 中的 `<!--LOCAL_TOKEN-->` 注释占位符 | 唯一跨角色约定点；`server.ps1` 在 `GET /` 原样替换为 token 字符串，前端不得删改该占位符 |

> 前端若要调整接口字段或展示口径，须在《接口契约》内协商，不得直接修改 `collector/` 或 `server.ps1`；后端不得直接修改 `web/`。
> 本文档存于阶段1 临时目录，不入库；如仓库需要设计文档，由江晚宁另行决定存放位置。

### 2.2 最小本地接口

协议：`HTTP/1.1`，仅 `127.0.0.1`，所有响应带 `Connection: close`、`Content-Type: application/json; charset=utf-8`（静态 CSS/JS 除外），请求体上限 16 KiB，严格同源、无 CORS。

| 方法与路径 | 请求体 | 成功响应 | 说明 |
|---|---|---|---|
| `GET /` | — | 200 `text/html; charset=utf-8` | 返回注入 token 后的 `web/index.html` |
| `GET /style.css`、`GET /app.js` | — | 200 对应 MIME | 仅白名单文件名，禁止 `..` 与任意路径读取；其他路径含 `/favicon.ico` 一律 204 |
| `POST /api/scan` | `{ "token": "..." }` | 200 `ScanEnvelope` | 触发**单次**采集，串行、同步等待采集进程退出（≤ 24 s） |
| `POST /api/export` | `{ "token", "scanId", "format": "md"\|"json"\|"both", "confirmOverwrite": bool, "manualLimits"?: { "summary", "parallelAdvice" } }` | 200 `ExportResult` / 409 `Conflict` | 用服务端缓存的本次 canonical 结果渲染导出，保证 md/json/页面完全一致 |
| `POST /api/bye` | `{ "token": "..." }` | 200 空响应后立即停监听 | 页面关闭时一次性通知，不携带数据 |

**`ScanEnvelope`（页面唯一数据源）：**

```json
{
  "scanId": "<guid>",
  "data": { /* 清单 2.3 全部字段，无增无减 */ },
  "ui": {
    "sampleTime": "14:05",
    "elapsedMs": 6240,
    "degraded": false,
    "degradedSteps": [],
    "exportTargets": [
      { "format": "md",   "path": "C:\\Users\\soys\\pc-profile.md",   "exists": true },
      { "format": "json", "path": "C:\\Users\\soys\\pc-profile.json", "exists": false }
    ]
  }
}
```

> `scanId`、`ui` 仅存在于本次 HTTP 响应与服务端内存缓存，**绝不写入 `pc-profile.json`**（清单 2.3「不额外塞入未列出字段」）。`ui.sampleTime` 用于页面展示「采样时刻 HH:MM」，`ui.degradedSteps` 用于 30 s 降级提示，`ui.exportTargets` 用于导出前明示路径与是否已有文件。

**`ExportResult`：** `{ "written": [ { "path", "bytes" } ], "data": { /* 同一次 canonical data */ } }`。
**`Conflict`（409）：** `{ "error": "目标文件已存在，需确认覆盖", "targets": [ ... ] }`；绝不静默覆盖。
错误码约定：400 请求格式错、403 token 无效、409 未确认覆盖、500 宿主级致命错误；采集超时/失败不返回 500，而是返回 200 + `ui.degraded = true` + 未完成字段 `null`（P-03 降级）。

**服务端缓存：** 单槽缓存 `lastScan`（`scanId → canonical data`），新扫描覆盖旧缓存；进程退出即消失，不落盘。导出只接受本次会话的 `scanId`，不接受客户端回传的整份检测结果，避免导出与页面不一致（AC-13）。

### 2.3 canonical JSON 字段映射（与清单 2.3 一一对应）

所有字段由 `collector/scan.ps1` 统一产出；**不新增、不改名、不换类型**。缺失统一 `null`，数组类无结果用 `[]`，页面统一显示「未检测到」。

| JSON 路径 | 采集来源（清单第 1 节口径） | 类型 / 精度 |
|---|---|---|
| `meta.detectedAt` | 采集开始时本机本地时间，ISO 8601 带偏移（如 `2026-12-26T14:05:00+08:00`）；页面显示 `YYYY-MM-DD HH:MM` | string |
| `meta.method` | 固定字符串 `"只读查询（WMI/CIM、注册表读、文件存在性判断、版本命令、系统性能计数器）"` | string |
| `hardware.cpu.model` | `Win32_Processor.Name`，多 CPU 分号连接逐颗列出 | string |
| `hardware.cpu.cores` | `Win32_Processor.NumberOfCores` 求和 | integer |
| `hardware.cpu.threads` | `Win32_Processor.NumberOfLogicalProcessors` 求和 | integer |
| `hardware.memory.totalGB` | `Win32_ComputerSystem.TotalPhysicalMemory / 1024^3` | number（2 位小数） |
| `hardware.memory.availableGB` | `Win32_OperatingSystem.FreePhysicalMemory * 1024 / 1024^3` | number（2 位小数） |
| `hardware.memory.availablePercent` | `availableGB / totalGB * 100` | number（1 位小数） |
| `hardware.gpus[]` | `Win32_VideoController`：虚拟适配器正则匹配 `Virtual\|GameViewer\|Osmium\|Microsoft Basic Render` 标 `isVirtual=true`；`{ name, adapterRAMGB, isVirtual, note }`，虚拟/溢出项 `note` 写明「WMI 口径，仅供参考」 | object[] |
| `hardware.disks[]` | `Win32_LogicalDisk WHERE DriveType=3`：`{ drive, totalGB, freeGB, usedPercent }`；`usedPercent = (totalGB-freeGB)/totalGB*100` | object[] |
| `hardware.displays[]` | Win32 `EnumDisplaySettings`（Add-Type 调用 user32.dll 只读枚举）+ 注册表 `HKCU\Control Panel\Desktop` 的 `AppliedDPI`、`Win8DpiScaling` 与 `PerMonitorSettings`；`{ name, resolution, scalingPercent, isPrimary }`，逐屏列出 | object[] |
| `system.os.name` | `Win32_OperatingSystem.Caption` + 注册表 `DisplayVersion` / `CurrentBuild` / `UBR` 拼接，多版本信息附原文 | string |
| `system.os.build` | `Win32_OperatingSystem.BuildNumber` + `.UBR`（注册表） | string |
| `system.architecture` | `Win32_OperatingSystem.OSArchitecture` 归一为 `"64 位"` / `"32 位"` | string |
| `system.uptimeMinutes` | `(本地现在 - Win32_OperatingSystem.LastBootUpTime).TotalMinutes` 取整（非负） | integer |
| `system.cpuUsagePercent` | 两次采样（间隔 ≥ 1 s）的第 2 次读数，见 3.3 | number（1 位小数） |
| `system.memoryUsagePercent` | 与 CPU 同一采样时刻 `(totalGB - availableGB) / totalGB * 100` | number（1 位小数） |
| `devtools[]` | 8 个工具（Node/Python/Git/Rust/Java/Go/Docker/Bun）的 `{ name, version, path }`；Python WindowsApps 0 字节占位符记 `null` | object[]（固定 8 项） |
| `packageManagers[]` | npm/pnpm/pip/cargo 的 `{ name, version, path }` | object[]（固定 4 项） |
| `browsers[]` | Chrome + 白名单其他浏览器（Edge/Firefox/Brave/Opera），读 `FileVersionInfo` 的 `{ name, version, path }` | object[] |
| `network.proxyEnabled` | `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ProxyEnable == 1` | boolean |
| `network.proxyPort` | 仅从 WinINET `ProxyServer` 解析 `:端口` 数字串，多个用逗号分隔的字符串；无则 `null`（见 4.3） | string |
| `network.listeningPorts[]` | `Get-NetTCPConnection -State Listen` 与白名单端口比对 + `Get-Process -Id` 取 `.ProcessName`；**只含 `{ port, processName }`** | object[] |
| `network.envVarNames[]` | 仅代理相关变量名是否存在的名字列表（如 `HTTP_PROXY`、`HTTPS_PROXY`、`NO_PROXY`、`ALL_PROXY` 及小写形式），**只有名字** | string[] |
| `network.hostsRuleCount` | hosts 生效规则条数（见 4.4） | integer |
| `aiTools.agents[]` | 有限候选中仅存在性检查的 `{ name, detected }` | object[] |
| `aiTools.configDirs[]` | 候选配置目录 `Test-Path -PathType Container` 为真的绝对路径 | string[] |
| `aiTools.skillDirs[]` | 候选 Skill 目录 `Test-Path -PathType Container` 为真的绝对路径 | string[] |
| `limits.summary` | `derive.ps1` 规则推导，见 5.1 | string |
| `limits.parallelAdvice` | `derive.ps1` 规则推导，见 5.1 | string |
| `warnings[]` | `{ code, field, level, message }`，见 5.2 | object[] |

**精度与四舍五入统一规则（AC-13）：** 数值在采集入口一次性按口径取整（GB 保留 2 位、百分比保留 1 位），后续页面展示、MD 导出、JSON 导出、警告计算全部使用这份 canonical 值；不再二次四舍五入，避免三处不一致。

### 2.4 页面与前端交互契约

- 沿用原型六大分区（01 硬件、02 系统、03 开发环境、04 浏览器、05 网络、06 AI 工具）+ 顶部操作区 + 异常提醒区 + 安全与性能口径声明 + 深浅色切换；原型中所有「原型示意」「异常示范」标记在正式版移除。
- 三个按钮：`开始检测`、`导出 pc-profile.md`、`导出 pc-profile.json`（O-03 手动微调在「性能上限 / 并行任务建议」展示区提供可选编辑，未微调时标「自动推导」，微调后标「手动调整」）。检测未完成前导出按钮禁用；检测中显示进度与耗时。
- 状态样式三态分明：正常 /「未检测到」（灰字 + 虚线标签）/ 异常标红（红框红字，含「阈值 + 当前实测值」）；虚拟显示适配器标「虚拟」单列，WMI 显存注灰字「WMI 口径，仅供参考」；代理未启用为中性展示，不标红。
- `localStorage` **只**保存深浅色偏好键 `pc-env-station-theme`（S-08）；检测数据、路径清单、token 一律不落 `localStorage`/`sessionStorage`。
- 单字段复制使用 `navigator.clipboard.writeText`（纯本地剪贴板，U-07）；v1 不做历史对比、不做「一键复制给 agent」（O-07）。
- 页面关闭时 `pagehide` 事件里发一次性 `POST /api/bye`（`keepalive: true`），不设任何定时轮询。

### 2.5 编码与文件写入规范

- PowerShell 5.1 的 `Set-Content -Encoding UTF8` 会写 BOM，且默认编码随系统区域变化；所有写盘统一用：
  `[IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))`
  JSON 序列化用 `ConvertTo-Json -Depth 8` 并以 UTF-8 无 BOM 写出；换行符统一 `\r\n`（Windows）。
- 导出采用「写同目录临时文件 → `[IO.File]::Move($tmp, $target, $true)`」原子替换；写失败时删除临时文件，不破坏已有 `pc-profile.md`。
- 临时文件命名 `<target>.tmp.<guid>`，仅写在用户主目录，绝不写入仓库目录（S-08、`.gitignore` 双保险）。

---

## 3. 轻量采集策略

### 3.1 总原则

- **串行执行，并发度 = 1**：禁止 `ForEach-Object -Parallel`、`Start-Job`、多线程 runspace、`Start-Process` 并发启动。
- **白名单 + PATH 一层定位**：禁止 `Get-ChildItem -Recurse`、`dir /s`、`robocopy`、全盘索引；仅对固定候选路径做 `Test-Path -PathType Leaf/Container`，以及对 `$env:PATH` 逐目录拼接文件名判断（目录深度 1，不递归子目录）。
- **宿主级 24 s 硬超时 + 页面 30 s 红线**：采集脚本预算 24 s，留 6 s 给 HTTP 往返与浏览器渲染（P-03）。
- **只读**：所有命令限定 `where.exe <cmd>` 与清单 1.3 列明的 `--version` / `-version` / `version`；禁止任何安装、构建、同步、服务控制命令。

### 3.2 超时控制（单命令 ≤ 3 s）

统一执行器 `Invoke-ReadOnlyCommand($exe, $args, $timeoutMs = 3000)`：

1. 使用 `System.Diagnostics.ProcessStartInfo`（`UseShellExecute = $false`、`CreateNoWindow = $true`、重定向 stdout/stderr），异步读取输出（`BeginOutputReadLine`）避免管道阻塞。
2. `WaitForExit(3000)`；若超时则 `Kill()` 并 `WaitForExit(200)`，返回 `null`，记「未检测到」，**不阻断后续检测**。
3. 仅取 stdout 首行（Java 取 stderr 首行），做长度上限 200 字符截断，防止异常大输出。
4. `java -version` 输出在 stderr，按清单口径仅取 stderr 首行；`python --version` 在 3.x 可能输出 stdout 或 stderr，两者任一非空即取首行。

### 3.3 CPU / 内存两次采样（P-01、AC-18）

- 固定 2 次采样，间隔 **1100 ms**（≥ 1 s），全程采样次数 = 2 ≤ 3。
- 首选 `Get-Counter -Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 2`，取第 2 个读数的 `CounterSamples[0].CookedValue`（即 1 秒间隔后的占用率）；失败则降级 `Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"` 读两次，中间 `Start-Sleep -Milliseconds 1100`，取第 2 次 `PercentProcessorTime`。
- 两次原始采样值 `cpuSample1` / `cpuSample2` 仅留在内存供 W-04 判定，不进入 JSON；同一采样时刻取一次内存可用量并算 `system.memoryUsagePercent`，保证 CPU/内存占用率同一时刻（清单 1.2）。
- 采样时刻格式化 `HH:MM` 放入 `ui.sampleTime` 供页面标注。

### 3.4 执行顺序与时间预算（累计 ≤ 24 s）

| 阶段 | 内容 | 预算 |
|---|---|---|
| 1 | 采系统级 WMI/CIM：按类逐次 `Get-CimInstance`（`Win32_Processor`、`Win32_ComputerSystem`、`Win32_OperatingSystem`、`Win32_VideoController`、`Win32_LogicalDisk`、`Win32_DesktopMonitor`），每项独立 try/catch，失败记 `null` | ≤ 6 s（每项 ≤ 1 s） |
| 2 | CPU / 内存两次采样 | ~1.2 s |
| 3 | 分辨率与缩放：`EnumDisplaySettings` + 注册表读 | ≤ 1 s |
| 4 | 版本命令（仅对白名单/PATH 定位到的可执行文件执行）：8 开发工具 + 4 包管理器 + Python 占位符排除 | ≤ 10 s，累计命令耗时超 8 s 即跳过剩余项并记入 `ui.degradedSteps` |
| 5 | 浏览器文件版本属性（进程内 `FileVersionInfo`，不启动浏览器） | ≤ 0.5 s |
| 6 | 网络：注册表代理状态与端口数字、白名单端口与进程名、hosts 条数与风险摘要、代理环境变量名 | ≤ 3 s |
| 7 | AI 工具：候选可执行文件存在性 + 候选目录 `Test-Path` | ≤ 1 s |
| 8 | `derive.ps1`：推导 limits、计算 warnings、渲染 MD（导出时才用） | ≤ 1 s |

典型总耗时目标 ≤ 8 s。每阶段开始前检查 `Stopwatch.ElapsedMilliseconds > 24000`：立即中断，未采集项保持 `null`，`ui.degraded = true`，返回已得结果；`server.ps1` 侧同时用 `WaitForExit(24000)` 兜底并 `Kill()` 采集进程。

### 3.5 固定白名单（v1 锁定）

- **常用端口白名单**：`10808`、`10809`、`7890`、`7897`、`8080`、`8888`、`3000`、`5173`、`8000`、`5432`、`3306`、`6379`（清单 1.5，O-04 纳入 v1）。
- **可执行文件定位**：`$env:PATH` 逐目录一层 + 固定候选绝对路径表（如 `C:\Program Files\nodejs\node.exe`、`C:\Program Files\Git\cmd\git.exe`、`C:\Users\<user>\.cargo\bin\rustc.exe`、`%LOCALAPPDATA%\Programs\...` 等），每项按清单 1.3 / 1.4 配置；WindowsApps 下 0 字节 `python.exe` 直接判为占位符并记 `null`。
- **浏览器候选**：`%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe`、`%PROGRAMFILES%\Google\Chrome\Application\chrome.exe` 及 Edge / Firefox / Brave / Opera 对应固定路径。
- **AI 候选目录（仅 `Test-Path -PathType Container`）**：`~/.claude`、`~/.codex`、`~/.config/opencode`、`~/.agents/skills`、`~/.config/opencode/skills`、`~/.orca`、`~/.gemini`、`~/.opencode/skills`、`~/.claude/skills`、`~/.codex/skills`、`~/AppData/Roaming/opencode/skills`、`~/AppData/Local/opencode/skills`；agent 可执行文件候选：`claude`、`opencode`、`codex`、`gemini`、`cursor`、`orca`（仅存在性，不执行、不采集版本以外的信息）。

---

## 4. 安全实现约束（S-01～S-08 逐条落地）

| 红线 | 实现约束 |
|---|---|
| **S-01 凭据零读取** | 全链路无密钥、token、密码、cookie、会话凭据、SSH 私钥、`.env`、浏览器登录态相关路径；不枚举目录内文件；不解析配置内容。代码审计与 canary 测试（注入 `TEST_SECRET=canary-value` 后 md/json 页面均无此串）由宋知微执行。注意：进程自身 HTTP token 仅在内存与 `%TEMP%` 握手文件中，不进入任何导出 |
| **S-02 AI 工具只报目录位置** | `aiTools.*` 仅 `Test-Path -PathType Container` 结果路径；严禁对 `~/.claude`、`~/.codex`、`~/.config/opencode`、`~/.orca` 等目录调用 `Get-ChildItem`、读取其中任何文件；agent 名称仅固定候选清单 + 存在性 |
| **S-03 环境变量只列名字不列值** | `network.envVarNames[]` 仅通过 `[Environment]::GetEnvironmentVariables().Keys` 判断代理相关变量名是否存在，**不调用 `[Environment]::GetEnvironmentVariable(<name>)` 取值、不序列化值**。唯一内部使用 `$env:PATH` 做可执行文件定位（PATH 非凭据，且只输出解析到的 exe 绝对路径，绝不输出 PATH 原值）。代理端口只从 WinINET 注册表数值里正则提取 `:\d+` 的端口数字，绝不输出代理主机、账号、密码或完整 URL |
| **S-04 零外发** | 仅 `127.0.0.1` loopback；HTML/CSS/JS 全部本地同源；无外部字体/CDN/遥测/上报/自动更新；CSP `connect-src 'self'`；断网功能完整 |
| **S-05 只读无副作用** | 仅 WMI/CIM 读、注册表 `Get-ItemProperty` 读、`Test-Path`、`[IO.File]::ReadAllLines(hosts)`、`Get-NetTCPConnection`、`Get-Process`、版本命令 `--version`；禁止写注册表/hosts/环境变量、启停服务进程、改文件权限、创建计划任务或防火墙规则。唯一写盘为经用户确认的两个导出文件与 `%TEMP%` 握手/临时文件 |
| **S-06 端口最小字段** | `network.listeningPorts[]` 只构造 `{ port, processName }` 两个键；禁止引用 `OwningProcess`、`LocalAddress`、`RemoteAddress`、命令行、`Win32_Process`（避免拿到 CommandLine） |
| **S-07 导出明示与覆盖确认** | `ui.exportTargets` 在页面明确列出 `pc-profile.md` / `pc-profile.json` 完整路径与「是否已存在」；存在时页面弹确认框（默认「取消」），且请求必须带 `confirmOverwrite: true`，否则服务端返回 409 不写盘；导出字段范围（清单 2.2 八节 / 2.3 字段表）在页面导出区明示 |
| **S-08 本地存储最小化** | `localStorage` 仅 `pc-env-station-theme`；检测结果不写 `localStorage`、不写仓库目录、不写日志；`.gitignore` 排除 `pc-profile.md`、`pc-profile.json`、`*.tmp`、`scan-result.json` 等 |

**导出路径锁定（O-02）：** 默认且 v1 仅允许 `[Environment]::GetFolderPath('UserProfile')` 下的 `pc-profile.md` 与 `pc-profile.json`（本机即 `C:\Users\soys\pc-profile.md`、`C:\Users\soys\pc-profile.json`，仓库外）。服务端不接受客户端自定义目标路径，防止任意文件写入；如后续要支持另选路径，须另做严格路径白名单与评审。

**hosts 读取口径（O-04）：** 只读 `C:\Windows\System32\drivers\etc\hosts`，统计生效规则条数（去空行与 `#` 注释行，匹配 `^\s*(\d{1,3}\.){3}\d{1,3}\s+\S+`），并仅判断是否含指向 `127.0.0.1` 的 GitHub / Discord / Spotify 等常用域名；JSON 只写 `network.hostsRuleCount` 与 `warnings[W-06].message` 摘要，**不逐条导出域名**。

---

## 5. 推导函数与异常计算口径

### 5.1 性能上限与并行任务建议推导（O-03、清单 2.2）

纯函数 `deriveLimits(data) → { summary, parallelAdvice }`，不写死机器型号，全部由本次实测字段计算。设：
`cores = hardware.cpu.cores`、`threads = hardware.cpu.threads`、`totalGB = hardware.memory.totalGB`、`availGB = hardware.memory.availableGB`、`sysDisk = hardware.disks[] 中盘符等于系统盘符（$env:SystemDrive）的项`。

1. **CPU 重任务上限**：`cpuHeavy = clamp(ceil(cores / 3), 1, 4)`（对应「1/3～1/2，向上取整且不超过 4」的下界取整）；`cpuLight = cores`。
2. **内存档位上限 `memCap`**：
   - `totalGB < 8` → `1`
   - `8 ≤ totalGB < 16` → `2`
   - `16 ≤ totalGB < 32` → `3`
   - `totalGB ≥ 32` → `cpuHeavy`（按 CPU 上限取）
3. **综合并行档位**：`mediumSlots = min(cpuHeavy, memCap)`；`heavySlots = max(1, floor(mediumSlots / 2))`；`lightSlots = totalGB < 8 ? min(cpuLight, 2) : cpuLight`。
4. **清理提示**：若 `availGB < 2` **或** `sysDisk.freeGB < 10`，向 `summary` 与 `parallelAdvice` 均追加「先清理再开工」。
5. **显卡结论**：若 `hardware.gpus[]` 中无物理显卡（`isVirtual == false` 的项为空），或物理显卡 `adapterRAMGB == null`，则追加「不适合本地大模型推理 / GPU 渲染（无独立显卡或显存按 WMI 口径不可靠，不凭数字下结论）」。**任何情况下不把 WMI `AdapterRAM` 当作可靠显存容量做性能结论。**
6. **明示不建议事项**（按实测收敛措辞）：固定列出「全盘递归扫描、多路并行重编译、同时开多套 IDE + 模拟器 + 浏览器大标签页、本地大模型推理、多容器集群」；当 `totalGB < 16` 或 `heavySlots == 1` 时用「不要在这台机器上做……」，否则用「不建议无节制地做……」。
7. **文案模板（量化依据必填）**：
   - `summary` =「{cores} 核 {threads} 线程 / {totalGB} GB 内存，{档次描述：轻量开发机 / 中等开发机 / 高性能开发机}；按 CPU 1/3 上限（{cpuHeavy}）与内存档位（{档位区间}→{memCap}）推导，同时运行 {heavySlots} 个重任务 + 2～3 个轻任务较稳妥。{清理提示}{显卡结论}」
   - `parallelAdvice` =「最多同时跑 {mediumSlots} 个中等任务或 {heavySlots} 个重任务；轻任务不超过 {lightSlots} 个。{不建议事项}。{清理提示}」
   - 档次描述：`totalGB < 8` 或 `cores ≤ 4` →「轻量开发机」；`totalGB < 32` 且 `cores ≤ 8` →「中等开发机」；其余 →「高性能开发机」。
8. **缺失输入**：任一核心字段为 `null` 时，跳过对应数值项并写「{字段名}未检测到，无法给出定量上限；建议先串行执行重任务」，不填 0、不推测。整个采集完全失败时 `limits.summary` 与 `limits.parallelAdvice` 记 `null`，页面显示「未检测到」。

**手动微调（O-03）：** 前端编辑后随 `POST /api/export` 传 `manualLimits`，服务端对缓存 canonical 结果的 `limits.summary` / `limits.parallelAdvice` 加前缀「【手动调整】」并覆盖文本，同时随 `ExportResult.data` 返回供页面同步显示；**不新增 `limits.source` 等额外 JSON 字段**，保持 2.3 契约稳定。未传 `manualLimits` 时保持自动推导原文。

### 5.2 异常标红计算口径（W-01～W-08、清单第 3 节）

统一输出 `{ code, field, level, message }`，`level ∈ { "red", "yellow" }`；每条文案必须含「阈值 + 当前实测值」；任一字段为 `null` 时不产出该条警告（绝不把 `null` 当 0）。警告不阻断检测与导出。

| 编号 | 输入字段 | 红色条件 | 黄色条件（未触红时） | `field` 取值 |
|---|---|---|---|---|
| W-01 | `hardware.disks[i].freeGB` / `totalGB`（**非系统盘**） | `freeGB < 10` **或** `freePercent < 10`（`freePercent = freeGB / totalGB * 100`） | `10 ≤ freePercent < 20` **或** `10 ≤ freeGB < 20` | `hardware.disks[i].freeGB` |
| W-02 | `hardware.memory.availableGB` / `availablePercent` | `availableGB < 2` **或** `availablePercent < 15` | `availableGB < 4` **或** `availablePercent < 25` | `hardware.memory.availableGB` |
| W-03 | `hardware.memory.totalGB` | — | `totalGB < 8` | `hardware.memory.totalGB` |
| W-04 | 两次 CPU 原始采样 `cpuSample1`、`cpuSample2` | 两次均 `≥ 85` | 两次均 `≥ 70`（且未触红） | `system.cpuUsagePercent` |
| W-05 | `system.uptimeMinutes` | — | `uptimeMinutes > 10080`（7 天） | `system.uptimeMinutes` |
| W-06 | `network.hostsRuleCount` + 风险摘要 | — | `hostsRuleCount ≥ 100` **且** 含指向 `127.0.0.1` 的常用域名规则 | `network.hostsRuleCount` |
| W-07 | 系统盘 `hardware.disks[i].freeGB` / `totalGB` | 同 W-01 | 同 W-01；文案加「系统盘」前缀 | `hardware.disks[i].freeGB` |
| W-08 | `devtools[]` 中 Node / Python / Git | — | 任一 `version == null` 或 `path == null`：每缺一项出 1 条黄色「{名称}未检测到（不视为故障）」 | `devtools[Node]` 等 |

**两处口径澄清（记录备查，需产品/测试知悉）：**
1. **W-01/W-07 黄色阈值用并集**：清单原文写「剩余 10%～20% **且** 10～20 GB」，字面取交集时大容量磁盘（如 512 GB）上 10～20 GB 必然 < 10% 已触红，黄阈值实际不可达；因此实现采用「落入 10%～20% 区间**或** 10～20 GB 区间且未触红」。红色阈值完全按原文不变。
2. **系统盘只出 W-07 不出 W-01**：为避免 C: 盘同时触发两条重复告警，系统盘（`$env:SystemDrive`）的磁盘告警统一用 W-07 并带「系统盘」前缀，其余分区用 W-01。

**不标红项（仅做中性/灰色呈现）：** WMI 显存不可靠（灰字注释）、虚拟显示适配器（「虚拟」标签）、代理未启用（中性状态）、工具缺失除 W-08 黄色外不升级为红色。

---

## 6. 红线对照速查（供阶段2 派活与验收引用）

| 条款 | 本方案落点 |
|---|---|
| S-01～S-03 | 4 节凭据零读取、AI 仅目录存在性、环境变量只列名不取值、端口仅端口与进程名 |
| S-04、P-06 | 1.1/1.4 节零外部依赖、loopback-only、CSP 与本地静态资源 |
| S-05 | 3.1 节只读策略、4 节禁止写系统状态 |
| S-06 | 2.3 / 4 节 `listeningPorts` 两字段白名单 |
| S-07 | 2.2 / 2.4 / 4 节导出路径明示、409 覆盖确认、原子写 |
| S-08 | 2.4 节 localStorage 仅主题、`.gitignore` 排除检测结果 |
| P-01 | 3.3 节两次采样 1100 ms、≤ 3 次 |
| P-02 | 3.1 / 3.2 节串行、并发 1、单命令 ≤ 3 s、白名单无递归 |
| P-03 | 3.4 节 24 s 采集预算 + 宿主硬超时降级、页面 ≤ 30 s |
| P-04、AC-21 | 1.3 节采集进程按次派生即退、宿主 pagehide/120 s 退出、无轮询 |
| P-05 | 3 节进程内定位优先、并发 1、预算截断 |
| AC-13 | 2.2 节服务端单槽缓存 canonical 结果，md/json/页面同源 |

---

## 7. 阶段2 派活前置结论

- 技术选型已锁：**PowerShell 5.1 + 系统 .NET（`TcpListener` loopback）**，零安装、零外部依赖、无需管理员权限。
- 文件分工已锁：**程砚秋**负责 `start.bat`、`server.ps1`、`collector/*.ps1`；**叶知秋**负责 `web/index.html`、`web/style.css`、`web/app.js`；唯一共享锚点为 `<!--LOCAL_TOKEN-->`。
- 接口与字段契约已锁：清单 2.3 字段原样作为 canonical JSON，envelope 额外字段（`scanId` / `ui`）不落盘；导出由服务端基于缓存结果生成。
- 两处阈值口径澄清（W-01/W-07 黄色并集、系统盘只出 W-07）需在阶段2 派活时同步给产品·林知遥与测试·宋知微确认。
