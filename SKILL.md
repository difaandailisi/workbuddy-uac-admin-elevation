---
name: uac-admin-elevation
description: Windows 管理员权限（UAC）授权与提权执行技能。当操作返回“拒绝访问 / Access denied”或需要修改 HKLM 注册表、Windows 服务、计划任务、Program Files、ProgramData、Windows 目录或其他受 ACL 保护的系统资源时使用；也用于用户主动说“用管理员权限运行”“申请 UAC”“提权执行”。流程是检测当前是否已是管理员，生成最小化 PowerShell 载荷脚本，通过 UAC 弹窗请用户点击“是”，把载荷输出写入日志并回读校验，并明确区分 COMPLETED / CANCELLED / TIMEOUT / FAILED。Windows UAC elevation helper for WorkBuddy
license: MIT
metadata:
  version: "1.0.0"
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

## 工作流程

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