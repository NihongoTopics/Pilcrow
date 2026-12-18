. (Join-Path $PSScriptRoot 'common.ps1')

# Assemble the spike Swift package under windows/build/core from unchanged
# Mac sources plus Windows stand-ins. Nothing outside windows/build is
# written.
$coreDir = Join-Path $BuildDir 'core'
if (Test-Path $coreDir) { Remove-Item $coreDir -Recurse -Force }
$ankiCore = Join-Path $coreDir 'Sources\AnkiCore'
$pilcrowCore = Join-Path $coreDir 'Sources\PilcrowCore'
$helper = Join-Path $coreDir 'Sources\PilcrowCoreHelper'
$bridgeC = Join-Path $coreDir 'Sources\AnkiBridgeC'
foreach ($dir in $ankiCore, $pilcrowCore, $helper, $bridgeC) {
    New-Item -ItemType Directory -Force $dir | Out-Null
}

Copy-Item (Join-Path $RepoRoot 'App\Sources\AnkiCore\*.swift') $ankiCore
Copy-Item (Join-Path $BuildDir 'generated\*.swift') $ankiCore
Copy-Item (Join-Path $PSScriptRoot '..\core\StandInsAnkiCore.swift') $ankiCore

foreach ($file in 'IRPage.swift', 'IRPageScript.swift', 'Text.swift') {
    Copy-Item (Join-Path $RepoRoot "App\Sources\Pilcrow\$file") $pilcrowCore
}
Copy-Item (Join-Path $PSScriptRoot '..\core\StandIns.swift') $pilcrowCore
Copy-Item (Join-Path $PSScriptRoot '..\core\Facade.swift') $pilcrowCore
Copy-Item (Join-Path $PSScriptRoot '..\helper\main.swift') $helper

Copy-Item (Join-Path $RepoRoot 'bridge\ankibridge\include\ankibridge.h') $bridgeC
@'
module AnkiBridgeC {
    header "ankibridge.h"
    link "ankibridge"
    export *
}
'@ | Set-Content (Join-Path $bridgeC 'module.modulemap') -Encoding utf8

$rustLibDir = (Join-Path $BuildDir 'rust\release').Replace('\', '/')
$manifest = @"
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PilcrowCoreSpike",
    products: [
        .library(name: "PilcrowCore", type: .dynamic, targets: ["PilcrowCore"]),
        .executable(name: "PilcrowCoreHelper", targets: ["PilcrowCoreHelper"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.38.1"),
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.2"),
    ],
    targets: [
        .systemLibrary(name: "AnkiBridgeC", path: "Sources/AnkiBridgeC"),
        .target(
            name: "AnkiCore",
            dependencies: [
                "AnkiBridgeC",
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            linkerSettings: [
                .unsafeFlags(["-L", "$rustLibDir"]),
                .linkedLibrary("ankibridge"),
                .linkedLibrary("ws2_32"),
                .linkedLibrary("bcrypt"),
                .linkedLibrary("crypt32"),
                .linkedLibrary("secur32"),
                .linkedLibrary("userenv"),
                .linkedLibrary("advapi32"),
                .linkedLibrary("shell32"),
                .linkedLibrary("ole32"),
            ]
        ),
        .target(name: "PilcrowCore", dependencies: ["AnkiCore"]),
        .executableTarget(name: "PilcrowCoreHelper", dependencies: ["PilcrowCore"]),
    ]
)
"@
Set-Content (Join-Path $coreDir 'Package.swift') $manifest -Encoding utf8

Invoke-Checked 'swift build PilcrowCore + helper (release)' {
    swift build --package-path $coreDir -c release
}

$binDir = Join-Path $coreDir '.build\release'
Get-ChildItem $binDir -File |
    Where-Object { $_.Extension -in '.dll', '.exe', '.lib' } |
    ForEach-Object { Write-Host ("ARTIFACT {0} {1:N1} MB" -f $_.Name, ($_.Length / 1MB)) }
Show-Size (Join-Path $coreDir '.build')
Show-Disk 'after Swift core build'
