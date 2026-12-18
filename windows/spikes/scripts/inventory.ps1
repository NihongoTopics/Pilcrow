. (Join-Path $PSScriptRoot 'common.ps1')

Write-Host "OS: $([Environment]::OSVersion.VersionString)"
Write-Host "Arch: $env:PROCESSOR_ARCHITECTURE"
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Write-Host "CPU: $($cpu.Name) cores=$($cpu.NumberOfCores) logical=$($cpu.NumberOfLogicalProcessors)"
$ram = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
Write-Host ("RAM: {0:N1} GB" -f ($ram / 1GB))
Show-Disk 'at start'

foreach ($tool in 'git', 'dotnet', 'winget', 'cmake', 'ninja', 'python', 'rustc', 'cargo', 'protoc', 'swift') {
    $found = Get-Command $tool -ErrorAction SilentlyContinue
    if ($found) {
        $version = (& $tool --version 2>&1 | Select-Object -First 1)
        Write-Host "TOOL $tool $($found.Source) :: $version"
    } else {
        Write-Host "TOOL $tool (not found)"
    }
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
    & $vswhere -all -products * -format json |
        ConvertFrom-Json |
        ForEach-Object { Write-Host "VS $($_.displayName) $($_.installationVersion) $($_.installationPath)" }
} else {
    Write-Host 'VS vswhere (not found)'
}

if (Get-Command dotnet -ErrorAction SilentlyContinue) {
    Write-Host 'dotnet SDKs:'
    dotnet --list-sdks
}
