# Windows version of scripts/build-app.sh: builds PilcrowWindows and makes build\windows\Pilcrow-<version>-windows-<arch>.zip
# with the Swift runtime DLLs, the bundled scripts and the help beside Pilcrow.exe. Run scripts/build-core-windows.ps1
# first. Downloads the pinned WebView2 SDK into build\windows\webview2 unless PILCROW_WEBVIEW2_DIR names one.
#   .\scripts\build-app-windows.ps1 [-Configuration debug] [-RuntimeDir <Swift runtime bin folder>]
param(
    [ValidateSet('debug', 'release')][string]$Configuration = 'release',
    [string]$RuntimeDir
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'build\windows'
New-Item -ItemType Directory -Force $out | Out-Null

if (!$env:PILCROW_WEBVIEW2_DIR) {
    $sdk = Join-Path $out 'webview2'
    $version = '1.0.4402.50'
    $marker = Join-Path $sdk ".complete-$version"
    if (!(Test-Path -LiteralPath $marker)) {
        $download = Join-Path $out "webview2-$version.zip"
        $tempSdk = Join-Path $out "webview2-$([guid]::NewGuid())"
        try {
            Invoke-WebRequest -UseBasicParsing -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg" -OutFile $download
            $sha256 = 'ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b'
            if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $sha256) { throw 'WebView2 SDK checksum did not match.' }
            Expand-Archive -LiteralPath $download -DestinationPath $tempSdk
            New-Item -ItemType File -Path (Join-Path $tempSdk ".complete-$version") | Out-Null
            if (Test-Path -LiteralPath $sdk) { Remove-Item -Recurse -Force -LiteralPath $sdk }
            Move-Item -LiteralPath $tempSdk -Destination $sdk
        } finally {
            if (Test-Path -LiteralPath $tempSdk) { Remove-Item -Recurse -Force -LiteralPath $tempSdk }
            if (Test-Path -LiteralPath $download) { Remove-Item -Force -LiteralPath $download }
        }
    }
    $env:PILCROW_WEBVIEW2_DIR = $sdk
}

$app = Join-Path $root 'App'
$swiftVersion = & swift --version
if ($LASTEXITCODE) { throw 'Could not start Swift. Open a shell with the native Swift toolchain and runtime on PATH.' }
if (!$RuntimeDir) {
    $swiftRelease = [regex]::Match(($swiftVersion -join "`n"), 'Swift version ([\d.]+)').Groups[1].Value
    $RuntimeDir = "$env:LOCALAPPDATA\Programs\Swift\Runtimes\$swiftRelease\usr\bin"
}
if (!(Test-Path -LiteralPath (Join-Path $RuntimeDir 'swiftCore.dll'))) { throw 'Set -RuntimeDir to the Swift runtime folder containing swiftCore.dll.' }
$gui = if ($Configuration -eq 'release') { @('-Xlinker', '/SUBSYSTEM:WINDOWS', '-Xlinker', '/ENTRY:mainCRTStartup') }
& swift build --package-path $app --configuration $Configuration --product PilcrowWindows @gui
if ($LASTEXITCODE) { throw 'PilcrowWindows did not build.' }
$bin = & swift build --package-path $app --configuration $Configuration --show-bin-path
if ($LASTEXITCODE) { throw 'Could not locate the Windows executable.' }

# The version is build-app.sh's, so the Mac, Linux and Windows downloads share it.
$releaseLine = Select-String -LiteralPath (Join-Path $root 'scripts\build-app.sh') -Pattern '^release=(.+)$' | Select-Object -First 1
$release = $releaseLine.Matches[0].Groups[1].Value
# App.version (the About window) has to say the same.
$appSwift = Join-Path $root 'App\Sources\PilcrowWindows\App.swift'
if (-not (Select-String -LiteralPath $appSwift -SimpleMatch "static let version = `"$release`"" -Quiet)) {
    throw "App.version in App/Sources/PilcrowWindows/App.swift is not $release."
}
$arch = if ($swiftVersion -match 'aarch64-unknown-windows') { 'arm64' } else { 'x64' }
$variant = if ($Configuration -eq 'debug') { '-debug' } else { '' }
$label = "Pilcrow-$release-windows-$arch$variant"
$bundle = Join-Path $out $label
$stage = Join-Path $out "$label-$([guid]::NewGuid())"
$zip = Join-Path $out "$label.zip"
try {
    New-Item -ItemType Directory -Path $stage | Out-Null
    Copy-Item -LiteralPath (Join-Path $bin 'PilcrowWindows.exe') -Destination (Join-Path $stage 'Pilcrow.exe')
    Copy-Item "$RuntimeDir\*.dll" -Destination $stage
    Copy-Item "$root\vendor\Readability\*.js", "$root\vendor\PBIR\import.js", "$root\windows\INSTALL.md", "$root\LICENSE" -Destination $stage
    $help = New-Item -ItemType Directory -Path (Join-Path $stage 'Help')
    Copy-Item -Recurse -LiteralPath (Join-Path $root 'Help\Pilcrow.help') -Destination $help.FullName
    Copy-Item -LiteralPath (Join-Path $env:PILCROW_WEBVIEW2_DIR 'LICENSE.txt') -Destination (Join-Path $stage 'WebView2-LICENSE.txt')
    if (Test-Path -LiteralPath $bundle) { Remove-Item -Recurse -Force -LiteralPath $bundle }
    Move-Item -LiteralPath $stage -Destination $bundle
    Compress-Archive -Force -Path "$bundle\*" -DestinationPath $zip
    Write-Output $zip
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -Recurse -Force -LiteralPath $stage }
}
