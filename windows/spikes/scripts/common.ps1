$ErrorActionPreference = 'Stop'
$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$script:BuildDir = Join-Path $RepoRoot 'windows\build'
New-Item -ItemType Directory -Force $BuildDir | Out-Null

function Show-Disk([string]$When) {
    $drive = Get-PSDrive -Name ($RepoRoot.Substring(0, 1))
    $freeGB = [math]::Round($drive.Free / 1GB, 2)
    $usedGB = [math]::Round($drive.Used / 1GB, 2)
    Write-Host "DISK $When free=${freeGB}GB used=${usedGB}GB"
    if ($env:GITHUB_STEP_SUMMARY) {
        "- Disk $When`: ${freeGB} GB free" | Out-File -Append $env:GITHUB_STEP_SUMMARY
    }
}

function Show-Size([string]$Path) {
    if (Test-Path $Path) {
        $bytes = (Get-ChildItem $Path -Recurse -File -ErrorAction SilentlyContinue |
            Measure-Object Length -Sum).Sum
        Write-Host ("SIZE {0} {1:N1} MB" -f $Path, ($bytes / 1MB))
    } else {
        Write-Host "SIZE $Path (missing)"
    }
}

function Invoke-Checked([string]$What, [scriptblock]$Body) {
    Write-Host "== $What"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    & $Body
    if ($LASTEXITCODE -ne 0) { throw "$What failed with exit code $LASTEXITCODE" }
    $timer.Stop()
    Write-Host ("TIME {0} {1:N1}s" -f $What, $timer.Elapsed.TotalSeconds)
}
