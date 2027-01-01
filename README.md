# 小米焦点触控笔 Pro 修复工具（Pad 8 Pro / Windows ARM64）
基于酷安[@PettyFun](https://www.coolapk.com/u/1343531)的[WoA for MiPad8Pro教程](https://www.coolapk.com/feed/75737048?s=M2QzMWQ5MGE0YWJhY2JnNmIzNzlhMTB6a1661),系统包作者：[@珞鸽子](https://www.coolapk.com/u/25089797)

用于排查和修复 Xiaomi Pad 8 Pro（代号 Piano）在 Windows 11 ARM64 上使用 **小米焦点触控笔 Pro** 时的以下问题：

- 笔磁吸到充电区后，Windows 没有自动配对；
- 系统提示“已连接”，但笔没有任何触控反应；
- 已配对但频繁断触，HID 输入集合反复出现又消失。

脚本通过 **受控重新配对** 和 **强制绑定小米专用 HID 驱动** 修复连接链路，不修改已签名的驱动二进制，也不绕过驱动签名。

> 本项目是针对特定机型、系统和驱动版本编写的排障工具，不是小米官方项目。请先阅读“适用范围”和“安全边界”，确认设备匹配后再执行会修改系统的模式。

---

## 仓库内容

```text
PianoPen-Repair/
├─ PianoPenRepair.ps1   # 诊断、备份、驱动绑定、重新配对、清除配对的脚本
├─ Repair-Pen-OneClick.cmd # 断触时双击：自动提权，解除旧配对并执行完整修复
├─ README.md            # 问题现象、原因、修复方式和验收说明
└─ .gitignore           # 防止备份、日志和临时文件被提交
```

仓库**不包含**以下内容：

- 厂商驱动二进制文件或安装包；
- 系统还原点、系统镜像；
- 本机生成的驱动/配置备份；
- 蓝牙配对密钥、账号凭据或任何个人信息。

`BackupBaseline` 生成的备份可能包含厂商驱动二进制、设备实例 ID 和配对设备名称，只应保存在本地，不要上传到公开仓库。

---

## 适用范围

已实际验证的环境：

| 项目 | 值 |
|---|---|
| 设备 | Xiaomi Pad 8 Pro（Piano，SM8750） |
| 系统 | Windows 11 Pro 26H1，ARM64，build 28000.3620 |
| 触控笔 | 小米焦点触控笔 Pro（VID `0022` / PID `5081`） |
| 笔 HID 驱动 | `xiaomi_focus_pen.inf` 1.0.2.1，发布为 `oem64.inf` |
| 无线充电驱动 | `xiaomi_piano_sc96231.inf` 1.0.0.16，发布为 `oem68.inf` |
| 配对助手 | `xiaomi_piano_sc96231_pairing.inf` 1.0.0.5（程序文件 1.0.0.3） |
| 配对助手扩展 | `xiaomi_piano_sc96231_pairing_ext.inf` 1.0.0.0 |
| 蓝牙驱动 | 小米 `PianoWcnBluetooth.sys` 1.0.8750.22 |

其他机型（尤其是小米平板 7 的 `uke` 平台）、其他驱动版本或非 ARM64 系统不要直接套用。脚本会在运行前检查设备型号、架构及相关硬件；如果与目标不符会拒绝操作。

前置条件：

1. 基础驱动包已经安装，系统中存在 `xiaomi_focus_pen.inf` 和 SC96231 充电/配对驱动；
2. 配对计划任务 `xiaomi_piano_sc96231_pairing` 已注册；
3. 使用 **Windows PowerShell 5.1**，修改系统的模式需要管理员权限。

如果 `Diagnose` 显示驱动包缺失或配对任务缺失，请先按对应的小米基础驱动包说明补装，再使用本工具。

---

## 三个问题的现象、原因和修复方式

### 问题一：磁吸后不自动配对

#### 现象

- 笔吸附在平板长边中部的磁吸充电区域；
- 设备管理器里没有可用的焦点笔 HID 输入设备；
- Windows 不弹出有效的配对/连接流程，蓝牙列表里也没有这支笔；
- 直接运行小米配对助手的探测命令，返回的结果中 `Identified=False`，`KnownPairing` 为空。

#### 原因

SC96231 驱动与配对助手之间对“笔是否在充电区”的判断不一致，涉及两个条件：

1. **驱动侧遥测**：驱动重启后会有一段约 12–14 秒的有效识别窗口。在此期间可以读到：
   - `TxMode=0x0001800C`（bit15 表示正在发射）；
   - `PenBattery` 约为 96–99；
   - `PenType=1`；
   - 有效的 6 字节非零 `PenMac`；
   - 约 2.5–2.8 W 的充电功率。
2. **助手侧判定**：`xiaomi_piano_sc96231_pairing.exe` 会先检查 `PenHall`。它要求 `PenHall` 为 `0`、`1` 或 `4` 才继续，否则直接返回，甚至不会查看已经有效的 `TxMode`、`PenMac` 和电量。

实际测试中，在上述整个有效窗口内 `PenHall` 始终为 `255`。因此驱动报告了有效的笔身份和充电状态，配对助手却认为“没有笔吸附”，自动配对不会启动。这是当前厂商工程驱动/助手接口的缺陷。

#### 修复方式

由脚本的 `FullRepair` 模式处理：

1. 把笔吸附在磁吸充电区并保持不动；
2. 重启 SC96231 设备 `ACPI\CLFN0005\0`，让驱动重新识别笔；
3. 只在同时满足以下条件时，才把运行时遥测 `PenHall` 临时设置为 `1`：
   - `TxMode & 0x8000` 非零，表示正在发射；
   - `PenMac` 是有效的非零 6 字节地址。
4. 配对助手在此窗口内完成配对；脚本轮询 `--probe`，以 `KnownPairing=True` 和蓝牙配对日志作为成功依据；
5. 无论成功、失败还是异常，`finally` 都会把 `PenHall` 恢复为原始值（通常为 `255`）。

这只是让新设备完成首次配对的受控绕过，**不是对驱动缺陷的永久修复**，也不会作为开机常驻修改。以后再次取消配对时可能仍需要同样的绕过。永久修复应由驱动/助手提供方修正 `PenHall` 上报或助手判定逻辑。

---

### 问题二：提示“已连接”但笔没有触控反应

#### 现象

- 配对后可能看到“Xiaomi Focus Pen Pro 已连接”的通知；
- 但蓝牙设置里的状态不稳定，笔在屏幕上没有任何输入；
- 设备管理器中 HID `1812` 节点可能显示黄色感叹号；
- 设备状态为 `CM_PROB_FAILED_START`，`ProblemStatus` 为 `0xC00000B9`（`STATUS_COULD_NOT_INTERPRET`）。

#### 原因

配对和 HID 驱动绑定是两个独立步骤。

Windows 为新配对生成的 HID-over-GATT 节点最初可能加载系统通用驱动 `hidbthle.inf`。通用驱动无法解释焦点触控笔 Pro 的 HID 报告描述符，导致节点启动失败，因而没有可用的输入集合。

本机已经安装小米专用驱动：

```text
INF       = oem64.inf（xiaomi_focus_pen.inf）
版本      = 1.0.2.1
提供方    = Xiaomi Piano Windows Platform Drivers
服务      = mshidumdf
UMDF 模块 = microsoft.bluetooth.profiles.hidovergatt.dll + xiaomi_focus_pen.dll
```

绑定到该驱动后，HID 节点变为 `OK`，并创建 `COL01–COL04` 子集合，笔才开始产生输入。

另外需要注意：**重新配对后 HID 实例会变化**。例如旧实例为 `…\6&11da573&0&001c`，新实例可能变为 `…\6&11da573&1&001c`。之前对旧实例的绑定不会自动继承，所以新配对后必须针对当前实例重新绑定 `oem64.inf`。

“已连接”通知来自小米配对助手配对成功后的提示，不能单独作为 Windows 已建立稳定 HID 连接或笔可以书写的证据。

#### 修复方式

执行 `BindDriver`：

1. 找到当前 `BTHLEDevice\{00001812-…VID&010022_PID&5081…}` 节点；
2. 核对硬件 ID 确认为 VID `0022` / PID `5081`；
3. 通过 `Get-WindowsDriver -Online` 找到本机已安装的 `xiaomi_focus_pen.inf` 及其发布后的 INF（本机为 `oem64.inf`）；
4. 调用 Windows `UpdateDriverForPlugAndPlayDevicesW`，将当前 HID 节点强制绑定到该 INF；
5. 等待节点变为 `Problem=0`，再触发 PnP 扫描并列出 `COL01–COL04`。

如果当前已经绑定小米驱动且状态正常，脚本会报告无需修改。`-Force` 可以强制重新绑定，一般不需要。

---

### 问题三：重启或使用中频繁断触

#### 现象

旧配对绑定在重启后可能进入异常的重连循环：

- 蓝牙策略 ETW 在 25 秒内记录约 81 次“连接成功建立”；
- 重连间隔中位数约 295 ms，最短约 104 ms；
- 配对记录中的 `LastSeen/LastConnected` 在 18 秒内刷新约 42 次；
- 30 秒内 PnP 监测到 BLE 父节点、HID 父节点和 `COL01–COL04` 共约 237 次状态变化；
- 子集合在 `OK` 和 `CM_PROB_PHANTOM` 之间不断切换，因此输入表现为持续断触；
- 重启 Windows 或重启蓝牙服务只能暂时改变状态，不能稳定修复。

#### 原因

已保存的旧 BLE 配对/安全状态在当前环境下无法稳定恢复：Windows 不断重新建立连接并重建 HID 设备树，输入集合反复消失。

排查中已验证：

- **不是 WUDFHost 崩溃**：旧宿主进程从开机起一直存在；
- **不是单纯 HID 节点卡住**：重启 HID 节点后重连风暴继续；
- **不是电源方案限频**：切换电源方案后依然存在；
- **不是蓝牙服务未运行**：服务处于运行状态。

旧配对清除并完成一次全新配对后，高频重连停止；再把新生成的 HID 实例绑定到小米专用驱动，输入恢复稳定。

#### 修复方式

按顺序执行：

1. `ResetPairing -Force`：只解除 `Xiaomi Focus Pen Pro` 的 Windows BLE 配对，不动蓝牙键盘或其他蓝牙设备；
2. 如果解除后状态仍异常，正常重启 Windows 一次；
3. `FullRepair`：重新完成受控配对，并为新生成的 HID 实例绑定小米驱动；
4. 按“验收”章节测试重启、连续书写、睡眠唤醒和离开后返回。

不要把清除旧配对当作日常操作。设备只要书写稳定，就不要反复取消配对或重装驱动。

也可以直接双击仓库根目录的 `Repair-Pen-OneClick.cmd` 自动完成上述三步，详见下文“断触时的一键修复”。

---

## 断触时的一键修复（CMD）

仓库根目录提供 `Repair-Pen-OneClick.cmd`，适合在笔出现频繁断触时使用。双击后它会自动请求管理员权限，并依次执行：

1. `ResetPairing -Force`：只解除 `Xiaomi Focus Pen Pro` 的旧 BLE 配对，不动蓝牙键盘和其他蓝牙设备；
2. 等待蓝牙状态稳定，然后提示你把笔横向吸附到磁吸充电区；
3. 你贴好笔并按键确认后，自动执行 `FullRepair -Force`：重启 SC96231、在有效窗口内临时绕过 `PenHall`、完成配对并恢复 `PenHall`；
4. 将新生成的 HID 实例绑定到 `oem64.inf`，最后检查 `COL01–COL04` 四个子集合。

使用步骤：

1. 确认 `Repair-Pen-OneClick.cmd` 和 `PianoPenRepair.ps1` 位于同一目录；
2. 双击 `Repair-Pen-OneClick.cmd`，在 UAC 提示中选择“是”；
3. 看到提示后把笔吸附好并保持不动，再按任意键；
4. 窗口显示 `SUCCESS` 后取下笔，实际书写和悬停测试；
5. 如果窗口显示 `FAILED`，按提示正常重启 Windows 一次，重新吸附笔后再运行。

注意事项：

- 它会真实移除这支笔的配对，**不要反复运行，也不要在笔工作正常时随意运行**；
- 运行过程中不要移动吸附在充电区的笔；
- 该 CMD 等价于 `ResetPairing -Force` + `FullRepair`，不会自动重启 Windows；
- 如果中途取消 UAC、笔没有吸附到位或驱动绑定失败，脚本会停止并显示 `FAILED`，不会循环重试；
- 一键流程使用与手动模式相同的补齐/绕过逻辑，同样需要逐台设备按“验收”章节确认稳定性。

---

## 修复链路

```text
磁吸后无法自动配对
  └─ PenHall=255 导致助手拒绝识别
       └─ FullRepair：有效 TxMode + MAC 窗口内临时覆盖 PenHall，完成后恢复

已配对但无触控
  └─ 新 HID 实例被通用 hidbthle.inf 接管而启动失败
       └─ BindDriver：把当前实例绑定到小米 oem64.inf

旧配对反复断触
  └─ 旧 BLE 绑定导致高频重连、HID 子集合反复消失
       └─ ResetPairing -Force → 必要时重启 → FullRepair → BindDriver
```

---

## 使用方法

### 准备

以管理员身份打开 **Windows PowerShell**（不是 PowerShell 7 / pwsh），进入本仓库目录，例如：

```powershell
cd "$env:USERPROFILE\Desktop\PianoPen-Repair"
```

如果仓库在其他位置，改成实际路径。以下命令都用 `powershell.exe` 明确调用 Windows PowerShell 5.1。

查看脚本参数：

```powershell
Get-Help .\PianoPenRepair.ps1
```

### 1. 只读诊断

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PianoPenRepair.ps1 -Mode Diagnose
```

重点查看：

- 四个驱动包是否都存在以及发布后的 `oemXX.inf`；
- HID `1812` 的 `Present / Status / Problem / Inf / Version`；
- `ProblemStatus` 是否为 `0xC00000B9`；
- 配对计划任务和助手进程是否存在；
- SC96231 的 `PenHall / TxMode / MacValid`；
- 蓝牙服务是否运行。

### 2. 备份当前基线（推荐，先做）

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PianoPenRepair.ps1 -Mode BackupBaseline
```

默认在桌面生成 `PianoPen-Baseline-Backup\<时间戳>\` 及同名 `.zip`。内容包括：

- `xiaomi_focus_pen`、`xiaomi_piano_sc96231`、配对助手及扩展、`pianowcnbluetooth` 的 DriverStore 驱动文件；
- 相关 PnP 设备状态、绑定 INF、版本；
- 配对计划任务 XML；
- 配对设备名称清单；
- 系统版本和当前电源方案。

不导出蓝牙配对密钥。**这是配置与驱动文件备份，不是系统还原点，也不是可启动镜像。** 系统还原不可用时，重要系统仍建议另做离线系统镜像备份。备份含厂商二进制和本机信息，请勿提交到仓库。

### 3. 只修复“已配对但无触控 / HID 感叹号”

适用于已配对，但 HID 节点仍使用 `hidbthle.inf` 且报 `CM_PROB_FAILED_START / 0xC00000B9` 的情况：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PianoPenRepair.ps1 -Mode BindDriver
```

如果 HID 父节点完全不存在，先唤醒或连接笔，再运行本模式。

### 4. 完整修复：重新配对 + 绑定新 HID 节点

适用于首次配对、自动配对无反应，或刚清除了旧配对：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PianoPenRepair.ps1 -Mode FullRepair
```

流程：

1. 把笔横向吸附在平板长边中部的磁吸充电区域，保持不动；
2. 按 Enter 后脚本重启 SC96231 设备，重新打开驱动识别窗口；
3. 仅在 `TxMode` 发射位有效且 `PenMac` 有效时临时将 `PenHall` 设为 `1`；
4. 通过助手 `--probe` 轮询，看到 `KnownPairing=True` 即确认配对成功；
5. 无论结果如何都恢复 `PenHall` 原始值；
6. 等待 Windows 为新配对创建 HID 节点，然后自动执行 `BindDriver`，并列出 `COL01–COL04`。

`-Force` 可跳过按 Enter 的确认步骤，但不会跳过吸附笔的步骤。

如果提示没有有效窗口：

- 确认笔已正确吸附、电量不是耗尽；
- 取下笔，等 3 秒，再重新吸附；
- 再运行一次，不要连续反复重启蓝牙控制器。

### 5. 仅清除这支笔的旧配对（破坏性）

只在确认需要清除 `Xiaomi Focus Pen Pro` 的 Windows 配对时使用：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PianoPenRepair.ps1 -Mode ResetPairing -Force
```

脚本通过 Windows Runtime `DeviceInformation.Pairing.UnpairAsync` 只解除这支笔的 BLE 配对。不会动蓝牙键盘、驱动文件，也不会修改 `PenHall`。之后通常需要重新执行 `FullRepair`；如果解除后状态仍混乱，先正常重启一次。

---

## 验收

修复后重新执行 `Diagnose`，应看到：

```text
HID 1812: Present=True Status=OK Problem=0 Inf=oem64.inf Version=1.0.2.1
SC96231: Hall=255 ...（空闲时）
```

并且：

- HID 子集合 `COL01–COL04` 已创建并保持在线；
- 配对助手任务在运行；
- 没有任何常驻的 `PenHall` 临时覆盖；
- Windows 蓝牙列表中连接状态稳定。

实际功能验收建议按顺序进行：

| 优先级 | 测试 | 通过标准 |
|---|---|---|
| P0 | 正常重启一次，不动设置 | 无需重新配对，可直接书写，不再高频断触 |
| P0 | 连续书写/悬停 5–10 分钟 | 不断触，HID 子集合保持在线 |
| P1 | 熄屏/睡眠几分钟后唤醒 | 笔自动恢复，无需重新配对 |
| P1 | 笔离开范围或静置几分钟再拿回 | 能自动重连，不反复连接/断开 |
| P1 | 打开蓝牙设置或开关一次蓝牙 | 连接状态稳定，不触发重连风暴 |
| P2 | 笔身轻捏、双击、滑动、震动 | 记录功能是否生效；不生效不属于本修复范围,可能是驱动未适配 |

本工具最初验证的设备已经通过 P0/P1：重新配对并绑定新 HID 实例后，重启、持续书写、睡眠唤醒、离开后返回和蓝牙页面操作均稳定，基础书写不再断触。你的小米平板8pro首次使用时仍应逐项验收。

---

## 排障对照表

| 现象 | 建议操作 |
|---|---|
| 首次配对、磁吸无反应、助手不识别笔 | 吸附并保持 → `FullRepair` |
| 提示“已连接”但无触控，HID 为 `hidbthle.inf` / code 10 | `Diagnose` → `BindDriver` |
| 旧配对导致高频断触，HID 子集合反复出现/消失 | `ResetPairing -Force` → 必要时重启 → `FullRepair` → 正常重启验收 |
| 之前正常、后来突然无反应 | 先 `Diagnose`，不要先取消配对；若只是回退到通用驱动，执行 `BindDriver` |
| `BindDriver` 提示 INF 未安装 | 说明基础驱动包没装全，先用匹配的基础包补装驱动，再运行本脚本 |
| `FullRepair` 提示没有有效识别窗口 | 检查是否吸附到位、电量是否耗尽；重新吸附后再试 |
| `FullRepair` 后 `KnownPairing=True` 但仍持续重连 | 执行 `ResetPairing -Force`，必要时重启，再重新 `FullRepair` |
| 笔能用，但笔身轻捏/双击/震动无效 | 属于独立的私有手势/触觉功能问题，本工具不修复 |
| 笔点任务栏/自带屏幕键盘比手指慢 | 属于 Windows Shell 的 Pen 输入处理特性，不影响连接稳定性，本工具不处理 |

---

## 安全边界和已知限制

- 脚本只面向 **Xiaomi Pad 8 Pro + 上述 ARM64 驱动栈**；设备型号、硬件 ID、INF 或架构不匹配时会拒绝绑定/修改；
- 不修改原始驱动包目录（例如 `C:\Piano-Base-20261210`）；不对其进行任何写入；
- 不修改已签名的驱动二进制，不绕过驱动签名，不重写蓝牙配对密钥；
- 只对 `PenHall` 做有条件的短时写入，并在 `finally` 中恢复；不会常驻修改该值；
- `Diagnose`、`BackupBaseline`，以及 `BindDriver` 在“已正确绑定且健康”时的无操作路径已在当前机器验证；
- `FullRepair` 已在当前机器完整执行成功：有效识别窗口 → 配对确认 → 恢复 `PenHall` → 绑定 `oem64.inf` → `COL01–COL04` 全部正常；
- `RepairPairing` / `ResetPairing` 的步骤来自本机实际验证成功的受控修复流程；一键 CMD 按顺序调用 `ResetPairing -Force` 和 `FullRepair -Force`，但**整套一键流程尚未在第二台同型号设备上从零端到端重跑**，为保留可用配对也没有在健康设备上执行清除配对测试；首次在其他设备使用前请先备份，并逐项核对输出；
- 本工具不修复小米工程驱动本身的 `PenHall=255` 上报缺陷；再次取消配对后仍可能需要脚本的受控绕过，永久修复需要驱动/助手提供方修正逻辑；
- 笔身轻捏、双击、滑动和震动依赖厂商私有 GATT/HID 协议，当前没有可用的系统级映射，不在本工具范围内；
- 用笔点击任务栏或自带屏幕键盘时，Windows Shell 可能对 Pen/Hover/兼容鼠标事件做额外判定或转换，这与蓝牙连接稳定性无关；
- 本工具不是 Windows 系统镜像或还原点工具，不替代完整的系统备份。

---

## 免责声明

本项目为独立排障脚本，与小米官方无关。修改设备驱动绑定和解除蓝牙配对可能中断当前连接；请先备份并确认设备与版本匹配。因使用本工具产生的风险由使用者自行承担。
