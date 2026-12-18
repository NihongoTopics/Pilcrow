. (Join-Path $PSScriptRoot 'common.ps1')

# protoc for anki_proto's build script. bridge/.cargo/config.toml names
# Homebrew's protoc (for the Mac); PROTOC in the environment wins.
# Pinned release; win64 binary also runs on arm64 under emulation.
$protocVersion = '29.3'
$protocDir = Join-Path $BuildDir "protoc-$protocVersion"
if (-not (Test-Path (Join-Path $protocDir 'bin\protoc.exe'))) {
    $zip = Join-Path $BuildDir "protoc-$protocVersion-win64.zip"
    Invoke-WebRequest -Uri "https://github.com/protocolbuffers/protobuf/releases/download/v$protocVersion/protoc-$protocVersion-win64.zip" -OutFile $zip
    Expand-Archive $zip -DestinationPath $protocDir -Force
}
$env:PROTOC = Join-Path $protocDir 'bin\protoc.exe'
& $env:PROTOC --version

$env:CARGO_TARGET_DIR = Join-Path $BuildDir 'rust'
$env:DESCRIPTORS_BIN = Join-Path $BuildDir 'anki_descriptors.bin'

Push-Location (Join-Path $RepoRoot 'bridge')
try {
    # bridge/rust-toolchain.toml pins Rust 1.97.1 through rustup.
    Invoke-Checked 'cargo build ankibridge + codegen (release)' {
        cargo build --release -p ankibridge -p codegen
    }
} finally {
    Pop-Location
}

Show-Size $env:CARGO_TARGET_DIR
Get-ChildItem (Join-Path $env:CARGO_TARGET_DIR 'release') -File |
    Where-Object { $_.Name -match 'ankibridge|codegen' } |
    ForEach-Object { Write-Host ("ARTIFACT {0} {1:N1} MB" -f $_.FullName, ($_.Length / 1MB)) }
Show-Disk 'after Rust build'
