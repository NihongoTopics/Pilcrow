. (Join-Path $PSScriptRoot 'common.ps1')

# Swift Package Manager needs Developer Mode (symlinks) on Windows.
$devMode = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
New-Item -Path $devMode -Force | Out-Null
Set-ItemProperty -Path $devMode -Name AllowDevelopmentWithoutDevLicense -Value 1 -Type DWord

Invoke-Checked 'winget install Swift.Toolchain 6.4.4' {
    winget install --id Swift.Toolchain --version 6.4.4 --exact --source winget `
        --accept-package-agreements --accept-source-agreements --disable-interactivity
}

# winget updates the registry PATH; this shell does not see it.
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path', 'User')

$version = (swift --version 2>&1 | Select-Object -First 1)
Write-Host "swift: $version"
if ($version -notmatch '6\.4\.4') { throw "expected Swift 6.4.4, got: $version" }
Show-Disk 'after Swift install'
