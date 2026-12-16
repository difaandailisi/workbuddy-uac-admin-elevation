# WorkBuddy UAC Admin Elevation Skill

一个给 [WorkBuddy](https://www.codebuddy.cn/) 使用的 Windows 技能：在需要管理员权限时，向用户发起 UAC 授权，把 PowerShell 载荷以管理员身份运行，返回可核验的执行状态与日志。

MIT License · Windows 10/11 · PowerShell 5.1+ / PowerShell 7+

## 它能做什么

- 检测当前进程是否已经是管理员权限
- 生成最小化的提权载荷脚本
- 通过 UAC 弹窗请用户亲自点“是”
- 用管理员权限运行载荷，并把输出写入 UTF-8 日志
- 明确区分 `COMPLETED` / `CANCELLED` / `TIMEOUT` / `UAC_FAILED`
- 用户取消 UAC 后停止，不会循环弹窗
- 要求根据日志与实际结果做二次验证，避免误报成功

## 目录结构

```text
workbuddy-uac-admin-elevation/
├── SKILL.md
├── scripts/
│   ├── Invoke-Elevated.ps1
│   └── ElevatedRunner.ps1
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

## 使用方式

在 WorkBuddy 中直接说：

- “这个操作被拒绝访问了，用管理员权限执行”
- “申请 UAC 提权，修改 HKLM 注册表 / 删除服务 / 删除计划任务”
- “用管理员权限运行这个 PowerShell 脚本”

技能触发后，先把需要管理员执行的操作写进一个临时的 `.ps1` 载荷文件，再调用：

```powershell
$skill = Join-Path $HOME '.workbuddy\skills\uac-admin-elevation'
& "$skill\scripts\Invoke-Elevated.ps1" `
  -ScriptPath "$env:TEMP\uac_task.ps1" `
  -LogPath "$env:TEMP\uac_task.log" `
  -TimeoutSeconds 300
```

也可以加 `-NoWait`：发起 UAC 后立即返回，由调用方轮询日志中的 `[UAC] DONE`。

### 载荷脚本示例

```powershell
$target = 'C:\ProgramData\SomeApp'
if (Test-Path -LiteralPath $target) {
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
}
"VERIFY_EXISTS=$(Test-Path -LiteralPath $target)"
exit 0
```

载荷建议用 UTF-8（带 BOM）保存；所有路径使用绝对路径和 `-LiteralPath`；不要包含 `Read-Host` 等交互命令。

## 返回状态

`Invoke-Elevated.ps1` 会输出：

```text
ALREADY_ADMIN=FALSE
STATUS=COMPLETED
EXIT_CODE=0
LOG=C:\Users\...\uac_task.log
--- LOG TAIL ---
...
```

| STATUS | 含义 |
|---|---|
| `COMPLETED` | 用户已授权，载荷已运行（需结合 `EXIT_CODE` 判断载荷是否成功） |
| `CANCELLED` | 用户在 UAC 弹窗点了“否”或关闭了弹窗 |
| `TIMEOUT` | 在 `-TimeoutSeconds` 内等不到提权进程结束 |
| `UAC_FAILED` | UAC 弹窗未能启动或启动失败 |
| `ERROR` | 参数、载荷路径或脚本运行出错 |

## 安全原则

- 不自动点击 UAC、不绕过安全桌面、不关闭 UAC。
- 权限申请必须由用户亲自在 UAC 弹窗点“是”。
- 只把完成任务所需的最小操作放进载荷脚本。
- 删除类操作先获得用户确认，优先备份或记录清单。
- 用户取消后不循环重试。
- 不以 `COMPLETED` 代替真实校验，必须确认目标文件、服务、注册表或计划任务的实际状态。

## 测试

- `SKILL.md` 通过 `quick_validate.py` 格式校验
- 两个 PowerShell 脚本通过 PowerShell 语法解析
- 已在 Windows 上用真实 UAC 弹窗实测：用户授权后载荷以管理员身份运行，退出码 `0`，日志与结果文件确认 `ADMIN=True`

## License

[MIT](LICENSE)