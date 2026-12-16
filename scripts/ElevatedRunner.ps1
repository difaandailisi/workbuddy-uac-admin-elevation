param(
    [Parameter(Mandatory = $true)][string]$TargetScript,
    [Parameter(Mandatory = $true)][string]$LogPath
)

$ErrorActionPreference = 'Continue'
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Add-RunnerLog([string]$Text) {
    try {
        [System.IO.File]::AppendAllText($LogPath, $Text + [Environment]::NewLine, $utf8Bom)
    } catch {
    }
}

try {
    [System.IO.File]::WriteAllText(
        $LogPath,
        '[UAC] START ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' admin=True' + [Environment]::NewLine,
        $utf8Bom
    )
} catch {
}

$exitCode = 0
try {
    if (-not (Test-Path -LiteralPath $TargetScript -PathType Leaf)) {
        throw "Target script not found: $TargetScript"
    }
    $global:LASTEXITCODE = $null
    $output = & $TargetScript *>&1 | Out-String
    if ($output -and $output.Trim().Length -gt 0) {
        Add-RunnerLog $output.TrimEnd()
    }
    if ($null -ne $LASTEXITCODE) {
        $exitCode = [int]$LASTEXITCODE
    }
} catch {
    Add-RunnerLog ('[UAC] ERROR ' + $_.Exception.Message)
    $exitCode = 1
}

Add-RunnerLog ('[UAC] DONE exit=' + $exitCode + ' ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
exit $exitCode