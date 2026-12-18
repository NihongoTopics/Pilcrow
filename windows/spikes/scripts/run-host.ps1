. (Join-Path $PSScriptRoot 'common.ps1')

$hostProject = Join-Path $PSScriptRoot '..\host\Host.csproj'
Invoke-Checked 'dotnet build spike host' {
    dotnet build $hostProject -c Release
}

$runDir = Join-Path $BuildDir 'run'
if (Test-Path $runDir) { Remove-Item $runDir -Recurse -Force }
New-Item -ItemType Directory -Force $runDir | Out-Null

$hostOut = Join-Path $PSScriptRoot '..\host\bin\Release\net8.0'
Copy-Item (Join-Path $hostOut '*') $runDir -Recurse

$swiftBin = Join-Path $BuildDir 'core\.build\release'
Copy-Item (Join-Path $swiftBin 'PilcrowCore.dll') $runDir
Copy-Item (Join-Path $swiftBin 'PilcrowCoreHelper.exe') (Join-Path $runDir 'PilcrowCore.exe')

# Swift runtime DLLs from the toolchain, beside the host as an MSIX would
# ship them.
$swiftExe = (Get-Command swift).Source
$toolchainBin = Split-Path $swiftExe
Get-ChildItem $toolchainBin -Filter '*.dll' | Copy-Item -Destination $runDir
Write-Host "Swift runtime DLLs copied from $toolchainBin"

# Bundled scripts beside the executables: one candidate package layout.
Copy-Item (Join-Path $RepoRoot 'vendor\Readability\*.js') $runDir
Copy-Item (Join-Path $RepoRoot 'vendor\PBIR\import.js') $runDir

Push-Location $runDir
try {
    Invoke-Checked 'host: DLL façade' { .\Host.exe dll }
    # script-load may crash the process; that outcome is the spike result,
    # so report it without failing this step.
    Write-Host '== host: DLL script-load (crash is data)'
    .\Host.exe dll-script
    Write-Host "script-load exit code: $LASTEXITCODE"
    $global:LASTEXITCODE = 0
    Invoke-Checked 'host: helper process' { .\Host.exe helper .\PilcrowCore.exe }
} finally {
    Pop-Location
}
Show-Disk 'at end'
