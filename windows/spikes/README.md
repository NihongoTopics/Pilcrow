# Pilcrow Windows — Phase 0 spikes (first batch, CI)

Spikes before screens, per *Porting Pilcrow to Windows with WinUI 3* and
the 18 December 2026 review. This batch runs in GitHub Actions on
`windows-2025` (x64) and `windows-11-arm` (arm64). It changes no Mac
source or build file: Mac sources are copied into `windows/build/` in CI
and compiled there, with Windows-only stand-ins from `core/`.

## Questions this batch answers

| # | Spike | Pass looks like |
| --- | --- | --- |
| 1 | Runner inventory | CPU/RAM/disk, Visual Studio, .NET, winget, CMake, Ninja, Rust, protoc versions printed; disk free before/after each stage |
| 2 | Swift toolchain | `winget install Swift.Toolchain --version 6.4.4` succeeds and `swift --version` reports 6.4.4 on both architectures |
| 3 | Rust bridge | `cargo build --release -p ankibridge -p codegen` produces `ankibridge.lib` and `codegen.exe` on both architectures |
| 4 | Code generation | protoc-gen-swift 1.38.1 builds on Windows; protoc generates the Swift protobuf sources; codegen writes `BackendServices.swift` |
| 5 | Swift dependencies | SwiftProtobuf 1.38.1, swift-crypto 4.5.2, and Synchronization build and link on Windows |
| 6 | Core DLL | AnkiCore + `IRPage.swift` + `IRPageScript.swift` + `Text.swift`, unchanged, compile into `PilcrowCore.dll` with stand-ins |
| 7 | Façade from C# | A C# console host calls the DLL through `LibraryImport` with UTF-8 JSON, frees reply buffers, opens and closes a real collection |
| 8 | Async in DLL | `IRStore.largestImage` (task group, file sizes) completes when called from C# |
| 9 | Bundle resources | `Bundle.main` paths printed from DLL and helper; whether `BundledScript.importer` loads with scripts beside the host |
| 10 | MainActor | Whether `@MainActor` work executes in the .NET-hosted DLL (expected: no) and in the helper process (expected: yes) |
| 11 | Helper process | The same JSON contract over stdin/stdout to `PilcrowCore.exe`, clean shutdown, collection closed |

## Not in this batch

WinUI shell, WebView2 (visible and hidden import), MSIX packaging and
AppData virtualization, Store approval, signing. Those need a GUI
session or an installed package and follow once the core questions are
answered.

## Layout

- `scripts/` — PowerShell steps, run by `.github/workflows/windows-spikes.yml`
- `core/` — Windows-only stand-ins and the spike façade (JSON in/out)
- `helper/` — `PilcrowCore.exe` main (Option E)
- `host/` — C# console host that exercises the DLL and the helper

Build output goes to `windows/build/` (git-ignored). Each workflow step
is `continue-on-error` so one failure does not hide the rest; the final
step fails the job if any spike step failed.
