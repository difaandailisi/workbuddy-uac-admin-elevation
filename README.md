# WorkBuddy UAC Admin Elevation Skill

一个给 [WorkBuddy](https://www.codebuddy.cn/) 使用的 Windows 技能：在需要管理员权限时，把 PowerShell 载荷以管理员身份运行，返回可核验的执行状态与日志。

提供两种模式：**A · 直接 UAC 提权**（交互终端）和 **B · 守护进程桥接**（给沙箱 / 无提权能力的 AI 工具通道用）。

MIT License · Windows 10/11 · PowerShell 5.1+ / PowerShell 7+

## 它能做什么

- 检测当前进程是否已经是管理员权限
- 生成最小化的提权载荷脚本
- 模式 A：通过 UAC 弹窗请用户亲自点"是"
- 模式 B：借助用户启动的管理员守护进程，让受限通道也能执行提权载荷
- 用管理员权限运行载荷，并把输出写入 UTF-8 日志
- 明确区分 `COMPLETED` / `CANCELLED` / `TIMEOUT` / `UAC_FAILED` / `NO_DAEMON` / `FAILED`
- 用户取消 UAC 后停止，不会循环弹窗
- 要求根据日志与实际结果做二次验证，避免误报成功

## 目录结构

```text
workbuddy-uac-admin-elevation/
├── SKILL.md
├── scripts/
│   ├── Invoke-Elevated.ps1       # 模式 A：直接 UAC 提权包装器
│   ├── ElevatedRunner.ps1        # 模式 A：提权后实际执行载荷
│   ├── ElevatedDaemon.ps1        # 模式 B：管理员守护进程（用户启动一次）
│   └── Submit-ElevatedTask.ps1   # 模式 B：受限通道提交载荷并回读结果
├── README.md
├── LICENSE
└── .gitignore
```

## 安装到 WorkBuddy

WorkBuddy 会在以下目录扫描本地技能：

```text
%USERPROFILE%\.workbuddy\skills\
```

直接克隆到技能目录即可：

```powershell
$dst = Join-Path $HOME '.workbuddy\skills\uac-admin-elevation'
git clone https://github.com/difaandailisi/workbuddy-uac-admin-elevation.git $dst
```

安装后重启 WorkBuddy，在技能列表中看到 `uac-admin-elevation` 即可。

也可以手动把本仓库的 `SKILL.md` 和 `scripts\` 放到：

```text
C:\Users\<你的用户名>\.workbuddy\skills\uac-admin-elevation\
```

## 选哪种模式

| 场景 | 模式 | 说明 |
|---|---|---|
| 真实交互终端、已是管理员会话 | A | 直接提权或免弹窗执行 |
| 终端能正常弹 UAC | A | 用户点"是"后执行 |
| AI 工具 / 沙箱通道，`RunAs` 报"拒绝访问"、弹窗出不来 | B | 走守护进程桥接 |

**为什么会有模式 B**：部分 AI 工具运行在非管理员且受限的通道里，直接 `Start-Process -Verb RunAs` 会被安全策略拦截，UAC 弹窗根本不出现；同一脚本在用户自己的管理员终端里却完全正常。问题在调用通道的提权能力，不在脚本。模式 B 让这类通道只做文件读写，提权交给用户启动的守护进程。

## 模式 A：直接 UAC 提权

在 WorkBuddy 中直接说"用管理员权限执行"等，触发后把操作写进临时 `.ps1` 载荷，再调用：

```powershell
$skill = Join-Path $HOME '.workbuddy\skills\uac-admin-elevation'
& "$skill\scripts\Invoke-Elevated.ps1" `
  -ScriptPath "$env:TEMP\uac_task.ps1" `
  -LogPath "$env:TEMP\uac_task.log" `
  -TimeoutSeconds 300
```

也可加 `-NoWait`：发起 UAC 后立即返回，由调用方轮询日志中的 `[UAC] DONE`。

## 模式 B：守护进程桥接

### 1. 用户启动一次管理员守护进程

用**管理员 PowerShell**（右键"以管理员身份运行"）执行：

```powershell
& "$HOME\.workbuddy\skills\uac-admin-elevation\scripts\ElevatedDaemon.ps1"
```

窗口显示 `ElevatedDaemon running. Watching: ...` 后保持开着。它轮询 `%LOCALAPPDATA%\uac-bridge\tasks` 里的 `*.task.ps1`。

### 2. 受限通道提交载荷

AI/沙箱侧（不碰 RunAs，只读写文件）：

```powershell
& "$HOME\.workbuddy\skills\uac-admin-elevation\scripts\Submit-ElevatedTask.ps1" `
  -ScriptPath "$env:TEMP\uac_task.ps1" -TimeoutSeconds 120
```

提交脚本把载荷复制进队列，等守护进程执行完，回读 `.log` 与 `.done`，输出 `STATUS` 和日志尾部。

### 3. 返回状态

| STATUS | 含义 |
|---|---|
| `COMPLETED` | 守护进程已执行且载荷退出码 0（仍需按载荷输出做实际校验） |
| `FAILED` | 已执行但载荷退出码非 0 |
| `NO_DAEMON` | 守护进程未启动（没有 `_daemon.log`），请用户先启动 |
| `TIMEOUT` | 超时未等到 `.done`，查看 `_daemon.log` |
| `ERROR` | 参数或路径错误 |

## 载荷脚本示例

```powershell
$target = 'C:\ProgramData\SomeApp'
if (Test-Path -LiteralPath $target) {
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
}
"VERIFY_EXISTS=$(Test-Path -LiteralPath $target)"
exit 0
```

载荷建议用 UTF-8（带 BOM）保存；所有路径使用绝对路径和 `-LiteralPath`；不要包含 `Read-Host` 等交互命令。

## 安全原则

- 不自动点击 UAC、不绕过安全桌面、不关闭 UAC。
- 模式 A 的权限申请必须由用户亲自在 UAC 弹窗点"是"。
- 模式 B 的守护进程必须由用户自己以管理员身份启动；AI 侧不得试图绕过或自行提权。
- 只把完成任务所需的最小操作放进载荷脚本。
- 删除类操作先获得用户确认，优先备份或记录清单。
- 用户取消后不循环重试。
- 不以 `COMPLETED` 代替真实校验，必须确认目标文件、服务、注册表或计划任务的实际状态。

## 测试

- `SKILL.md` 通过 `quick_validate.py` 格式校验
- 所有 PowerShell 脚本通过语法解析
- 模式 A 已在 Windows 上实测：用户终端里 `ALREADY_ADMIN=TRUE / COMPLETED`，载荷以管理员身份运行，退出码 `0`
- 模式 B 的 `Submit-ElevatedTask.ps1` 已实测：守护进程未启动时正确返回 `NO_DAEMON`，不空等、不绕过

## 版本

- 1.1.0 — 新增模式 B（守护进程桥接），支持沙箱/受限 AI 工具通道
- 1.0.0 — 初始版本，模式 A（直接 UAC 提权）

## License

[MIT](LICENSE)
