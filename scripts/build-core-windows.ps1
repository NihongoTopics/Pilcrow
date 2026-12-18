# Windows version of scripts/build-core.sh: builds Pilcrow's copy of Anki's Rust core
# (bridge/target/release/ankibridge.lib) and generates the Swift code that talks
# to it into App/Sources/AnkiCore/Generated.
# Needs rustup (bridge/rust-toolchain.toml picks the Rust version) with the MSVC toolchain
# (Visual Studio Build Tools), protoc, and protoc-gen-swift 1.38.1 (built from swift-protobuf's tag 1.38.1:
# "swift build -c release --product protoc-gen-swift"). protoc comes from -Protoc, $env:PROTOC or PATH,
# protoc-gen-swift from -Plugin or PATH.
#
# Then, from App with the Swift toolchain's folders (Toolchains\<version>\usr\bin and Runtimes\<version>\usr\bin),
# SDKROOT and the Visual Studio and Windows SDK folders in PATH, SDKROOT, LIB and INCLUDE (a Developer Command
# Prompt for VS has the last three):
#   swift build -c release --product ircheck
#   swift build -c release --product deckcopy
#   & (Join-Path (swift build -c release --show-bin-path) 'ircheck.exe')
#
# Usage: scripts\build-core-windows.ps1 [-Plugin path\to\protoc-gen-swift.exe] [-Protoc path\to\protoc.exe]
param(
    [string]$Plugin,
    [string]$Protoc
)
$ErrorActionPreference = 'Stop'

$ir = Split-Path -Parent $PSScriptRoot
function Find-Tool([string]$given, [string]$name) {
    if ($given) { return (Resolve-Path $given).Path }
    $command = Get-Command $name -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    throw "$name wasn't found: put it in PATH or name it as a parameter."
}
$plugin = Find-Tool $Plugin 'protoc-gen-swift'
# bridge/.cargo/config.toml names Homebrew's protoc, for the Mac; an environment variable takes its place.
$env:PROTOC = Find-Tool ($(if ($Protoc) { $Protoc } else { $env:PROTOC })) 'protoc'

Push-Location "$ir\bridge"
try {
    cargo build --locked --release -p ankibridge -p codegen
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed" }
} finally { Pop-Location }

$generated = "$ir\App\Sources\AnkiCore\Generated"
if (Test-Path $generated) { Remove-Item -Recurse -Force $generated }
New-Item -ItemType Directory -Path $generated | Out-Null
$protos = Get-ChildItem "$ir\vendor\anki\proto\anki\*.proto" | ForEach-Object { $_.FullName }
& $env:PROTOC "--plugin=protoc-gen-swift=$plugin" `
    "--proto_path=$ir\vendor\anki\proto" `
    "--swift_out=$generated" `
    --swift_opt=Visibility=Public `
    --swift_opt=FileNaming=PathToUnderscores `
    $protos
if ($LASTEXITCODE -ne 0) { throw "protoc failed" }
& "$ir\bridge\target\release\codegen.exe" "$ir\bridge\target\anki_descriptors.bin" "$generated\BackendServices.swift"
if ($LASTEXITCODE -ne 0) { throw "codegen failed" }
Write-Host "core built; Swift sources in $generated"
