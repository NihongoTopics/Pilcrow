. (Join-Path $PSScriptRoot 'common.ps1')

# protoc-gen-swift 1.38.1, in step with App/Package.swift, built from
# source as the Linux workflow builds it.
$protobufDir = Join-Path $BuildDir 'swift-protobuf'
if (-not (Test-Path $protobufDir)) {
    Invoke-Checked 'clone swift-protobuf 1.38.1' {
        git clone --branch 1.38.1 --depth 1 https://github.com/apple/swift-protobuf $protobufDir
    }
}
Invoke-Checked 'build protoc-gen-swift (release)' {
    swift build --package-path $protobufDir -c release --product protoc-gen-swift
}
$plugin = Join-Path $protobufDir '.build\release\protoc-gen-swift.exe'
if (-not (Test-Path $plugin)) { throw "protoc-gen-swift not at $plugin" }

$generated = Join-Path $BuildDir 'generated'
New-Item -ItemType Directory -Force $generated | Out-Null
$protoc = Join-Path $BuildDir 'protoc-29.3\bin\protoc.exe'
$protos = Get-ChildItem (Join-Path $RepoRoot 'vendor\anki\proto\anki') -Filter '*.proto' |
    ForEach-Object { $_.FullName }

Invoke-Checked 'protoc generate Swift protobuf sources' {
    & $protoc "--plugin=protoc-gen-swift=$plugin" `
        "--proto_path=$(Join-Path $RepoRoot 'vendor\anki\proto')" `
        "--swift_out=$generated" `
        '--swift_opt=Visibility=Public' `
        '--swift_opt=FileNaming=PathToUnderscores' `
        $protos
}

$codegen = Join-Path $BuildDir 'rust\release\codegen.exe'
Invoke-Checked 'codegen BackendServices.swift' {
    & $codegen (Join-Path $BuildDir 'anki_descriptors.bin') (Join-Path $generated 'BackendServices.swift')
}

$files = Get-ChildItem $generated -Filter '*.swift'
$lines = ($files | Get-Content | Measure-Object -Line).Lines
Write-Host "GENERATED $($files.Count) files, $lines lines"
Show-Disk 'after code generation'
