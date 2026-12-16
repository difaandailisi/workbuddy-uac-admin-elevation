param(
    [Parameter(Mandatory = $true)][string]$ScriptPath,
    [string]$LogPath = '',
    [int]$TimeoutSeconds = 300,
    [switch]$NoWait
)

$ErrorActionPreference = 'Stop'

function Write-Result([string]$Status, [string]$ExitCode = '', [string]$LogFile = '') {
    Write-Output ('STATUS=' + $Status)
    if ($ExitCode -ne '') { Write-Output ('EXIT_CODE=' + $ExitCode) }
    if ($LogFile -ne '') { Write-Output ('LOG=' + $LogFile) }
}

function Write-LogTail([string]$LogFile, [int]$Lines = 80) {
    if (Test-Path -LiteralPath $LogFile -PathType Leaf) {
        try {
            $tail = Get-Content -LiteralPath $LogFile -Encoding UTF8 -Tail $Lines -ErrorAction Stop
            if ($tail) {
                Write-Output '--- LOG TAIL ---'
                foreach ($line in $tail) { Write-Output $line }
            }
        } catch {
            Write-Output ('LOG_READ_ERROR=' + $_.Exception.Message)
        }
    } else {
        Write-Output 'LOG_NOT_FOUND'
    }
}

function ConvertTo-QuotedArg([string]$Value) {
    if ($Value -match '[\s"]') {
        return '"' + ($Value -replace '"', '\"') + '"'
    }
    return $Value
}

try {
    $scriptFull = [System.IO.Path]::GetFullPath($ScriptPath)
    if (-not (Test-Path -LiteralPath $scriptFull -PathType Leaf)) {
        Write-Result 'ERROR'
        Write-Output ('MESSAGE=Script not found: ' + $scriptFull)
        exit 1
    }

    if ([string]::IsNullOrWhiteSpace($LogPath)) {
        $LogPath = Join-Path $env:TEMP ('uac-elevated-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    }
    $logFull = [System.IO.Path]::GetFullPath($LogPath)
    $logParent = Split-Path -Parent $logFull
    if ($logParent -and -not (Test-Path -LiteralPath $logParent)) {
        New-Item -ItemType Directory -Path $logParent -Force | Out-Null
    }

    $runner = Join-Path $PSScriptRoot 'ElevatedRunner.ps1'
    if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) {
        Write-Result 'ERROR'
        Write-Output ('MESSAGE=Runner not found: ' + $runner)
        exit 1
    }

    $shellPath = (Get-Process -Id $PID).Path
    if ([string]::IsNullOrWhiteSpace($shellPath) -or -not (Test-Path -LiteralPath $shellPath)) {
        $shellPath = 'powershell.exe'
    }

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    if ($isAdmin) {
        & $shellPath -NoProfile -ExecutionPolicy Bypass -File $runner -TargetScript $scriptFull -LogPath $logFull | Out-Null
        $code = $LASTEXITCODE
        Write-Output 'ALREADY_ADMIN=TRUE'
        Write-Result 'COMPLETED' ([string]$code) $logFull
        Write-LogTail $logFull
        exit ([int]$code)
    }

    $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ' +
        (ConvertTo-QuotedArg $runner) +
        ' -TargetScript ' + (ConvertTo-QuotedArg $scriptFull) +
        ' -LogPath ' + (ConvertTo-QuotedArg $logFull)

    if ($NoWait) {
        try {
            Start-Process -FilePath $shellPath -Verb RunAs -ArgumentList $argLine -ErrorAction Stop | Out-Null
            Write-Output 'ALREADY_ADMIN=FALSE'
            Write-Result 'UAC_PROMPTED' '' $logFull
            exit 0
        } catch {
            Write-Output 'ALREADY_ADMIN=FALSE'
            $msg = $_.Exception.Message
            if ($msg -match '取消|canceled|cancelled|1223') {
                Write-Result 'CANCELLED' '' $logFull
                exit 2
            }
            Write-Result 'UAC_FAILED' '' $logFull
            Write-Output ('MESSAGE=' + $msg)
            exit 2
        }
    }

    try {
        $proc = Start-Process -FilePath $shellPath -Verb RunAs -ArgumentList $argLine -PassThru -ErrorAction Stop
    } catch {
        Write-Output 'ALREADY_ADMIN=FALSE'
        $msg = $_.Exception.Message
        if ($msg -match '取消|canceled|cancelled|1223') {
            Write-Result 'CANCELLED' '' $logFull
            Write-Output 'MESSAGE=User cancelled the UAC prompt.'
            exit 2
        }
        Write-Result 'UAC_FAILED' '' $logFull
        Write-Output ('MESSAGE=' + $msg)
        exit 2
    }

    $timeoutMs = [Math]::Max(1000, $TimeoutSeconds * 1000)
    if ($proc.WaitForExit($timeoutMs)) {
        $code = $proc.ExitCode
        Write-Output 'ALREADY_ADMIN=FALSE'
        Write-Result 'COMPLETED' ([string]$code) $logFull
        Write-LogTail $logFull
        exit ([int]$code)
    }

    Write-Output 'ALREADY_ADMIN=FALSE'
    Write-Result 'TIMEOUT' '' $logFull
    Write-Output ('MESSAGE=Elevated process did not finish within ' + $TimeoutSeconds + ' seconds. Check the log before retrying.')
    Write-LogTail $logFull
    exit 3
} catch {
    Write-Result 'ERROR' '' $LogPath
    Write-Output ('MESSAGE=' + $_.Exception.Message)
    exit 1
}