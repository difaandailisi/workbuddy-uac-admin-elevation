param(
    [string]$QueueDir = "$env:LOCALAPPDATA\uac-bridge\tasks",
    [int]$PollMs = 800
)

# 必须在已提权的管理员 PowerShell 中启动本进程。
# 它轮询 QueueDir 里的 *.task.ps1，以当前(管理员)身份执行，写 .log 和 .done。
# 沙箱内的 AI 只需向 QueueDir 投放载荷并轮询结果，无需自己发起 UAC。

$ErrorActionPreference = 'Continue'
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Write-DaemonLog([string]$Text) {
    try { [System.IO.File]::AppendAllText($DaemonLog, $Text + [Environment]::NewLine, $utf8Bom) } catch {}
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'ERROR: ElevatedDaemon must be started from an ADMIN PowerShell (right-click > Run as administrator).'
    exit 1
}

if (-not (Test-Path -LiteralPath $QueueDir)) {
    New-Item -ItemType Directory -Path $QueueDir -Force | Out-Null
}
$DaemonLog = Join-Path $QueueDir '_daemon.log'
Write-DaemonLog ('[DAEMON] START ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' admin=True user=' + $identity.Name)
Write-Host "ElevatedDaemon running. Watching: $QueueDir"
Write-Host 'Press Ctrl+C to stop. Tasks: *.task.ps1  ->  *.log + *.done'

$processed = 0
while ($true) {
    $tasks = @(Get-ChildItem -LiteralPath $QueueDir -Filter '*.task.ps1' -File -ErrorAction SilentlyContinue)
    foreach ($task in $tasks) {
        $base = $task.FullName.Substring(0, $task.FullName.Length - '.task.ps1'.Length)
        $doneFile = $base + '.done'
        $logFile = $base + '.log'
        if (Test-Path -LiteralPath $doneFile) { continue }

        # claim：写占位 done 防止重复执行（完成后覆盖为真实结果）
        try {
            [System.IO.File]::WriteAllText($doneFile, 'RUNNING', $utf8Bom)
        } catch {
            Write-DaemonLog ('[DAEMON] CLAIM_FAIL ' + $task.Name + ' ' + $_.Exception.Message)
            continue
        }

        [System.IO.File]::WriteAllText(
            $logFile,
            '[DAEMON] START ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' admin=True' + [Environment]::NewLine,
            $utf8Bom
        )
        $exitCode = 0
        try {
            $global:LASTEXITCODE = $null
            $out = & $task.FullName *>&1 | Out-String
            if ($out -and $out.Trim().Length -gt 0) {
                [System.IO.File]::AppendAllText($logFile, $out.TrimEnd() + [Environment]::NewLine, $utf8Bom)
            }
            if ($null -ne $global:LASTEXITCODE) { $exitCode = [int]$global:LASTEXITCODE }
        } catch {
            [System.IO.File]::AppendAllText($logFile, '[DAEMON] ERROR ' + $_.Exception.Message + [Environment]::NewLine, $utf8Bom)
            $exitCode = 1
        }
        [System.IO.File]::AppendAllText(
            $logFile,
            '[DAEMON] DONE exit=' + $exitCode + ' ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + [Environment]::NewLine,
            $utf8Bom
        )
        [System.IO.File]::WriteAllText($doneFile, ('exit=' + $exitCode), $utf8Bom)
        $processed++
        Write-DaemonLog ('[DAEMON] PROCESSED ' + $task.Name + ' exit=' + $exitCode)
    }
    Start-Sleep -Milliseconds $PollMs
}
