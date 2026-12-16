param(
    [Parameter(Mandatory = $true)][string]$ScriptPath,
    [string]$QueueDir = "$env:LOCALAPPDATA\uac-bridge\tasks",
    [int]$TimeoutSeconds = 120
)

# 供沙箱/无提权能力的通道使用：把载荷投放到队列，等待 ElevatedDaemon 执行并回读日志。
# 本脚本不调用 Start-Process -Verb RunAs，只做文件读写；提权由用户启动的守护进程完成。

$ErrorActionPreference = 'Stop'

function Emit([string]$Status, [string]$Extra = '') {
    Write-Output ('STATUS=' + $Status)
    if ($Extra) { Write-Output $Extra }
}

try {
    $full = [System.IO.Path]::GetFullPath($ScriptPath)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Emit 'ERROR' ('MESSAGE=Script not found: ' + $full)
        exit 1
    }
    if (-not (Test-Path -LiteralPath $QueueDir)) {
        Emit 'NO_DAEMON' ('MESSAGE=Queue dir missing: ' + $QueueDir + ' ; start ElevatedDaemon as admin first')
        exit 4
    }
    $daemonLog = Join-Path $QueueDir '_daemon.log'
    if (-not (Test-Path -LiteralPath $daemonLog)) {
        Emit 'NO_DAEMON' ('MESSAGE=Daemon not running (no _daemon.log). Start ElevatedDaemon.ps1 from an admin PowerShell. Queue=' + $QueueDir)
        exit 4
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $taskFile = Join-Path $QueueDir ($stamp + '.task.ps1')
    $logFile  = Join-Path $QueueDir ($stamp + '.log')
    $doneFile = Join-Path $QueueDir ($stamp + '.done')

    Copy-Item -LiteralPath $full -Destination $taskFile -Force
    Write-Output ('TASK=' + $taskFile)
    Write-Output ('LOG=' + $logFile)
    Write-Output 'Waiting for elevated daemon...'

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $result = ''
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $doneFile) {
            $result = (Get-Content -LiteralPath $doneFile -Raw).Trim()
            if ($result -ne 'RUNNING') { break }
            $result = ''
        }
        Start-Sleep -Milliseconds 400
    }

    if (-not $result) {
        Emit 'TIMEOUT' ('MESSAGE=Daemon did not finish within ' + $TimeoutSeconds + 's. Check ' + $daemonLog)
        exit 3
    }

    Write-Output ('RESULT=' + $result)
    if (Test-Path -LiteralPath $logFile) {
        Write-Output '--- LOG TAIL ---'
        Get-Content -LiteralPath $logFile -Encoding UTF8 -Tail 80
    }
    if ($result -match 'exit=(\d+)') {
        $code = [int]$Matches[1]
        if ($code -eq 0) { Emit 'COMPLETED' } else { Emit 'FAILED' }
        exit $code
    }
    Emit 'ERROR' 'MESSAGE=Unexpected done content'
    exit 1
} catch {
    Emit 'ERROR' ('MESSAGE=' + $_.Exception.Message)
    exit 1
}
