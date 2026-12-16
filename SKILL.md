---
name: uac-admin-elevation
description: Windows 管理员权限（UAC）授权与提权执行技能。当操作返回“拒绝访问 / Access denied”或需要修改 HKLM 注册表、Windows 服务、计划任务、Program Files、ProgramData、Windows 目录或其他受 ACL 保护的系统资源时使用；也用于用户主动说“用管理员权限运行”“申请 UAC”“提权执行”。流程是检测当前是否已是管理员，生成最小化 PowerShell 载荷脚本，通过 UAC 弹窗请用户点击“是”，把载荷输出写入日志并回读校验，并明确区分 COMPLETED / CANCELLED / TIMEOUT / FAILED。Windows UAC elevation helper for WorkBuddy
license: MIT
metadata:
  version: "1.1.0"
  author: WorkBuddy
  platform: windows
---

# UAC 管理员授权

在 Windows 上执行需要管理员权限的操作时，用这个流程向用户发起 UAC 授权。禁止假装提权成功；一切以日志和实际校验为准。

## 何时使用

- 命令报“拒绝访问 / Access denied / 请求的操作需要提升”
- 要写 HKLM、服务、计划任务、系统目录、Program Files、ProgramData 或受 ACL 保护的文件
- 用户明确要求“管理员权限运行”“UAC 提权”

注意：当前 PowerShell 已是管理员时无需弹 UAC，脚本会直接执行载荷并标记 `ALREADY_ADMIN=TRUE`。

## 安全规则

- 只把完成任务所需的最小操作写进载荷，不夹带无关删除或配置修改。
- 不要自动点击 UAC、绕过安全桌面或关闭 UAC；必须由用户亲自在 UAC 弹窗点“是”。
- 删除类操作先获得用户确认（或用户已明确授权）；优先备份或记录清单；使用 `-LiteralPath`，避免通配符误伤。
- 用户取消一次后停止并报告，不要循环重试；只有用户再次要求才重试。
- 载荷脚本不要用交互式 `Read-Host`；提权进程必须能无人值守跑完。
- 载荷脚本兼容 Windows PowerShell 5.1 和 PowerShell 7；中文路径一律用 `-LiteralPath`。

## 两种执行模式（先选模式）

| 模式 | 什么时候用 | 调用脚本 |
|---|---|---|
| A · 直接提权 | 调用通道本身能弹 UAC（真实交互终端、已管理员会话） | `scripts\Invoke-Elevated.ps1`（下方原流程） |
| B · 守护进程桥接 | 沙箱/受限通道里 `Start-Process -Verb RunAs` 报"拒绝访问"，弹不出 UAC 时使用 | `scripts\Submit-ElevatedTask.ps1` + 用户先启动 `scripts\ElevatedDaemon.ps1` |

**背景（v1.1.0 新增模式 B 的原因）**：部分 AI 工具/沙箱通道运行在非管理员且受限的环境里，直接 `Start-Process -Verb RunAs` 会被安全策略拦截（表现为 STATUS=UAC_FAILED、"拒绝访问"，UAC 弹窗根本不出现）；而同一脚本在用户的管理员终端里能正常得到 `ALREADY_ADMIN=TRUE / COMPLETED`。这说明问题在调用通道是否有提权能力，而不在脚本本身。**当 AI 从这类受限工具通道调用时，改用模式 B。**

### 模式 B 操作步骤

1. 让用户用**管理员 PowerShell** 启动一次守护进程（右键"以管理员身份运行"）：
   ```powershell
   & "$HOME\.workbuddy\skills\uac-admin-elevation\scripts\ElevatedDaemon.ps1"
   ```
   保持该窗口开着。它轮询 `%LOCALAPPDATA%\uac-bridge\tasks`。
2. 生成载荷脚本（同下方"步骤 1"，只读/最小操作优先）。
3. 从沙箱调用提交脚本（只读写文件，不碰 RunAs）：
   ```powershell
   & "$HOME\.workbuddy\skills\uac-admin-elevation\scripts\Submit-ElevatedTask.ps1" -ScriptPath "$env:TEMP\uac_task.ps1" -TimeoutSeconds 120
   ```
4. 读回 `STATUS` 与 `LOG`；若 `NO_DAEMON`，说明守护进程没启动，请用户启动后再试，不要改走 RunAs。

## 工作流程（模式 A：直接提权）

### 1. 先生成载荷脚本

把要管理员身份执行的操作写成一个独立 `.ps1`，例如 `%TEMP%\uac_task.ps1`：

- 用 UTF-8（带 BOM）保存，避免中文乱码。
- 脚本内显式写清楚操作对象；结束时输出验证结果（如 `Test-Path`、`Get-Service`、`Get-ItemProperty`）。
- 不要依赖当前工作目录；全部用绝对路径。
- 失败时 `exit 1`，成功时 `exit 0`。

示例：

```powershell
$target = 'C:\ProgramData\SomeApp'
if (Test-Path -LiteralPath $target) {
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
}
"VERIFY_EXISTS=$(Test-Path -LiteralPath $target)"
```

### 2. 调用提权包装脚本

使用本技能目录下的 `scripts\Invoke-Elevated.ps1`，不要自己临时拼 `Start-Process -Verb RunAs`（包装脚本负责取消、超时与日志）。

```powershell
$skill = Join-Path $HOME '.workbuddy\skills\uac-admin-elevation'
& "$skill\scripts\Invoke-Elevated.ps1" `
  -ScriptPath "$env:TEMP\uac_task.ps1" `
  -LogPath "$env:TEMP\uac_task.log" `
  -TimeoutSeconds 300
```

如果技能安装在其他目录，把 `$skill` 改成实际目录即可。

- Windows PowerShell 用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...` 调用；PowerShell 7 可用 `pwsh`。
- 运行前先告诉用户：**“会弹一次 UAC 管理员授权，请点‘是’”**。
- 如果工具调用超时短于 `-TimeoutSeconds`：把工具超时设到至少 300 秒，或加 `-NoWait` 后轮询 `-LogPath` 是否出现 `[UAC] DONE`，或用后台任务运行。
- 不要并发启动多个提权进程；等前一个结束或取消后再继续。

### 3. 根据 STATUS 处理

包装脚本会输出 `STATUS=...`、`EXIT_CODE=...`、`LOG=...` 和日志尾部：

| STATUS | 含义 | 处理 |
|---|---|---|
| `COMPLETED` 且 `EXIT_CODE=0` | 用户已授权且载荷成功 | 读日志尾部，按载荷输出做最终校验后再汇报成功 |
| `CANCELLED` | 用户在 UAC 点“否”或关闭弹窗 | 告知“未获得管理员授权，未执行”；不要重试，除非用户再次要求 |
| `TIMEOUT` | 等不到提权进程结束 | 先读日志；不要立刻重开第二次 UAC |
| `UAC_FAILED` / `ERROR` / 非 0 退出码 | 弹窗失败或载荷失败 | 汇报错误原文与日志，不得声称已修改成功 |

### 4. 验证与收尾

- 不能只看 `COMPLETED`；必须确认实际结果（文件不存在、服务不存在、注册表值已变、计划任务已删等）。
- 临时 `.ps1` 和 `.log` 按需保留；排查问题时把日志路径告诉用户。