<#
.SYNOPSIS
Drives the packaged Windows app without opening the user's collection.
.EXAMPLE
powershell -STA -File scripts/parity-windows.ps1 -Archive C:\path\Pilcrow-windows.zip
.EXAMPLE
powershell -STA -File scripts/parity-windows.ps1 -SelfTest
.NOTES
Run on an unlocked interactive Windows desktop. Do not use the mouse or keyboard during a run.
Only files from fixtures are imported. PILCROW_DATA, APPDATA and LOCALAPPDATA are isolated before
launch. Deck-copy confirmations are cancelled, never accepted. No existing Pilcrow process is closed.
Each scenario reports its own result. Matrix rows are passed only by their explicit assertions;
unimplemented Auto rows are reported NOT-COVERED and make a full run fail. Manual rows stay MANUAL.
A MENU row that no scenario drives is reported ENTRY when its native menu entry and shortcut exist:
not a pass, since its effect is not observed, and it also makes a full run fail.
The report and UIA failure dumps contain only this run's windows. Nothing edits PARITY.md.
#>
[CmdletBinding()]
param(
    [string]$Archive,
    [string]$Matrix,
    [string]$OutputDirectory,
    [ValidateRange(1, 120)][int]$TimeoutSeconds = 20,
    [switch]$KeepScratch,
    # Runs only these scenarios, for triage; rows of the others are reported NOT-COVERED.
    [string[]]$Only = @(),
    [switch]$SelfTest
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Results = [Collections.Generic.List[object]]::new()
$script:Rows = @{}
$script:App = $null
$script:Scratch = $null
$script:Processes = [Collections.Generic.List[Diagnostics.Process]]::new()
$script:ExpectedReviews = 0
$script:MenuBars = @{}
$script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
$script:Repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (!$Matrix) { $Matrix = Join-Path $script:Repo 'windows\PARITY.md' }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $script:Repo ('build\windows\parity\' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')) }

function Assert-True([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
function Normalize-Label([string]$Label) {
    (($Label -split "`t")[0] -replace '&', '' -replace '\.\.\.', [string][char]0x2026 -replace ' [▴▾]$', '').Trim()
}
function Read-Matrix([string]$Path) {
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line -match '^\|\s*`(?<id>[^`]+)`\s*\|.*\|\s*(?<mode>Auto|Manual)\s*\|\s*$') {
            [pscustomobject]@{ Id = $Matches.id; Mode = $Matches.mode; Steps = $line }
        }
    }
}
function Add-Result([string]$Id, [string]$Status, [string]$Detail, [string[]]$Rows = @()) {
    $entry = [pscustomobject]@{ Id = $Id; Status = $Status; Detail = $Detail; MatrixRows = $Rows }
    $script:Results.Add($entry)
    foreach ($row in $Rows) {
        if ($script:Rows.ContainsKey($row)) { throw "Duplicate matrix oracle: $row" }
        $script:Rows[$row] = $entry
    }
    Write-Host "$Status $Id $Detail"
}
function Initialize-Native {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
    if ('PilcrowParity.Native' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
namespace PilcrowParity {
    public class MenuEntry {
        public string Label;
        public string Path;
        public bool Enabled;
        public bool Checked;
        public int Index;
        public IntPtr Parent;
        public IntPtr Submenu;
    }
    public static class Native {
        [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
        [DllImport("user32.dll")] public static extern IntPtr GetMenu(IntPtr window);
        [DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr menu);
        [DllImport("user32.dll")] static extern IntPtr GetSubMenu(IntPtr menu, int index);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetMenuString(IntPtr menu, uint index, StringBuilder text, int count, uint flags);
        [DllImport("user32.dll")] static extern uint GetMenuState(IntPtr menu, uint index, uint flags);
        [DllImport("user32.dll")] public static extern bool GetMenuItemRect(IntPtr window, IntPtr menu, uint index, out Rect rect);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] static extern bool AttachThreadInput(uint attach, uint attachTo, bool on);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
        // Windows lets only the foreground's input queue change the foreground; the driver joins the queue of
        // Pilcrow's window in front for the call, and never another program's.
        public static bool BringForward(IntPtr window, int processId) {
            if (SetForegroundWindow(window)) return true;
            uint pid;
            var front = GetForegroundWindow();
            GetWindowThreadProcessId(front, out pid);
            if (pid != (uint)processId) return false;
            var thread = GetWindowThreadProcessId(front, IntPtr.Zero);
            var current = GetCurrentThreadId();
            AttachThreadInput(current, thread, true);
            try { return SetForegroundWindow(window); } finally { AttachThreadInput(current, thread, false); }
        }
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
        [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
        [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
        [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
        delegate bool EnumProc(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc proc, IntPtr data);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
        // Every visible top-level window of the process, front to back. UI Automation lists an owned
        // window (Get Info, a form) under its owner rather than on the desktop.
        public static List<IntPtr> Windows(int processId) {
            var found = new List<IntPtr>();
            EnumWindows((window, data) => {
                uint pid;
                GetWindowThreadProcessId(window, out pid);
                if (pid == (uint)processId && IsWindowVisible(window)) found.Add(window);
                return true;
            }, IntPtr.Zero);
            return found;
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, StringBuilder name, int count);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
        // The items of the process's open popup or dropdown: MN_GETHMENU on its "#32768" window.
        public static List<string> OpenMenuItems(int processId) {
            var items = new List<string>();
            EnumWindows((window, data) => {
                uint pid;
                GetWindowThreadProcessId(window, out pid);
                var name = new StringBuilder(16);
                GetClassNameW(window, name, name.Capacity);
                if (pid != (uint)processId || !IsWindowVisible(window) || name.ToString() != "#32768") return true;
                var menu = SendMessage(window, 0x01E1, IntPtr.Zero, IntPtr.Zero);
                for (int i = 0; menu != IntPtr.Zero && i < GetMenuItemCount(menu); i++) {
                    var text = new StringBuilder(256);
                    GetMenuString(menu, (uint)i, text, text.Capacity, 0x400);
                    items.Add(text.ToString().Replace("&", "").Split('\t')[0]);
                }
                return true;
            }, IntPtr.Zero);
            return items;
        }
        // Where an item of the process's open popups is on screen, and whether it is enabled; GetMenuItemRect
        // finds a popup's own window when it is given none.
        public static bool PopupItem(int processId, string label, out Rect rect, out bool enabled) {
            var found = false; var place = new Rect(); var on = false;
            EnumWindows((window, data) => {
                uint pid;
                GetWindowThreadProcessId(window, out pid);
                var name = new StringBuilder(16);
                GetClassNameW(window, name, name.Capacity);
                if (pid != (uint)processId || !IsWindowVisible(window) || name.ToString() != "#32768") return true;
                var menu = SendMessage(window, 0x01E1, IntPtr.Zero, IntPtr.Zero);
                for (int i = 0; menu != IntPtr.Zero && i < GetMenuItemCount(menu); i++) {
                    var text = new StringBuilder(256);
                    GetMenuString(menu, (uint)i, text, text.Capacity, 0x400);
                    if (text.ToString().Replace("&", "").Split('\t')[0] != label) continue;
                    found = GetMenuItemRect(IntPtr.Zero, menu, (uint)i, out place) && place.Right > place.Left;
                    on = (GetMenuState(menu, (uint)i, 0x400) & 3) == 0;
                    return !found;
                }
                return true;
            }, IntPtr.Zero);
            rect = place; enabled = on;
            return found;
        }
        // A menu's dropdown is a "#32768" window of the thread in menu mode; UI Automation does not list it reliably.
        public static bool MenuOpen(int processId) {
            var open = false;
            EnumWindows((window, data) => {
                uint pid;
                GetWindowThreadProcessId(window, out pid);
                var name = new StringBuilder(16);
                GetClassNameW(window, name, name.Capacity);
                if (pid == (uint)processId && IsWindowVisible(window) && name.ToString() == "#32768") open = true;
                return !open;
            }, IntPtr.Zero);
            return open;
        }
        [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
        [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr window, int id);
        [StructLayout(LayoutKind.Sequential)] struct GuiThreadInfo { public int Size; public uint Flags; public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret; public Rect Caret2; }
        [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr pid);
        // GUI_INMENUMODE: a Win32 menu bar keeps menu mode after Esc closes its dropdown.
        public static bool InMenuMode(IntPtr window) {
            var info = new GuiThreadInfo();
            info.Size = Marshal.SizeOf(info);
            return GetGUIThreadInfo(GetWindowThreadProcessId(window, IntPtr.Zero), ref info) && (info.Flags & 4) != 0;
        }
        [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window, uint flags);
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct ProcessEntry {
            public uint Size, Usage, ProcessId; public IntPtr DefaultHeapId; public uint ModuleId, Threads, ParentProcessId;
            public int PriorityClassBase; public uint Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string ExeFile;
        }
        [DllImport("kernel32.dll")] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr snapshot, ref ProcessEntry entry);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr snapshot, ref ProcessEntry entry);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        // Pilcrow's WebView2 processes (its pages' tooltips and pickers) are its children's children.
        static bool Descends(uint pid, int ancestor) {
            var parents = new Dictionary<uint, uint>();
            var snapshot = CreateToolhelp32Snapshot(2, 0);
            try {
                var entry = new ProcessEntry { Size = (uint)Marshal.SizeOf(typeof(ProcessEntry)) };
                for (var more = Process32FirstW(snapshot, ref entry); more; more = Process32NextW(snapshot, ref entry)) parents[entry.ProcessId] = entry.ParentProcessId;
            } finally { CloseHandle(snapshot); }
            for (int depth = 0; depth < 4 && parents.TryGetValue(pid, out pid); depth++) if (pid == (uint)ancestor) return true;
            return false;
        }
        // Input goes only to Pilcrow: the top-level window at a point, or the foreground one, must be its.
        public static bool OwnsPoint(int processId, int x, int y) {
            uint pid;
            GetWindowThreadProcessId(GetAncestor(WindowFromPoint(new Point { X = x, Y = y }), 2), out pid);
            return pid == (uint)processId || Descends(pid, processId);
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr window, StringBuilder text, int count);
        // What is at a point, for a refused click's message.
        public static string DescribePoint(int x, int y) {
            var window = WindowFromPoint(new Point { X = x, Y = y });
            var root = GetAncestor(window, 2);
            uint pid;
            GetWindowThreadProcessId(root, out pid);
            var name = new StringBuilder(64); var title = new StringBuilder(128);
            GetClassNameW(window, name, name.Capacity); GetWindowTextW(root, title, title.Capacity);
            string process = "";
            try { process = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch (ArgumentException) { }
            return process + " (" + pid + ") class " + name + " title '" + title + "'";
        }
        public static string DescribeWindow(IntPtr window) {
            var name = new StringBuilder(64); var title = new StringBuilder(256);
            GetClassNameW(window, name, name.Capacity); GetWindowTextW(window, title, title.Capacity);
            return name + " '" + title + "'";
        }
        public static bool OwnsForeground(int processId) {
            uint pid;
            GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            return pid == (uint)processId;
        }
        // Another program's global hotkey takes the key down before any window sees it.
        public static bool HotkeyTaken(uint modifiers, char key) {
            if (RegisterHotKey(IntPtr.Zero, 0x5043, modifiers, key)) { UnregisterHotKey(IntPtr.Zero, 0x5043); return false; }
            return Marshal.GetLastWin32Error() == 1409;
        }
        public static void Click(int x, int y, bool right) {
            SetCursorPos(x, y);
            mouse_event(right ? 8u : 2u, 0, 0, 0, UIntPtr.Zero);
            mouse_event(right ? 16u : 4u, 0, 0, 0, UIntPtr.Zero);
        }
        public static List<MenuEntry> Menus(IntPtr window) {
            var entries = new List<MenuEntry>();
            ReadMenu(GetMenu(window), "", entries);
            return entries;
        }
        static void ReadMenu(IntPtr menu, string prefix, List<MenuEntry> entries) {
            if (menu == IntPtr.Zero) return;
            for (int i = 0; i < GetMenuItemCount(menu); i++) {
                var text = new StringBuilder(1024);
                GetMenuString(menu, (uint)i, text, text.Capacity, 0x400);
                if (text.Length == 0) continue;
                string label = text.ToString();
                string name = label.Split('\t')[0].Replace("&", "");
                string path = prefix.Length == 0 ? name : prefix + "/" + name;
                uint state = GetMenuState(menu, (uint)i, 0x400);
                IntPtr sub = GetSubMenu(menu, i);
                entries.Add(new MenuEntry { Label = label, Path = path, Enabled = (state & 3) == 0,
                    Checked = (state & 8) != 0, Index = i, Parent = menu, Submenu = sub });
                ReadMenu(sub, path, entries);
            }
        }
    }
    public static class Database {
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] path, out IntPtr db, int flags, IntPtr vfs);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int length, out IntPtr statement, IntPtr tail);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr statement);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text(IntPtr statement, int column);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_column_bytes(IntPtr statement, int column);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr statement);
        [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
        public static string Scalar(string path, string sql) {
            IntPtr db = IntPtr.Zero, statement = IntPtr.Zero;
            try {
                Check(sqlite3_open_v2(Encoding.UTF8.GetBytes(path + "\0"), out db, 1, IntPtr.Zero), 0);
                Check(sqlite3_prepare_v2(db, Encoding.UTF8.GetBytes(sql + "\0"), -1, out statement, IntPtr.Zero), 0);
                Check(sqlite3_step(statement), 100);
                int count = sqlite3_column_bytes(statement, 0);
                var bytes = new byte[count];
                if (count != 0) Marshal.Copy(sqlite3_column_text(statement, 0), bytes, 0, count);
                return Encoding.UTF8.GetString(bytes);
            } finally {
                if (statement != IntPtr.Zero) sqlite3_finalize(statement);
                if (db != IntPtr.Zero) sqlite3_close(db);
            }
        }
        static void Check(int result, int expected) {
            if (result != expected) throw new InvalidOperationException("Read-only SQLite status " + result);
        }
    }
}
'@
}
# Probes see the caller's variables through PowerShell's dynamic scope; this function's own names are
# prefixed so they never shadow one (a probe's $Value would otherwise read a $value here).
function Wait-Until([string]$Description, [scriptblock]$Probe, [int]$Seconds = $TimeoutSeconds) {
    $waitWatch = [Diagnostics.Stopwatch]::StartNew()
    $waitError = ''
    do {
        if ($script:App -and $script:App.HasExited) { throw "Pilcrow exited ($($script:App.ExitCode)) while waiting for $Description." }
        try { $waitResult = & $Probe; if ($waitResult) { return $waitResult } } catch { $waitError = $_.Exception.Message }
        Start-Sleep -Milliseconds 120
    } while ($waitWatch.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out after ${Seconds}s: $Description. Last probe error: $waitError"
}
function Get-AppWindows {
    @(foreach ($handle in [PilcrowParity.Native]::Windows($script:App.Id)) {
        try { [Windows.Automation.AutomationElement]::FromHandle($handle) } catch [Windows.Automation.ElementNotAvailableException] { }
    }) | Where-Object { $_ -and !$_.Current.IsOffscreen -and $_.GetSupportedPatterns() -contains [Windows.Automation.WindowPattern]::Pattern }
}
function Find-Window([string]$Name) {
    Get-AppWindows | Where-Object { $_.Current.Name -eq $Name } | Select-Object -First 1
}
function Wait-Window([string]$Name) { Wait-Until "window '$Name'" { Find-Window $Name } }
function Get-Elements($Root) {
    @($Root.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition))
}
# The browser's middle column: its widest web view below the toolbar (also a web view, but short); the
# sidebar and the preview are narrower.
function Get-MainRect($Root) {
    $views = $Root.FindAll([Windows.Automation.TreeScope]::Descendants,
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ClassNameProperty, 'Chrome_WidgetWin_1'))
    @($views | ForEach-Object { $_.Current.BoundingRectangle } | Where-Object { $_.Height -gt 200 * $script:Scale } |
        Sort-Object Width -Descending)[0]
}
function Find-Element($Root, [string[]]$Names = @(), [string]$Type = '', [string]$AutomationId = '', [string]$Region = '') {
    $bounds = $Root.Current.BoundingRectangle
    $main = if ($Region -in 'Main', 'Preview') { Get-MainRect $Root } else { $null }
    foreach ($element in (Get-Elements $Root)) {
        $current = $element.Current
        if ($Names.Count -and !($Names | Where-Object { (Normalize-Label $_) -eq (Normalize-Label $current.Name) })) { continue }
        # A task dialog's buttons are DirectUI panes named CommandButton_<id>.
        $taskButton = $Type -eq 'Button' -and $current.AutomationId -like 'CommandButton_*'
        if ($Type -and $current.ControlType.ProgrammaticName -ne "ControlType.$Type" -and !$taskButton) { continue }
        if ($AutomationId -and $current.AutomationId -ne $AutomationId) { continue }
        if ($current.IsOffscreen) {
            # Below the fold of a scrolling page, as a person would scroll to it; hidden panes cannot scroll.
            $scroll = $null
            if (!$current.BoundingRectangle.IsEmpty -and $element.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern, [ref]$scroll)) {
                try { $scroll.ScrollIntoView() } catch { continue }
                $current = $element.Current
            }
            if ($current.IsOffscreen) { continue }
        }
        $rect = $current.BoundingRectangle
        if ($Region -eq 'Sidebar' -and $rect.Left -gt ($bounds.Left + 210 * $script:Scale)) { continue }
        if ($Region -eq 'Main' -and ($null -eq $main -or $rect.Left -lt $main.Left -or $rect.Left -ge $main.Right)) { continue }
        if ($Region -eq 'Preview' -and ($null -eq $main -or $rect.Left -lt $main.Right)) { continue }
        return $element
    }
    return $null
}
function Wait-Element($Root, [string[]]$Names = @(), [string]$Type = '', [string]$AutomationId = '', [string]$Region = '') {
    Wait-Until "UIA names [$($Names -join ', ')] type '$Type' id '$AutomationId' region '$Region' in '$($Root.Current.Name)'" {
        Find-Element $Root $Names $Type $AutomationId $Region
    }
}
function Focus-Window($Window) {
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    Wait-Until "foreground '$($Window.Current.Name)'" {
        if ([PilcrowParity.Native]::GetForegroundWindow() -eq $handle) { return $true }
        $null = [PilcrowParity.Native]::BringForward($handle, $script:App.Id); $false
    } | Out-Null
}
function Send-Keys([string]$Keys) {
    # Keys never go to another program's window, whatever happened to the foreground.
    if ($script:App) { Assert-True ([PilcrowParity.Native]::OwnsForeground($script:App.Id)) "Refused keys '$Keys': Pilcrow is not in front." }
    [Windows.Forms.SendKeys]::SendWait($Keys)
}
function Send-Text([string]$Text) {
    $escaped = [regex]::Replace($Text, '[+^%~(){}\[\]]', { param($match) '{' + $match.Value + '}' })
    Send-Keys $escaped
}
function Click-Element($Element, [switch]$Right, [switch]$Double, [switch]$Control) {
    Assert-True $Element.Current.IsEnabled "UIA element '$($Element.Current.Name)' is disabled."
    $scroll = $null
    if ($Element.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern, [ref]$scroll)) { $scroll.ScrollIntoView() }
    $rect = $Element.Current.BoundingRectangle
    Assert-True (!$rect.IsEmpty -and $rect.Width -gt 0 -and $rect.Height -gt 0) "UIA element '$($Element.Current.Name)' has no click rectangle."
    if ($Control) { [PilcrowParity.Native]::keybd_event(0x11, 0, 0, [UIntPtr]::Zero) }
    try {
        $x = [int]($rect.Left + $rect.Width / 2); $y = [int]($rect.Top + $rect.Height / 2)
        Assert-True ([PilcrowParity.Native]::OwnsPoint($script:App.Id, $x, $y)) "Refused click on '$($Element.Current.Name)': $([PilcrowParity.Native]::DescribePoint($x, $y)) covers it."
        [PilcrowParity.Native]::Click($x, $y, $Right.IsPresent)
        if ($Double) { [PilcrowParity.Native]::Click($x, $y, $false) }
    } finally { if ($Control) { [PilcrowParity.Native]::keybd_event(0x11, 0, 2, [UIntPtr]::Zero) } }
}
function Click-Point([double]$X, [double]$Y, [switch]$Right) {
    $x = [int]$X; $y = [int]$Y
    Assert-True ([PilcrowParity.Native]::OwnsPoint($script:App.Id, $x, $y)) "Refused click at $x,${y}: $([PilcrowParity.Native]::DescribePoint($x, $y)) covers it."
    [PilcrowParity.Native]::Click($x, $y, $Right.IsPresent)
}
function Press($Root, [string[]]$Names, [string]$Type = 'Button') {
    $element = Wait-Element $Root $Names $Type
    Assert-True $element.Current.IsEnabled "'$($Names -join '|')' is disabled."
    # A page may draw its buttons again (Statistics' ranges); the button is then found again once.
    for ($attempt = 1; ; $attempt++) {
        try {
            $pattern = $null
            if ($element.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke() }
            elseif ($element.TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle() }
            else { Click-Element $element }
            return
        } catch {
            if ($attempt -ge 2) { throw }
            $element = Wait-Element $Root $Names $Type
        }
    }
}
function Set-Field($Root, [string[]]$Names, [string]$Value, [string]$AutomationId = '') {
    # Clicked like a person would, typed, and typed again if the field did not take every key.
    $wantedText = $Value
    Wait-Until "field value '$Value'" {
        $field = Find-Element $Root $Names 'Edit' $AutomationId
        if (!$field) { return $false }
        Click-Element $field
        Send-Keys '^a'
        Send-Text $wantedText
        # SendKeys returns before WebView2's renderer process has handled every key.
        $deadline = [DateTime]::UtcNow.AddSeconds(3)
        do {
            if ($field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq $wantedText) { return $true }
            Start-Sleep -Milliseconds 100
        } while ([DateTime]::UtcNow -lt $deadline)
        $false
    } | Out-Null
    Send-Keys '{TAB}'
}
# Rows are drawn again as the selection changes, so the element is found again for each try.
function Click-Named($Root, [string[]]$Names, [string]$Region = '') {
    Wait-Until "clicking '$($Names -join '|')' in '$Region'" {
        $element = Find-Element $Root $Names '' '' $Region
        if ($element) { Click-Element $element; $true }
    } | Out-Null
}
function Read-Field($Root, [string]$Name) {
    $field = Wait-Element $Root @($Name) 'Edit'
    $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
}
function Close-Window($Window) {
    # Closing a window also closes the windows it owns, so one may be gone by the time it is reached. A close
    # asked while a page loads in it can go unanswered, so it is asked again.
    try { $name = $Window.Current.Name } catch [Windows.Automation.ElementNotAvailableException] { return }
    Wait-Until "closing '$name'" {
        try { $Window.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch [Windows.Automation.ElementNotAvailableException] { return $true }
        $closedBy = [DateTime]::UtcNow.AddSeconds(4)
        while ((Find-Window $name) -and [DateTime]::UtcNow -lt $closedBy) { Start-Sleep -Milliseconds 150 }
        !(Find-Window $name)
    } | Out-Null
}
function Reset-Browser {
    Close-Popups
    foreach ($window in @(Get-AppWindows)) {
        if ($window.Current.Name -ne 'Browser') { Close-Window $window }
    }
    $script:Browser = Wait-Window 'Browser'
    Focus-Window $script:Browser
    # A search left by a failed scenario would filter every list after it; Escape clears the field.
    $search = Find-Element $script:Browser @('Search') 'Edit'
    if ($search -and $search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value) {
        $search.SetFocus(); Send-Keys '{ESC}'
        Wait-Until 'search cleared' { !$search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value } | Out-Null
    }
    # Choosing the row already chosen keeps a document's page open (GTK's row-selected on Linux does the
    # same), so another row is chosen first.
    Click-Named $script:Browser @('Today') 'Sidebar'
    Click-Named $script:Browser @('Collection') 'Sidebar'
    Wait-Element $script:Browser @('Collection') '' 'title' 'Main' | Out-Null
    # as Documents applies once the list has loaded and can switch views.
    Wait-Until 'Collection as Documents' {
        if (Find-Element $script:Browser @('Progress') 'Text' '' 'Main') { return $true }
        Send-Keys '^3'; Start-Sleep -Milliseconds 300; $false
    } | Out-Null
}
function Select-Document([string]$Title, [switch]$Open) {
    # The list draws its rows again when its selection changes, so the row is found again for each try.
    Wait-Until "clicking '$Title'" {
        $element = Find-Element $script:Browser @($Title) '' '' 'Main'
        if ($element) { Click-Element $element -Double:$Open; $true }
    } | Out-Null
    # The Study menu reads Study Document exactly while the browser shows a document's page.
    if ($Open) { Wait-Until "document page '$Title'" { Get-MenuEntry $script:Browser 'Study/Study Document' } | Out-Null }
}
function Get-MenuEntries($Window) { [PilcrowParity.Native]::Menus([IntPtr]$Window.Current.NativeWindowHandle) }
function Get-MenuEntry($Window, [string]$Path) {
    Get-MenuEntries $Window | Where-Object { (Normalize-Label $_.Path) -eq (Normalize-Label $Path) } | Select-Object -First 1
}
# Activating a window changes the labels the shared Commands read, and the menu bar is built again (as
# Linux sets a new GMenu), so the path is opened on a bar that has stayed the same, and tried once more.
function Open-MenuPath($Window, [string]$Path, [switch]$Inspect) {
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    for ($attempt = 1; ; $attempt++) {
        Focus-Window $Window
        Close-Menus $Window
        $state = @{ Bar = [PilcrowParity.Native]::GetMenu($handle) }
        Wait-Until 'a steady menu bar' {
            Start-Sleep -Milliseconds 600
            $now = [PilcrowParity.Native]::GetMenu($handle)
            $steady = $now -eq $state.Bar
            $state.Bar = $now
            $steady
        } | Out-Null
        $bar = $state.Bar
        try { Open-MenuPathOnce $Window $Path -Inspect:$Inspect; return }
        catch { if ($attempt -ge 2 -or [PilcrowParity.Native]::GetMenu($handle) -eq $bar) { throw } }
    }
}
function Open-MenuPathOnce($Window, [string]$Path, [switch]$Inspect) {
    $parts = $Path -split '/'
    $prefix = ''
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $prefix = if ($prefix) { $prefix + '/' + $parts[$i] } else { $parts[$i] }
        # Enabled states follow lists that load in the background, as the Linux menus do.
        $entry = Wait-Until "native menu '$prefix' enabled" { Get-MenuEntry $Window $prefix | Where-Object { $_.Enabled } }
        $rect = [PilcrowParity.Native+Rect]::new()
        if ($i -eq 0) {
            $found = [PilcrowParity.Native]::GetMenuItemRect([IntPtr]$Window.Current.NativeWindowHandle, $entry.Parent, [uint32]$entry.Index, [ref]$rect)
        } else {
            # An item of a dropdown is found in the dropdown shown: a bar built again meanwhile has other
            # handles, whose positions are not the ones on screen.
            $label = Normalize-Label $parts[$i]
            Wait-Until "shown menu item '$prefix' enabled" {
                $shown = [PilcrowParity.Native+Rect]::new(); $on = $false
                [PilcrowParity.Native]::PopupItem($script:App.Id, $label, [ref]$shown, [ref]$on) -and $on
            } | Out-Null
            $on = $false
            $found = [PilcrowParity.Native]::PopupItem($script:App.Id, $label, [ref]$rect, [ref]$on)
        }
        Assert-True ($found -and $rect.Right -gt $rect.Left) "No native menu rectangle for '$prefix'."
        $x = [int](($rect.Left + $rect.Right) / 2); $y = [int](($rect.Top + $rect.Bottom) / 2)
        Assert-True ([PilcrowParity.Native]::OwnsPoint($script:App.Id, $x, $y)) "Refused click on menu '$prefix': $([PilcrowParity.Native]::DescribePoint($x, $y)) covers it."
        [PilcrowParity.Native]::Click($x, $y, $false)
        if ($i -lt $parts.Count - 1 -or $Inspect) {
            Wait-Until "menu popup '$prefix'" {
                $probe = [PilcrowParity.Native+Rect]::new()
                $child = @(Get-MenuEntries $Window | Where-Object { $_.Parent -eq $entry.Submenu } | Select-Object -First 1)
                $child.Count -and [PilcrowParity.Native]::GetMenuItemRect([IntPtr]$Window.Current.NativeWindowHandle, $entry.Submenu, [uint32]$child[0].Index, [ref]$probe) -and $probe.Bottom -gt $probe.Top
            } | Out-Null
        }
    }
}
function Assert-MenuState($Window, [string]$Path, [bool]$Enabled, [string]$Shortcut = '') {
    $top = ($Path -split '/')[0]
    Open-MenuPath $Window $top -Inspect
    try {
        $entry = Get-MenuEntry $Window $Path
        Assert-True ($null -ne $entry) "Missing menu '$Path'."
        Assert-True ($entry.Enabled -eq $Enabled) "'$Path' enabled=$($entry.Enabled), expected $Enabled."
        if ($Shortcut) { Assert-True ($entry.Label -match [regex]::Escape($Shortcut)) "'$Path' does not expose shortcut '$Shortcut': '$($entry.Label)'." }
    } finally { Close-Menus $Window }
}
function Close-Menus($Window) {
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    for ($i = 0; $i -lt 5 -and [PilcrowParity.Native]::InMenuMode($handle); $i++) { Send-Keys '{ESC}'; Start-Sleep -Milliseconds 80 }
    Assert-True (![PilcrowParity.Native]::InMenuMode($handle)) "Menus of '$($Window.Current.Name)' did not close."
}
# A context menu or the More menu is a native popup, which UI Automation does not list; its items are
# read and clicked through the popup's own menu.
function Open-Popup($Element) {
    Close-Popups
    # A page's right-click reaches the app as a message, so its menu can take a moment; a second right-click
    # meanwhile would queue a second menu after the first.
    Click-Element $Element -Right
    Wait-Until "popup from right-clicking '$($Element.Current.Name)'" { [PilcrowParity.Native]::MenuOpen($script:App.Id) } | Out-Null
    Get-PopupItems
}
function Get-PopupItems { @([PilcrowParity.Native]::OpenMenuItems($script:App.Id) | Where-Object { $_ }) }
function Assert-PopupItems([string[]]$Present, [string[]]$Absent = @()) {
    $items = Wait-Until "popup items [$($Present -join ', ')]" {
        $now = Get-PopupItems
        if (!@($Present | Where-Object { $_ -notin $now }).Count) { return , $now }
    }
    foreach ($label in $Absent) { Assert-True ($label -notin $items) "Popup offers '$label': $($items -join ', ')." }
}
# A popup takes a click only once it has seen the pointer over the item, as a person's pointer always is
# first; the click is made again if the popup is still open. A submenu's item opens its submenu instead.
function Choose-PopupItem([string]$Label, [switch]$Submenu) {
    $enabled = $false
    for ($attempt = 1; ; $attempt++) {
        $state = @{}
        Wait-Until "enabled popup item '$Label'" {
            $rect = [PilcrowParity.Native+Rect]::new(); $enabled = $false
            if ([PilcrowParity.Native]::PopupItem($script:App.Id, $Label, [ref]$rect, [ref]$enabled) -and $enabled) { $state.Rect = $rect; $true }
        } | Out-Null
        $x = [int](($state.Rect.Left + $state.Rect.Right) / 2); $y = [int](($state.Rect.Top + $state.Rect.Bottom) / 2)
        Assert-True ([PilcrowParity.Native]::OwnsPoint($script:App.Id, $x, $y)) "Refused click on popup item '$Label': $([PilcrowParity.Native]::DescribePoint($x, $y)) covers it."
        # A submenu's item opens it at a click; resting on it first would start its timer, which then
        # closes what the click opened.
        if ($Submenu) { [PilcrowParity.Native]::Click($x, $y, $false); return }
        $null = [PilcrowParity.Native]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 250
        [PilcrowParity.Native]::Click($x, $y, $false)
        $deadline = [DateTime]::UtcNow.AddSeconds(2)
        while ([PilcrowParity.Native]::PopupItem($script:App.Id, $Label, [ref]$state.Rect, [ref]$enabled) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
        if (![PilcrowParity.Native]::PopupItem($script:App.Id, $Label, [ref]$state.Rect, [ref]$enabled)) { return }
        Assert-True ($attempt -lt 3) "Popup item '$Label' did not take a click."
    }
}
function Close-Popups {
    for ($i = 0; $i -lt 5 -and [PilcrowParity.Native]::MenuOpen($script:App.Id); $i++) { Send-Keys '{ESC}'; Start-Sleep -Milliseconds 120 }
    Assert-True (![PilcrowParity.Native]::MenuOpen($script:App.Id)) 'A popup menu did not close.'
}
function Assert-MenuBar($Window) {
    $names = @(Get-MenuEntries $Window | Where-Object { $_.Path -notmatch '/' } | ForEach-Object { Normalize-Label $_.Label })
    Assert-True (($names -join ',') -eq 'File,Edit,View,Format,Go,Study,Window,Help') "Unexpected menu bar on '$($Window.Current.Name)': $($names -join ', ')."
    $script:MenuBars[$Window.Current.Name] = $true
}
function Choose-File([string]$Title, [string]$Path, [string]$Accept) {
    $dialog = Wait-Window $Title
    Focus-Window $dialog
    # 1148 is the IFileDialog filename field and 1 its default button, independent of OS language. The
    # managed UIA client may report these Win32 controls as panes, so they are matched by id, not type.
    # 1148 names the combo box and the edit inside it; the innermost (smallest) one takes the text.
    # A save dialog's name field is 1001 instead.
    $edit = Wait-Until "filename field (1148 or 1001) in '$Title'" {
        @(Get-Elements $dialog | Where-Object { $_.Current.AutomationId -in '1148', '1001' -and !$_.Current.IsOffscreen } |
            Sort-Object { $_.Current.BoundingRectangle.Width * $_.Current.BoundingRectangle.Height })[0]
    }
    Click-Element $edit; Send-Keys '^a'; Send-Text $Path
    $button = Find-Element $dialog @($Accept, "&$Accept") '' '1'
    if ($button) { Click-Element $button } else { Send-Keys '{ENTER}' }
    Wait-Until "accepting '$Title'" { !(Find-Window $Title) } | Out-Null
}
function Save-Diagnostics([string]$Id) {
    $dump = [Collections.Generic.List[string]]::new()
    try {
        foreach ($window in @(Get-AppWindows)) {
            $dump.Add("WINDOW $($window.Current.Name) [$($window.Current.NativeWindowHandle)]")
            foreach ($element in @(Get-Elements $window | Select-Object -First 700)) {
                $c = $element.Current
                $dump.Add("$($c.ControlType.ProgrammaticName) enabled=$($c.IsEnabled) offscreen=$($c.IsOffscreen) id='$($c.AutomationId)' name='$($c.Name)' rect=$($c.BoundingRectangle)")
            }
            foreach ($entry in @(Get-MenuEntries $window)) { $dump.Add("MENU enabled=$($entry.Enabled) checked=$($entry.Checked) $($entry.Path) [$($entry.Label)]") }
        }
        $dump | Set-Content -LiteralPath (Join-Path $OutputDirectory (($Id -replace '[^a-zA-Z0-9._-]', '_') + '.uia.txt')) -Encoding UTF8
    } catch { Write-Warning "Could not capture UIA diagnostics: $($_.Exception.Message)" }
}
function Scenario([string]$Id, [string[]]$Rows, [scriptblock]$Run) {
    # The launch scenarios wait for the first import, which every other scenario needs.
    if ($Only.Count -and $Id -notin $Only -and $Id -notlike 'launch-*') { return }
    try { & $Run; Add-Result $Id 'PASS' 'Assertions completed on the running app.' $Rows }
    catch {
        $detail = $_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage
        Add-Result $Id 'FAIL' $detail $Rows
        if ($script:App -and !$script:App.HasExited) { Save-Diagnostics $Id }
    }
}
function Start-App([string]$File = '') {
    $launch = @{ FilePath = $script:Exe; WorkingDirectory = (Split-Path $script:Exe); PassThru = $true }
    if ($File) { $launch.ArgumentList = '"' + $File + '"' }
    $process = Start-Process @launch
    $script:Processes.Add($process)
    return $process
}
function Quit-App {
    Focus-Window $script:Browser
    Send-Keys '^q'
    Assert-True ($script:App.WaitForExit(7000)) 'Ctrl+Q did not exit within 7 seconds.'
    Assert-True ($script:App.ExitCode -eq 0) "Quit exit code was $($script:App.ExitCode)."
    $owner = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $script:App.Id)
    Assert-True ([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children, $owner).Count -eq 0) 'App windows remain after Quit.'
}
function Read-Scalar([string]$Sql) {
    Assert-True (Test-Path -LiteralPath $script:Database) "Collection is absent at isolated path '$script:Database'."
    [PilcrowParity.Database]::Scalar($script:Database, $Sql)
}
function Wait-Text($Root, [string]$Text) { Wait-Element $Root @($Text) | Out-Null }
# The app replaces its JSON by moving a temporary file over it, so the file is read with delete sharing.
function Read-SharedText([string]$Path) {
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
    try { ([IO.StreamReader]::new($stream, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $stream.Dispose() }
}
# An alert or a confirmation is a window of its own, found by what it says.
function Find-WindowWith([string]$Text) {
    foreach ($window in @(Get-AppWindows)) { if (Find-Element $window @($Text)) { return $window } }
}
function Wait-WindowWith([string]$Text) { Wait-Until "window saying '$Text'" { Find-WindowWith $Text } }
function Wait-Front($Window) {
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    Wait-Until "'$($Window.Current.Name)' in front" { [PilcrowParity.Native]::GetForegroundWindow() -eq $handle } | Out-Null
}
# The page's own menus (Study's choices, the columns) close when the page is clicked outside them; the
# header's title is somewhere to click that does nothing else on a list's page.
function Close-PageMenus {
    Click-Element (Wait-Element $script:Browser @() '' 'title' 'Main')
    Wait-Until 'page menus closed' { !(Find-Element $script:Browser @() 'CheckBox' '' 'Main') } | Out-Null
}
function Test-Self {
    $parsed = @(Read-Matrix $Matrix)
    Assert-True ($parsed.Count -gt 100) 'Matrix parser lost rows.'
    Assert-True (@($parsed | Where-Object { $_.Id -eq 'APP-single-instance' -and $_.Mode -eq 'Auto' }).Count -eq 1) 'Matrix parser lost single-instance row.'
    Assert-True ((Normalize-Label "&Import Document...`tCtrl+I") -eq "Import Document$([char]0x2026)") 'Menu normalization failed.'
    foreach ($name in @('Parity Alpha.html', 'Parity Beta.md', 'Parity Gamma.txt', 'Parity Delta.txt', 'Parity Epsilon.txt', 'Parity Alpha.bib', 'Parity Alpha.pdf')) {
        Assert-True (Test-Path -LiteralPath (Join-Path $script:FixtureRoot $name) -PathType Leaf) "Missing fixture $name."
    }
    # Exercise the actual read-only SQLite binding against a deliberately invalid path.
    $missing = Join-Path $env:TEMP ('Pilcrow parity absent ' + [guid]::NewGuid() + '.sqlite')
    $rejected = $false
    try { [PilcrowParity.Database]::Scalar($missing, 'select 1') | Out-Null } catch { $rejected = $true }
    Assert-True $rejected 'Read-only SQLite opened an absent database.'
    Assert-True (!(Test-Path -LiteralPath $missing)) 'Read-only SQLite created a database.'
    # An empty file is an empty SQLite database: the query checks UTF-8 decoding without app data.
    $tiny = Join-Path $env:TEMP ('Pilcrow parity selftest ' + [guid]::NewGuid() + '.sqlite')
    try {
        [IO.File]::WriteAllBytes($tiny, [byte[]]@())
        Assert-True ([PilcrowParity.Database]::Scalar($tiny, "select 'parity ' || char(945)") -eq ('parity ' + [char]945)) 'SQLite UTF-8 scalar decoding failed.'
    } finally { if (Test-Path -LiteralPath $tiny) { Remove-Item -LiteralPath $tiny -Force } }
    Write-Output "PASS self-test: matrix ($($parsed.Count) rows), fixtures, native/UIA compilation and read-only UTF-8 SQLite. No app launched."
}

Initialize-Native
if ($SelfTest) { Test-Self; exit 0 }
Assert-True (![string]::IsNullOrWhiteSpace($Archive)) 'Supply -Archive <packaged zip>, or use -SelfTest.'
Assert-True ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') 'Run PowerShell with -STA for UI Automation and SendKeys.'
Assert-True ([Environment]::UserInteractive) 'An unlocked interactive desktop is required.'
$Archive = (Resolve-Path -LiteralPath $Archive).Path
$matrixRows = @(Read-Matrix $Matrix)
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$priorEnvironment = @{}
foreach ($name in @('PILCROW_DATA', 'APPDATA', 'LOCALAPPDATA')) { $priorEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
$script:Scratch = Join-Path ([IO.Path]::GetTempPath()) ('Pilcrow parity ' + [guid]::NewGuid())
try {
    New-Item -ItemType Directory -Path $script:Scratch | Out-Null
    foreach ($name in @('PILCROW_DATA', 'APPDATA', 'LOCALAPPDATA')) {
        $value = Join-Path $script:Scratch $name
        New-Item -ItemType Directory -Path $value | Out-Null
        [Environment]::SetEnvironmentVariable($name, $value, 'Process')
    }
    $script:Database = Join-Path $env:PILCROW_DATA 'Pilcrow\collection.anki2'
    $script:Media = Join-Path $env:PILCROW_DATA 'Pilcrow\collection.media'
    $appFolder = Join-Path $script:Scratch 'packaged app'
    Expand-Archive -LiteralPath $Archive -DestinationPath $appFolder
    $executables = @(Get-ChildItem -LiteralPath $appFolder -Filter Pilcrow.exe -Recurse -File)
    Assert-True ($executables.Count -eq 1) "Package must contain exactly one Pilcrow.exe, found $($executables.Count)."
    $script:Exe = $executables[0].FullName
    $fixtureFolder = Join-Path $script:Scratch 'fixture files'
    New-Item -ItemType Directory -Path $fixtureFolder | Out-Null
    Copy-Item -LiteralPath (Join-Path $script:FixtureRoot 'Parity Alpha.html'), (Join-Path $script:FixtureRoot 'Parity Beta.md'), (Join-Path $script:FixtureRoot 'Parity Gamma.txt'), (Join-Path $script:FixtureRoot 'Parity Delta.txt'), (Join-Path $script:FixtureRoot 'Parity Epsilon.txt'), (Join-Path $script:FixtureRoot 'Parity Alpha.bib'), (Join-Path $script:FixtureRoot 'Parity Alpha.pdf') -Destination $fixtureFolder
    $script:Scale = 1.0
    $alphaFirst = 'parityalphaneedle is a unique search word. This paragraph describes a cedar tree.'
    $alphaSecond = 'The second alpha paragraph describes a river and provides another study card.'
    $alphaEighth = 'The eighth alpha paragraph describes the moon.'
    $script:App = Start-App (Join-Path $fixtureFolder 'Parity Alpha.html')
    Scenario 'launch-and-isolation' @('HDR-title', 'APP-data-folder') {
        $script:Browser = Wait-Window 'Browser'
        $script:Scale = [PilcrowParity.Native]::GetDpiForWindow([IntPtr]$script:Browser.Current.NativeWindowHandle) / 96.0
        Assert-True ($script:Scale -gt 0) 'Browser reports no DPI.'
        Wait-Until 'isolated collection file' { Test-Path -LiteralPath $script:Database } | Out-Null
        Assert-True ([IO.Path]::GetFullPath($script:Database).StartsWith($script:Scratch + '\', [StringComparison]::OrdinalIgnoreCase)) 'Collection escaped scratch folder.'
    }
    Scenario 'launch-file-import' @('APP-launch-import') {
        Reset-Browser
        Select-Document 'Parity Alpha'
        Select-Document 'Parity Alpha' -Open
        Wait-Text $script:Browser 'parityalphaneedle is a unique search word. This paragraph describes a cedar tree.'
    }
    Scenario 'browser-menubar-and-mnemonics' @('MENU-mnemonics') {
        Reset-Browser; Assert-MenuBar $script:Browser
        foreach ($key in @('f', 'e', 'v', 'o', 'g', 's', 'w', 'h')) {
            # A hotkey another program holds never reaches Pilcrow; F10 then the letter uses the same mnemonic.
            $keys = if ([PilcrowParity.Native]::HotkeyTaken(1, [char]::ToUpperInvariant($key))) { Write-Host "Alt+$key is another program's hotkey; using F10 then $key."; '{F10}' + $key } else { '%' + $key }
            Focus-Window $script:Browser; Send-Keys $keys
            Wait-Until "Alt+$key opens native popup" { [PilcrowParity.Native]::MenuOpen($script:App.Id) } | Out-Null
            Close-Menus $script:Browser
        }
    }
    Scenario 'browser-idle-menu-contract' @() {
        # Idle: no document is selected or previewed. The shared BrowserModel counts the previewed
        # document as selected, on Linux too, so the empty Bookmarks list is the idle state.
        Reset-Browser
        Click-Named $script:Browser @('Bookmarks') 'Sidebar'
        Wait-Until 'empty Bookmarks list' { !(Find-Element $script:Browser @('Parity Alpha') '' '' 'Main') } | Out-Null
        foreach ($path in @('File/Import Document…', 'File/Import from URL…', 'File/Copy PBIR Decks from Anki…', 'File/Copy PBIR Decks to Anki…', 'File/Settings', 'File/Quit', 'Window/Browser', 'Help/Pilcrow Help', 'Help/About Pilcrow')) {
            Assert-MenuState $script:Browser $path $true
        }
        # An empty list has no statistics; Collection's has.
        Assert-MenuState $script:Browser 'File/Show List Statistics' $false
        foreach ($path in @('File/Change Tier', 'File/Set Reminder…', 'File/Delete from Collection', 'Edit/Deselect All', 'Study/Flip', 'Study/Good', 'Format/Bold')) {
            Assert-MenuState $script:Browser $path $false
        }
        Click-Named $script:Browser @('Collection') 'Sidebar'
        Wait-Until 'Show List Statistics enabled on Collection' { (Get-MenuEntry $script:Browser 'File/Show List Statistics').Enabled } | Out-Null
        foreach ($pair in @(@('File/New Dossier', 'Ctrl+N'), @('File/New Dossier from Selection', 'Ctrl+Shift+N'), @('File/Close Window', 'Ctrl+W'), @('File/Settings', 'Ctrl+,'), @('File/Quit', 'Ctrl+Q'), @('Help/Pilcrow Help', 'F1'))) {
            $entry = Get-MenuEntry $script:Browser $pair[0]
            Assert-True ($entry -and $entry.Label.Contains($pair[1])) "Shortcut missing from $($pair[0])."
        }
    }
    Scenario 'import-chooser' @('DLG-file-import', 'HDR-import-document-button', 'MENU-file-import-document') {
        Reset-Browser
        Open-MenuPath $script:Browser 'File/Import Document…'
        Close-Window (Wait-Window 'Choose articles to read: HTML, plain text or Markdown')
        Press $script:Browser @('Import Document…')
        Choose-File 'Choose articles to read: HTML, plain text or Markdown' (Join-Path $fixtureFolder 'Parity Beta.md') 'Import'
        Select-Document 'Parity Beta'
    }
    Scenario 'single-instance-forwarding' @('APP-single-instance') {
        Reset-Browser
        $second = Start-App (Join-Path $fixtureFolder 'Parity Gamma.txt')
        Assert-True ($second.WaitForExit(7000)) 'Second process did not forward and exit.'
        Assert-True ($second.ExitCode -eq 0) "Second process exit code $($second.ExitCode)."
        Select-Document 'Parity Gamma'
        Assert-True (!$script:App.HasExited) 'First process exited during forwarded import.'
        Assert-True (@(Get-AppWindows | Where-Object { $_.Current.Name -eq 'Browser' }).Count -eq 1) 'More than one browser belongs to the first process.'
    }
    Scenario 'sidebar-fixed-rows-and-tiers' @('SIDE-rows', 'PAGE-tiers') {
        Reset-Browser
        foreach ($name in @('Today', 'Recently Studied', 'Bookmarks', 'Reminders', 'Collection', 'Tiers')) { Wait-Element $script:Browser @($name) '' '' 'Sidebar' | Out-Null }
        Click-Named $script:Browser @('Tiers') 'Sidebar'
        foreach ($tier in 1..8) { Wait-Text $script:Browser "Tier $tier" }
        foreach ($text in @('Title', 'New Cards', 'Starts', 'Finishes')) { Wait-Text $script:Browser $text }
        $search = Wait-Element $script:Browser @('Search') 'Edit'
        Assert-True (!$search.Current.IsEnabled) 'Search must be disabled on Tiers.'
    }
    Scenario 'search-and-escape' @('HDR-search-results', 'HDR-search-escape', 'HDR-search-ctrl-f', 'MENU-edit-search-shortcut') {
        Reset-Browser; Send-Keys '^f'
        Wait-Until 'search keyboard focus' {
            $focused = [Windows.Automation.AutomationElement]::FocusedElement.Current
            if ($focused.Name -eq 'Search') { return $true }
            throw "focus is on $($focused.ControlType.ProgrammaticName) '$($focused.Name)' id '$($focused.AutomationId)'"
        } | Out-Null
        Send-Text 'parity-no-result-658237'
        Wait-Text $script:Browser 'No Results Found'; Wait-Text $script:Browser 'Try a different search.'
        Send-Keys '{ESC}'
        Wait-Until 'empty search after Escape' { (Read-Field $script:Browser 'Search') -eq '' } | Out-Null
        Select-Document 'Parity Alpha'
    }
    Scenario 'search-match-and-query-info' @('DLG-search-info', 'MENU-file-get-info') {
        # Get Info on a search's page tells about the search (its query).
        Reset-Browser; Set-Field $script:Browser @('Search') 'parityalphaneedle'
        Wait-Element $script:Browser @('“parityalphaneedle” in Collection') '' '' 'Main' | Out-Null
        Open-MenuPath $script:Browser 'File/Get Info'
        $info = Wait-Window 'Get Info'
        Wait-Text $info 'Query'; Wait-Element $info @('Copy') 'Button' | Out-Null; Press $info @('Close')
    }
    Scenario 'search-field-and-page-back' @('HDR-search-field', 'PAGE-back') {
        Reset-Browser
        $field = Wait-Element $script:Browser @('Search') 'Edit'
        $width = $field.Current.BoundingRectangle.Width / $script:Scale
        Assert-True ($width -ge 200 -and $width -le 240) "The search field is $width px wide, not about 220."
        Set-Field $script:Browser @('Search') 'parityalphaneedle'
        Wait-Element $script:Browser @('“parityalphaneedle” in Collection') '' 'title' 'Main' | Out-Null
        Assert-True ((Read-Field $script:Browser 'Search') -eq 'parityalphaneedle') 'The field does not show the search page''s query.'
        # The page's Back returns to the list searched, whose query, none, the field then shows.
        Click-Element (Wait-Element $script:Browser @('Back') 'Button' '' 'Main')
        Wait-Element $script:Browser @('Collection') '' 'title' 'Main' | Out-Null
        Wait-Until 'the field shows the empty query of Collection' { (Read-Field $script:Browser 'Search') -eq '' } | Out-Null
        # On a document's page, clicking the title clears the chosen cards.
        Select-Document 'Parity Alpha' -Open
        Click-Named $script:Browser @($alphaFirst) 'Main'
        Click-Element (Wait-Element $script:Browser @($alphaSecond) '' '' 'Main') -Control
        Wait-Element $script:Browser @('2 Paragraph Cards Selected', '2 Cards Selected') '' '' 'Preview' | Out-Null
        Click-Element (Wait-Element $script:Browser @('Parity Alpha') '' 'title' 'Main')
        Wait-Until 'card selection cleared by the title' { !(Find-Element $script:Browser @('2 Paragraph Cards Selected', '2 Cards Selected') '' '' 'Preview') } | Out-Null
        Click-Named $script:Browser @('Tiers') 'Sidebar'
        Wait-Until 'search field disabled on Tiers' { !(Wait-Element $script:Browser @('Search') 'Edit').Current.IsEnabled } | Out-Null
    }
    Scenario 'browser-view-shortcuts' @('SC-view-cards', 'PAGE-view-documents', 'PAGE-view-cards', 'PAGE-view-paragraphs', 'PAGE-view-info',
        'MENU-view-as-cards', 'MENU-view-as-paragraphs', 'MENU-view-as-documents', 'MENU-view-as-authors', 'MENU-view-as-subjects',
        'MENU-view-as-classifications', 'MENU-view-as-websites', 'MENU-view-as-types') {
        # Each view's shortcut runs its View menu item, which is then the one marked.
        $marked = { param($view)
            Open-MenuPath $script:Browser 'View' -Inspect
            try { Assert-True (Get-MenuEntry $script:Browser "View/as $view").Checked "View > as $view is not marked." } finally { Close-Menus $script:Browser }
        }
        Reset-Browser
        Send-Keys '^1'; foreach ($name in @('Text', 'Kind', 'Due Date')) { Wait-Element $script:Browser @($name) '' '' 'Main' | Out-Null }
        & $marked 'Cards'
        Focus-Window $script:Browser; Send-Keys '^2'; Wait-Element $script:Browser @('Text') '' '' 'Main' | Out-Null
        Assert-True (!(Find-Element $script:Browser @('Kind') '' '' 'Main')) 'Paragraph view still contains Kind.'
        & $marked 'Paragraphs'
        Focus-Window $script:Browser; Send-Keys '^3'; foreach ($name in @('Progress', 'Comprehension', 'Health')) { Wait-Element $script:Browser @($name) '' '' 'Main' | Out-Null }
        & $marked 'Documents'
        $views = @('Authors', 'Subjects', 'Classifications', 'Websites', 'Types')
        foreach ($key in 4..8) {
            Focus-Window $script:Browser; Send-Keys ('^' + $key); Wait-Element $script:Browser @('Name') '' '' 'Main' | Out-Null
            & $marked $views[$key - 4]
        }
    }
    Scenario 'multi-selection-preview' @('PAGE-multi-select', 'PRV-several-documents') {
        Reset-Browser; Select-Document 'Parity Alpha'
        Click-Element (Wait-Element $script:Browser @('Parity Beta') '' '' 'Main') -Control
        Wait-Text $script:Browser '2 Documents Selected'
        # Deselect All is for selected cards (BrowserModel.canDeselect), not documents, on Linux too.
        Assert-MenuState $script:Browser 'Edit/Deselect All' $false 'Ctrl+Shift+A'
        Select-Document 'Parity Alpha'
        Wait-Until 'multi-selection cleared' { !(Find-Element $script:Browser @('2 Documents Selected')) } | Out-Null
    }
    Scenario 'sidebar-select-and-list-menus' @('SIDE-select', 'SIDE-context-empty', 'CTX-list', 'HDR-more-button', 'CTX-more') {
        Reset-Browser
        Click-Named $script:Browser @('Bookmarks') 'Sidebar'
        Wait-Element $script:Browser @('Bookmarks') '' 'title' 'Main' | Out-Null
        Wait-Until 'keyboard in the middle column' {
            $main = Get-MainRect $script:Browser
            $focused = [Windows.Automation.AutomationElement]::FocusedElement.Current.BoundingRectangle
            $focused.Left -ge $main.Left -and $focused.Left -lt $main.Right -and $focused.Top -ge $main.Top
        } | Out-Null
        # Below the last row: a click there leaves the row chosen; a right-click offers New Dossier. The point
        # is just under the rows, as the window's bottom may be under the taskbar.
        $list = (Wait-Element $script:Browser @() '' 'list' 'Sidebar').Current.BoundingRectangle
        $rows = @(Get-Elements $script:Browser | ForEach-Object { $_.Current.BoundingRectangle } |
            Where-Object { !$_.IsEmpty -and $_.Left -ge $list.Left -and $_.Right -le $list.Right -and $_.Bottom -le $list.Bottom -and $_.Height -lt $list.Height })
        $x = $list.Left + $list.Width / 2; $y = ($rows | Measure-Object -Property Bottom -Maximum).Maximum + 30 * $script:Scale
        Assert-True ($y -lt $list.Bottom) 'The sidebar has no empty space under its rows.'
        Click-Point $x $y; Start-Sleep -Milliseconds 500
        Wait-Element $script:Browser @('Bookmarks') '' 'title' 'Main' | Out-Null
        Click-Point $x $y -Right
        Wait-Until 'sidebar popup' { [PilcrowParity.Native]::MenuOpen($script:App.Id) } | Out-Null
        Assert-PopupItems @('New Dossier'); Close-Popups
        $collection = Wait-Element $script:Browser @('Collection') '' '' 'Sidebar'
        Open-Popup $collection | Out-Null
        Assert-PopupItems @('Import Document…', 'Import from URL…', 'Show List Statistics') @('Get Info')
        Choose-PopupItem 'Show List Statistics'
        Close-Window (Wait-Window 'Collection Statistics')
        Reset-Browser; Press $script:Browser @('More')
        Wait-Until 'More popup' { [PilcrowParity.Native]::MenuOpen($script:App.Id) } | Out-Null
        Assert-PopupItems @('Import Document…', 'Import from URL…', 'Show List Statistics') @('Get Info'); Close-Popups
        Select-Document 'Parity Alpha' -Open; Press $script:Browser @('More')
        Wait-Until 'More popup' { [PilcrowParity.Native]::MenuOpen($script:App.Id) } | Out-Null
        Assert-PopupItems @('Open Document', 'Show Statistics', 'Get Info') @('Import Document…')
        Choose-PopupItem 'Get Info'
        $info = Wait-Window 'Get Info'
        Assert-True ((Read-Field $info 'Title') -eq 'Parity Alpha') 'More > Get Info is not for the page''s document.'
        Press $info @('Cancel')
        Wait-Until 'Get Info closed' { !(Find-Window 'Get Info') } | Out-Null
    }
    Scenario 'document-context-menu' @('CTX-documents', 'CTX-action-get-info', 'CTX-action-favorites', 'CTX-action-statistics', 'SIDE-context-row') {
        Reset-Browser
        $row = { Wait-Element $script:Browser @('Parity Alpha') '' '' 'Main' }
        Open-Popup (& $row) | Out-Null
        Assert-PopupItems @('Add to Dossier', 'Add to Favorites', 'Open Document', 'Show Statistics', 'Get Info', 'Change Tier', 'Delete from Collection') @('Remove from Dossier', 'Remove from Favorites')
        Choose-PopupItem 'Add to Dossier' -Submenu; Assert-PopupItems @('New Dossier'); Close-Popups
        Open-Popup (& $row) | Out-Null; Choose-PopupItem 'Get Info'
        $info = Wait-Window 'Get Info'
        Assert-True ((Read-Field $info 'Title') -eq 'Parity Alpha') 'Get Info is not for the row right-clicked.'
        Press $info @('Cancel'); Wait-Until 'Get Info closed' { !(Find-Window 'Get Info') } | Out-Null
        Open-Popup (& $row) | Out-Null; Choose-PopupItem 'Show Statistics'
        Close-Window (Wait-Window 'Parity Alpha Statistics')
        Open-Popup (& $row) | Out-Null; Choose-PopupItem 'Add to Favorites'
        Wait-Element $script:Browser @('Favorites') '' '' 'Sidebar' | Out-Null
        # A document's row in the sidebar has the document's menu.
        Open-Popup (Wait-Element $script:Browser @('Parity Alpha') '' '' 'Sidebar') | Out-Null
        Assert-PopupItems @('Remove from Favorites', 'Get Info', 'Open Document')
        Choose-PopupItem 'Remove from Favorites'
        Wait-Until 'favorite document removed from the sidebar' { !(Find-Element $script:Browser @('Parity Alpha') '' '' 'Sidebar') } | Out-Null
    }
    Scenario 'sort-and-columns' @('PAGE-sort', 'PAGE-columns-chooser') {
        Reset-Browser
        $heading = { Wait-Element $script:Browser @('Title') 'Text' '' 'Main' }
        $mark = { $name = (& $heading).Current.Name; if ($name -match ' ([▴▾])$') { $Matches[1] } else { '' } }
        $order = { param($sorted)
            $alpha = (Wait-Element $script:Browser @('Parity Alpha') 'Text' '' 'Main').Current.BoundingRectangle.Top
            $gamma = (Wait-Element $script:Browser @('Parity Gamma') 'Text' '' 'Main').Current.BoundingRectangle.Top
            if ($sorted -eq '▴') { $alpha -lt $gamma } else { $alpha -gt $gamma }
        }
        $before = & $mark
        Click-Element (& $heading)
        $first = Wait-Until 'Title sorted' { $now = & $mark; if ($now -and $now -ne $before) { $now } }
        Wait-Until "rows in $first order" { & $order $first } | Out-Null
        Click-Element (& $heading)
        $second = Wait-Until 'Title sorted the other way' { $now = & $mark; if ($now -and $now -ne $first) { $now } }
        Wait-Until "rows in $second order" { & $order $second } | Out-Null
        Click-Named $script:Browser @('Today') 'Sidebar'; Click-Named $script:Browser @('Collection') 'Sidebar'
        Wait-Element $script:Browser @('Collection') '' 'title' 'Main' | Out-Null
        Wait-Until 'sort kept for Collection' { (& $mark) -eq $second } | Out-Null
        Click-Element (Wait-Element $script:Browser @('Health') 'Text' '' 'Main') -Right
        $box = Wait-Element $script:Browser @('Health') 'CheckBox' '' 'Main'
        Assert-True ($box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -eq 'On') 'Health is shown but not ticked.'
        Press $script:Browser @('Health') 'CheckBox'
        Wait-Until 'Health column hidden' { !(Find-Element $script:Browser @('Health') 'Text' '' 'Main') } | Out-Null
        Close-PageMenus
        Click-Named $script:Browser @('Today') 'Sidebar'; Click-Named $script:Browser @('Collection') 'Sidebar'
        Wait-Element $script:Browser @('Progress') 'Text' '' 'Main' | Out-Null
        Assert-True (!(Find-Element $script:Browser @('Health') 'Text' '' 'Main')) 'The hidden column came back.'
        Click-Element (& $heading) -Right
        Press $script:Browser @('Health') 'CheckBox'
        Wait-Element $script:Browser @('Health') 'Text' '' 'Main' | Out-Null
        Close-PageMenus
    }
    Scenario 'cards-preview-and-context' @('PRV-card', 'PRV-several-cards', 'CTX-cards', 'PRV-document-book', 'MENU-edit-deselect-all', 'MENU-study-study-paragraph') {
        Reset-Browser; Send-Keys '^1'
        Wait-Element $script:Browser @('Kind') 'Text' '' 'Main' | Out-Null
        # A click right after the view changes can leave no card chosen, so it is made again.
        Wait-Until 'card shown in the preview' {
            Click-Element (Wait-Element $script:Browser @($alphaFirst) '' '' 'Main')
            $shownBy = [DateTime]::UtcNow.AddSeconds(2)
            while (!(Find-Element $script:Browser @('Flip') 'Button' '' 'Preview') -and [DateTime]::UtcNow -lt $shownBy) { Start-Sleep -Milliseconds 150 }
            [bool](Find-Element $script:Browser @('Flip') 'Button' '' 'Preview')
        } | Out-Null
        Click-Element (Wait-Element $script:Browser @($alphaSecond) '' '' 'Main') -Control
        Wait-Element $script:Browser @('2 Paragraph Cards Selected', '2 Cards Selected') '' '' 'Preview' | Out-Null
        Open-MenuPath $script:Browser 'Edit/Deselect All'
        Wait-Until 'no card chosen after Deselect All' {
            !(Find-Element $script:Browser @('2 Paragraph Cards Selected', '2 Cards Selected') '' '' 'Preview') -and !(Find-Element $script:Browser @('Flip') 'Button' '' 'Preview')
        } | Out-Null
        Click-Named $script:Browser @($alphaFirst) 'Main'
        Wait-Element $script:Browser @('Flip') 'Button' '' 'Preview' | Out-Null
        # As Cards it reads Study Card; as Paragraphs, Study Paragraph.
        $studyOne = @('Study/Study Card', 'Study/Study Paragraph') | Where-Object { Get-MenuEntry $script:Browser $_ } | Select-Object -First 1
        Assert-True ($null -ne $studyOne) 'The Study menu has no Study Card or Study Paragraph.'
        Open-MenuPath $script:Browser $studyOne
        $study = Wait-Window 'Study'; Wait-Element $study @('Flip') 'Button' | Out-Null
        Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study closed' { !(Find-Window 'Study') } | Out-Null
        $items = Open-Popup (Wait-Element $script:Browser @($alphaFirst) '' '' 'Main')
        Assert-PopupItems @('Study', 'Get Info', 'Change Tier')
        Assert-True (@($items | Where-Object { $_ -in 'Bookmark Card', 'Remove Bookmark' }).Count -eq 1) "No Bookmark Card in the card's menu: $($items -join ', ')."
        Choose-PopupItem 'Study'
        $study = Wait-Window 'Study'; Wait-Element $study @('Flip') 'Button' | Out-Null
        Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study closed' { !(Find-Window 'Study') } | Out-Null
        # A document's page previews the document, at the paragraph chosen.
        Reset-Browser; Select-Document 'Parity Alpha' -Open
        Wait-Element $script:Browser @('First section') '' '' 'Preview' | Out-Null
        Click-Named $script:Browser @($alphaEighth) 'Main'
        # The book is the preview's web view of the document's file (ankimedia://media/<file>).
        Wait-Until 'preview at the chosen paragraph' {
            $main = Get-MainRect $script:Browser
            $book = @(Get-Elements $script:Browser | Where-Object { $_.Current.Name -like 'ankimedia://media/*' -and $_.Current.BoundingRectangle.Left -ge $main.Right } |
                ForEach-Object { $_.Current.BoundingRectangle })[0]
            @(Get-Elements $script:Browser | Where-Object { $_.Current.Name -eq $alphaEighth } | ForEach-Object { $_.Current.BoundingRectangle } |
                Where-Object { $_.Left -ge $book.Left -and $_.Top -ge $book.Top -and $_.Bottom -le $book.Bottom }).Count -gt 0
        } | Out-Null
    }
    Scenario 'preview-toggle' @('PRV-toggle', 'SC-toggle-preview', 'HDR-preview-button', 'MENU-view-toggle-preview') {
        Reset-Browser
        Assert-MenuState $script:Browser 'View/Hide Preview' $true 'Ctrl+Shift+P'
        Focus-Window $script:Browser; Send-Keys '^+p'
        Wait-Until 'Show Preview menu after hiding' { Get-MenuEntry $script:Browser 'View/Show Preview' } | Out-Null
        Press $script:Browser @('Show or Hide Preview')
        Wait-Until 'Hide Preview menu after showing' { Get-MenuEntry $script:Browser 'View/Hide Preview' } | Out-Null
    }
    Scenario 'document-page-and-original-current' @('PAGE-open-document', 'DOC-original', 'DOC-current', 'DOC-reuse', 'MENU-file-open-document', 'MENU-file-open-document-items') {
        Reset-Browser; Select-Document 'Parity Alpha' -Open
        Open-MenuPath $script:Browser 'File/Open Document' -Inspect
        try {
            foreach ($copy in @('Source', 'Original', 'Current', 'PDF')) { Assert-True ($null -ne (Get-MenuEntry $script:Browser "File/Open Document/$copy")) "Open Document lacks $copy." }
        } finally { Close-Menus $script:Browser }
        foreach ($copy in @('Original', 'Current')) {
            Open-MenuPath $script:Browser ('File/Open Document/' + $copy)
            $title = 'Parity Alpha ' + [char]0x2013 + ' ' + $copy
            $document = Wait-Window $title
            Wait-Text $document 'First section'
            Wait-Text $document 'parityalphaneedle is a unique search word. This paragraph describes a cedar tree.'
            Assert-MenuBar $document
            $handle = $document.Current.NativeWindowHandle
            Open-MenuPath $script:Browser ('File/Open Document/' + $copy)
            Assert-True (@(Get-AppWindows | Where-Object { $_.Current.Name -eq $title }).Count -eq 1) "Duplicate $copy windows."
            Assert-True ((Find-Window $title).Current.NativeWindowHandle -eq $handle) "$copy window was recreated."
            Close-Window (Find-Window $title)
        }
    }
    Scenario 'get-info-edit-validation-and-save' @('DLG-info-fields', 'DLG-info-date', 'DLG-info-save', 'HDR-get-info-button') {
        Reset-Browser; Select-Document 'Parity Alpha'; Press $script:Browser @('Get Info')
        $info = Wait-Window 'Get Info'
        foreach ($name in @('Title', 'Authors', 'Date Published (YYYY-MM-DD or YYYY)', 'Subject', 'Classification', 'Source', 'Type')) { Wait-Element $info @($name) 'Edit' | Out-Null }
        Wait-Text $info 'Comments'
        Set-Field $info @('Date Published (YYYY-MM-DD or YYYY)') 'bad'
        Wait-Until 'invalid date disables Save' { !(Wait-Element $info @('Save') 'Button').Current.IsEnabled } | Out-Null
        Set-Field $info @('Date Published (YYYY-MM-DD or YYYY)') '2026'
        Set-Field $info @('Authors') 'Parity Author'
        Set-Field $info @('Subject') 'Parity Subject'
        Set-Field $info @('Classification') 'Parity Class'
        Set-Field $info @('Type') 'Parity Type'
        Press $info @('Save')
        Wait-Until 'Get Info closes after Save' { !(Find-Window 'Get Info') } | Out-Null
        Press $script:Browser @('Get Info'); $info = Wait-Window 'Get Info'
        Assert-True ((Read-Field $info 'Authors') -eq 'Parity Author') 'Authors did not persist.'
        Assert-True ((Read-Field $info 'Subject') -eq 'Parity Subject') 'Subject did not persist.'
        Press $info @('Cancel')
        Focus-Window $script:Browser; Send-Keys '^4'; Wait-Element $script:Browser @('Parity Author') '' '' 'Main' | Out-Null
        Send-Keys '^5'; Wait-Element $script:Browser @('Parity Subject') '' '' 'Main' | Out-Null
    }
    Scenario 'citation-chooser-and-save' @('DLG-info-citation-chooser') {
        Reset-Browser; Select-Document 'Parity Alpha'; Press $script:Browser @('Get Info')
        $info = Wait-Window 'Get Info'; Press $info @('Add Citation File…')
        Choose-File 'Choose a BibTeX file with the document’’s reference' (Join-Path $fixtureFolder 'Parity Alpha.bib') 'Add'
        Wait-Text $info 'Filled in from the citation'
        Assert-True ((Read-Field $info 'Authors') -match 'Ada') 'Citation did not fill Authors.'
        Press $info @('Save')
    }
    Scenario 'info-pdf-attachment' @('DLG-info-pdf-chooser') {
        Reset-Browser; Select-Document 'Parity Alpha'; Press $script:Browser @('Get Info')
        $info = Wait-Window 'Get Info'; Press $info @('Add PDF…')
        $chooser = Wait-Window 'Choose a PDF for the document'
        Wait-Until 'PDF file type in the chooser' { @(Get-Elements $chooser | Where-Object { $_.Current.Name -match '^PDF( \(\*\.pdf\))?$' }).Count -gt 0 } | Out-Null
        Choose-File 'Choose a PDF for the document' (Join-Path $fixtureFolder 'Parity Alpha.pdf') 'Add'
        Wait-Element $info @('Open') 'Button' | Out-Null
        Press $info @('Remove')
        Wait-Element $info @('Add PDF…') 'Button' | Out-Null
        Assert-True (!(Find-Element $info @('Open') 'Button')) 'Open remains after Remove.'
        Press $info @('Cancel')
        Wait-Until 'Get Info closed' { !(Find-Window 'Get Info') } | Out-Null
    }
    Scenario 'several-documents-info' @('DLG-several-confirm', 'DLG-info-several', 'PAGE-open-info', 'CTX-info', 'PAGE-header') {
        Reset-Browser
        Wait-Element $script:Browser @('Documents') '' '' 'Main' | Out-Null
        Select-Document 'Parity Alpha'
        Click-Element (Wait-Element $script:Browser @('Parity Beta') '' '' 'Main') -Control
        Wait-Text $script:Browser '2 Documents Selected'
        Open-Popup (Wait-Element $script:Browser @('Parity Beta') '' '' 'Main') | Out-Null
        Choose-PopupItem 'Get Info'
        $confirm = Wait-WindowWith 'Are you sure you want to edit information for multiple documents?'
        Wait-Element $confirm @('Cancel') 'Button' | Out-Null
        Press $confirm @('Edit Documents')
        $info = Wait-Window 'Get Info'
        Wait-Text $info '2 Documents'
        # Parity Alpha has authors from its citation, Parity Beta none.
        Wait-Element $info @('Authors (Mixed)') 'Edit' | Out-Null
        Set-Field $info @('Subject', 'Subject (Mixed)') 'Parity Shared'
        Set-Field $info @('Classification', 'Classification (Mixed)') 'Parity Shared Class'
        Press $info @('Save')
        Wait-Until 'Get Info closed' { !(Find-Window 'Get Info') } | Out-Null
        Focus-Window $script:Browser; Send-Keys '^5'
        $subject = { Wait-Element $script:Browser @('Parity Shared') '' '' 'Main' }
        Open-Popup (& $subject) | Out-Null; Choose-PopupItem 'Add to Favorites'
        Wait-Element $script:Browser @('Parity Shared') '' '' 'Sidebar' | Out-Null
        Open-Popup (& $subject) | Out-Null; Choose-PopupItem 'Remove from Favorites'
        Wait-Until 'subject removed from Favorites' { !(Find-Element $script:Browser @('Parity Shared') '' '' 'Sidebar') } | Out-Null
        Click-Element (& $subject) -Double
        Wait-Element $script:Browser @('Parity Shared') '' 'title' 'Main' | Out-Null
        Wait-Until 'the subject''s documents' {
            if ((Find-Element $script:Browser @('Parity Alpha') '' '' 'Main') -and (Find-Element $script:Browser @('Parity Beta') '' '' 'Main')) { return $true }
            Send-Keys '^3'; Start-Sleep -Milliseconds 300; $false
        } | Out-Null
        Assert-True (!(Find-Element $script:Browser @('Parity Gamma') '' '' 'Main')) 'Parity Gamma is listed under a subject it does not have.'
        Wait-Element $script:Browser @('Documents') '' '' 'Main' | Out-Null
        Select-Document 'Parity Beta' -Open
        Wait-Element $script:Browser @('Parity Beta') '' 'title' 'Main' | Out-Null
        Wait-Element $script:Browser @('Parity Shared · Parity Shared Class') '' '' 'Main' | Out-Null
    }
    Scenario 'url-invalid-alert' @('HDR-import-url-button', 'DLG-import-url', 'DLG-import-url-invalid', 'MENU-file-import-url') {
        Reset-Browser
        Open-MenuPath $script:Browser 'File/Import from URL…'
        Press (Wait-Window 'Import from URL') @('Cancel')
        Wait-Until 'address box closed' { !(Find-Window 'Import from URL') } | Out-Null
        Press $script:Browser @('Import from URL…')
        $dialog = Wait-Window 'Import from URL'
        Wait-Text $dialog 'Enter the address of a web page, or of a text or Markdown file.'
        Set-Field $dialog @() 'foo' 'i-address'
        Press $dialog @('Import')
        $alert = Wait-Until 'invalid URL alert' {
            foreach ($w in @(Get-AppWindows)) { if (Find-Element $w @('A web address starts with http:// or https://.')) { return $w } }
        }
        Wait-Text $alert 'Couldn’’t import “foo”'; Press $alert @('OK')
    }
    Scenario 'alerts-one-at-a-time' @('DLG-alerts') {
        Reset-Browser
        $missing = @('parity-missing-a.txt', 'parity-missing-b.txt') | ForEach-Object { Join-Path $script:Scratch $_ }
        $second = Start-Process -FilePath $script:Exe -WorkingDirectory (Split-Path $script:Exe) -PassThru -ArgumentList (($missing | ForEach-Object { '"' + $_ + '"' }) -join ' ')
        $script:Processes.Add($second)
        Assert-True ($second.WaitForExit(7000)) 'Second process did not forward and exit.'
        $first = Wait-WindowWith 'Couldn’’t import “parity-missing-a.txt”'
        Assert-True (!(Find-WindowWith 'Couldn’’t import “parity-missing-b.txt”')) 'Two alerts are shown at once.'
        Press $first @('OK')
        $next = Wait-WindowWith 'Couldn’’t import “parity-missing-b.txt”'
        Press $next @('OK')
        Wait-Until 'alerts dismissed' { !(Find-WindowWith 'Couldn’’t import “parity-missing-b.txt”') } | Out-Null
    }
    Scenario 'copy-confirmations-never-write-anki' @('DLG-copy-confirm', 'MENU-file-copy-from-anki', 'MENU-file-copy-to-anki') {
        Reset-Browser
        foreach ($direction in @('from', 'to')) {
            Open-MenuPath $script:Browser ("File/Copy PBIR Decks $direction Anki…")
            $dialog = Wait-Window 'Copy PBIR Decks'
            $names = if ($direction -eq 'from') { @('Anki', 'Pilcrow') } else { @('Pilcrow', 'Anki') }
            Wait-Text $dialog "Copy the PBIR decks from $($names[0]) to $($names[1])?"
            Wait-Element $dialog @('Copy') 'Button' | Out-Null
            Press $dialog @('Cancel')
        }
    }
    Scenario 'new-dossier-rename-selection' @('SC-new-dossier', 'DLG-rename-dossier', 'SIDE-dossiers-section', 'MENU-file-new-dossier',
        'MENU-file-add-to-dossier', 'MENU-file-add-to-dossier-items', 'MENU-file-rename-dossier') {
        Reset-Browser; Send-Keys '^n'
        $rename = Wait-Window 'Rename Dossier'
        Set-Field $rename @() 'Parity Dossier' 'i-name'; Press $rename @('Rename')
        Wait-Element $script:Browser @('Dossiers') '' '' 'Sidebar' | Out-Null
        Wait-Element $script:Browser @('Parity Dossier') '' '' 'Sidebar' | Out-Null
        Reset-Browser; Select-Document 'Parity Alpha'
        Open-MenuPath $script:Browser 'File/Add to Dossier/Parity Dossier'
        Click-Named $script:Browser @('Parity Dossier') 'Sidebar'
        Select-Document 'Parity Alpha'
        Open-MenuPath $script:Browser 'File/Rename Dossier'
        $rename = Wait-Window 'Rename Dossier'; Set-Field $rename @() 'Parity Renamed' 'i-name'; Press $rename @('Rename')
        Wait-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar' | Out-Null
    }
    Scenario 'favorites-and-smart-dossier' @('SIDE-favorites-section', 'MENU-file-toggle-favorite', 'MENU-file-save-smart-dossier') {
        Reset-Browser; Select-Document 'Parity Alpha' -Open
        Open-MenuPath $script:Browser 'File/Add to Favorites'
        Wait-Element $script:Browser @('Favorites') '' '' 'Sidebar' | Out-Null
        Assert-MenuState $script:Browser 'File/Remove from Favorites' $true
        Open-MenuPath $script:Browser 'File/Remove from Favorites'
        Reset-Browser
        # A search's page lists the paragraphs it finds; Save as a Smart Dossier needs only the page.
        Set-Field $script:Browser @('Search') 'parityalphaneedle'
        Wait-Element $script:Browser @('“parityalphaneedle” in Collection') '' '' 'Main' | Out-Null
        Open-MenuPath $script:Browser 'File/Save as a Smart Dossier'
        $file = Join-Path $script:Media '_ir2_dossiers.json'
        Wait-Until 'saved smart dossier' {
            if (!(Test-Path -LiteralPath $file)) { return $false }
            @((Read-SharedText $file | ConvertFrom-Json) | Where-Object { $_.PSObject.Properties['search'] -and $_.search }).Count -gt 0
        } | Out-Null
    }
    Scenario 'sidebar-dossier-controls' @('SIDE-new-dossier-button', 'CTX-list-dossier', 'CTX-action-dossier-rename-delete', 'DLG-delete-dossier',
        'MENU-file-delete-dossier', 'MENU-file-new-dossier-from-selection') {
        Reset-Browser
        $naming = { param($value) Wait-Until "dossier name field '$value' with the keyboard" {
            $field = Find-Element $script:Browser @() 'Edit' '' 'Sidebar'
            $field -and $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq $value -and
                [Windows.Automation.AutomationElement]::FocusedElement.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                [Windows.Automation.AutomationElement]::FocusedElement.Current.BoundingRectangle.Left -lt $field.Current.BoundingRectangle.Right
        } | Out-Null }
        Click-Element (Wait-Element $script:Browser @('New Dossier') 'Button' '' 'Sidebar')
        $field = Wait-Element $script:Browser @() 'Edit' '' 'Sidebar'
        & $naming $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
        Send-Keys '^a'; Send-Text 'Parity Plus'; Send-Keys '{ENTER}'
        $row = { Wait-Element $script:Browser @($args[0]) '' '' 'Sidebar' }
        Open-Popup (& $row 'Parity Plus') | Out-Null
        Assert-PopupItems @('Rename Dossier', 'Delete Dossier')
        Choose-PopupItem 'Rename Dossier'
        & $naming 'Parity Plus'
        Send-Keys '^a'; Send-Text 'Parity Plus Two'; Send-Keys '{ENTER}'
        Open-Popup (& $row 'Parity Plus Two') | Out-Null; Choose-PopupItem 'Delete Dossier'
        $question = 'Are you sure you want to delete the dossier “Parity Plus Two”?'
        $alert = Wait-WindowWith $question
        Wait-Text $alert 'Its documents stay in your collection.'; Wait-Element $alert @('Delete') 'Button' | Out-Null
        Press $alert @('Cancel'); Wait-Until 'confirmation closed' { !(Find-WindowWith $question) } | Out-Null
        Click-Named $script:Browser @('Parity Plus Two') 'Sidebar'
        Open-MenuPath $script:Browser 'File/Delete Dossier'
        Press (Wait-WindowWith $question) @('Delete')
        Wait-Until 'dossier deleted' { !(Find-Element $script:Browser @('Parity Plus Two') '' '' 'Sidebar') } | Out-Null
        # A Smart Dossier is named by its search, so it has Delete Dossier and no Rename Dossier.
        Reset-Browser; Set-Field $script:Browser @('Search') 'paritybetaneedle'
        Wait-Element $script:Browser @('“paritybetaneedle” in Collection') '' 'title' 'Main' | Out-Null
        Open-MenuPath $script:Browser 'File/Save as a Smart Dossier'
        Open-Popup (& $row '“paritybetaneedle” in Collection') | Out-Null
        Assert-PopupItems @('Delete Dossier') @('Rename Dossier')
        Choose-PopupItem 'Delete Dossier'
        $smart = 'Are you sure you want to delete the Smart Dossier “paritybetaneedle” in Collection?'
        Press (Wait-WindowWith $smart) @('Delete')
        Wait-Until 'Smart Dossier deleted' { !(Find-Element $script:Browser @('“paritybetaneedle” in Collection') '' '' 'Sidebar') } | Out-Null
        # A dossier of the selection holds it from the start; from the menu it is named in the Rename Dossier box.
        Reset-Browser; Select-Document 'Parity Gamma'
        Open-MenuPath $script:Browser 'File/New Dossier from Selection'
        $rename = Wait-Window 'Rename Dossier'
        Set-Field $rename @() 'Parity Selection' 'i-name'; Press $rename @('Rename')
        Click-Named $script:Browser @('Parity Selection') 'Sidebar'
        Wait-Element $script:Browser @('Parity Selection') '' 'title' 'Main' | Out-Null
        Wait-Element $script:Browser @('Parity Gamma') '' '' 'Main' | Out-Null
        Assert-True (!(Find-Element $script:Browser @('Parity Alpha') '' '' 'Main')) 'The selection''s dossier holds a document not selected.'
        Click-Named $script:Browser @('Parity Selection') 'Sidebar'
        Open-MenuPath $script:Browser 'File/Delete Dossier'
        Press (Wait-WindowWith 'Are you sure you want to delete the dossier “Parity Selection”?') @('Delete')
        Wait-Until 'selection dossier deleted' { !(Find-Element $script:Browser @('Parity Selection') '' '' 'Sidebar') } | Out-Null
    }
    Scenario 'remove-from-dossier' @('MENU-file-remove-from-dossier') {
        # Parity Alpha leaves the dossier and is added again, as the saved dossiers are checked at Quit.
        Reset-Browser; Click-Named $script:Browser @('Parity Renamed') 'Sidebar'
        Wait-Element $script:Browser @('Parity Renamed') '' 'title' 'Main' | Out-Null
        Select-Document 'Parity Alpha'
        Open-MenuPath $script:Browser 'File/Remove from Dossier'
        Wait-Until 'Parity Alpha removed from the dossier' { !(Find-Element $script:Browser @('Parity Alpha') '' '' 'Main') } | Out-Null
        Reset-Browser; Select-Document 'Parity Alpha'
        Open-MenuPath $script:Browser 'File/Add to Dossier/Parity Renamed'
        Click-Named $script:Browser @('Parity Renamed') 'Sidebar'
        Wait-Element $script:Browser @('Parity Alpha') '' '' 'Main' | Out-Null
    }
    Scenario 'change-tier-and-export-citations' @('MENU-file-change-tier', 'MENU-file-change-tier-items', 'MENU-file-export-citations') {
        $tierMarked = { param($tier)
            Open-MenuPath $script:Browser 'File' -Inspect
            try { (Get-MenuEntry $script:Browser "File/Change Tier/$tier").Checked } finally { Close-Menus $script:Browser }
        }
        Reset-Browser; Select-Document 'Parity Beta'
        Open-MenuPath $script:Browser 'File' -Inspect
        try { foreach ($tier in 1..8) { Assert-True ($null -ne (Get-MenuEntry $script:Browser "File/Change Tier/Tier $tier")) "Change Tier lacks Tier $tier." } }
        finally { Close-Menus $script:Browser }
        Wait-Until 'Tier 8 marked for an imported document' { & $tierMarked 'Tier 8' } | Out-Null
        Open-MenuPath $script:Browser 'File/Change Tier/Tier 3'
        Wait-Until 'Tier 3 marked after the move' { & $tierMarked 'Tier 3' } | Out-Null
        Open-MenuPath $script:Browser 'File/Change Tier/Tier 8'
        Wait-Until 'Tier 8 marked again' { & $tierMarked 'Tier 8' } | Out-Null
        # Parity Alpha's citation came from its BibTeX file (citation-chooser-and-save).
        Reset-Browser; Select-Document 'Parity Alpha'
        Open-MenuPath $script:Browser 'File/Export Citations…'
        $exported = Join-Path $script:Scratch 'Exported Citations.bib'
        Choose-File 'Export Citations' $exported 'Save'
        Wait-Until 'citations written' { (Test-Path -LiteralPath $exported) -and ((Get-Content -LiteralPath $exported -Raw) -match 'Example, Ada') } | Out-Null
    }
    Scenario 'set-reminder-and-reminders-view' @('DLG-reminder', 'MENU-file-set-reminder') {
        Reset-Browser; Select-Document 'Parity Beta'
        Open-MenuPath $script:Browser 'File/Set Reminder…'
        $reminder = Wait-Window 'Set Reminder'
        Wait-Text $reminder 'From'; Wait-Text $reminder 'To'
        Assert-True (@(Get-Elements $reminder | Where-Object { $_.Current.Name -match '^About .+ cards? a day, over .+ days?\.$' }).Count -gt 0) 'Reminder summary is absent.'
        Press $reminder @('Set Reminder')
        Wait-Until 'reminder form closes' { !(Find-Window 'Set Reminder') } | Out-Null
        Click-Named $script:Browser @('Reminders') 'Sidebar'
        Select-Document 'Parity Beta'
    }
    Scenario 'settings-tabs-and-sidebar-live' @('SET-window', 'SET-general-multiplier', 'SET-general-today', 'SET-general-postpone', 'SET-sidebar', 'SET-sidebar-live', 'SIDE-hidden-items', 'SET-citations', 'SC-settings', 'MENU-file-settings') {
        Reset-Browser; Send-Keys '^,'
        $settings = Wait-Window 'Settings'
        foreach ($text in @('General', 'Sidebar', 'Citations', 'Study limit multiplier', 'Base multiplier (α)', 'Health exponent (β)', 'Cards to study today', 'All Tiers', 'Postpone documents', 'With Health below', 'With at least')) { Wait-Text $settings $text }
        $handle = $settings.Current.NativeWindowHandle
        Open-MenuPath $script:Browser 'File/Settings'
        Assert-True ((Wait-Window 'Settings').Current.NativeWindowHandle -eq $handle) 'Settings did not reuse the existing window.'
        Press $settings @('Sidebar')
        Wait-Text $settings 'Show these items in the sidebar'; Wait-Text $settings 'Show these sections'
        # The setting is a clickable row, not a checkbox, so its text is clicked.
        Click-Element (Wait-Element $settings @('Recently Studied'))
        Wait-Until 'Recently Studied hidden in browser' { !(Find-Element $script:Browser @('Recently Studied') '' '' 'Sidebar') } | Out-Null
        Click-Element (Wait-Element $settings @('Recently Studied'))
        Wait-Element $script:Browser @('Recently Studied') '' '' 'Sidebar' | Out-Null
        Press $settings @('Citations'); Wait-Text $settings 'Type names'; Press $settings @('Restore Defaults')
        Close-Window $settings
    }
    Scenario 'statistics-collection-document-reuse' @('STAT-collection', 'STAT-document', 'STAT-reuse', 'MENU-file-show-list-statistics', 'MENU-file-show-statistics') {
        Reset-Browser; Open-MenuPath $script:Browser 'File/Show List Statistics'
        $statistics = Wait-Window 'Collection Statistics'; Assert-MenuBar $statistics
        foreach ($text in @('Progress, Comprehension and Health', 'Card Counts', 'Reviews', 'Paragraph cards', 'Quiz cards')) { Wait-Text $statistics $text }
        foreach ($range in @('1 Month', '3 Months', '1 Year', 'All')) { Press $statistics @($range) }
        $handle = $statistics.Current.NativeWindowHandle
        Open-MenuPath $script:Browser 'File/Show List Statistics'
        Assert-True ((Wait-Window 'Collection Statistics').Current.NativeWindowHandle -eq $handle) 'Statistics was not reused.'
        Close-Window (Find-Window 'Collection Statistics')
        Select-Document 'Parity Alpha' -Open
        Open-MenuPath $script:Browser 'File/Show Statistics'
        $statistics = Wait-Window 'Parity Alpha Statistics'; Close-Window $statistics
    }
    Scenario 'help-and-about' @('HELP-window', 'HELP-buttons', 'SC-help', 'ABOUT-box', 'MENU-help-help', 'MENU-help-about') {
        Reset-Browser; Send-Keys '{F1}'
        $help = Wait-Window 'Pilcrow Help'
        Assert-True (!(Find-Element $help @('Pilcrow Help isn’’t installed'))) 'Package is missing its help book.'
        foreach ($name in @('Back', 'Forward', 'Pilcrow Help')) { Wait-Element $help @($name) 'Button' | Out-Null }
        Wait-Until 'installed help page contains local navigation links' {
            @(Get-Elements $help | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Hyperlink -and !$_.Current.IsOffscreen }).Count -gt 0
        } | Out-Null
        Assert-True (!(Wait-Element $help @('Back') 'Button').Current.IsEnabled) 'Help Back is enabled on initial home page.'
        Assert-True (!(Wait-Element $help @('Forward') 'Button').Current.IsEnabled) 'Help Forward is enabled on initial home page.'
        Press $help @('Pilcrow Help'); Close-Window $help
        Open-MenuPath $script:Browser 'Help/About Pilcrow'
        $about = Wait-Until 'About content' {
            foreach ($w in @(Get-AppWindows)) { if (Find-Element $w @('Pilcrow 0.6')) { return $w } }
        }
        Wait-Text $about 'Pilcrow 0.6'
        Assert-True (@(Get-Elements $about | Where-Object { $_.Current.Name -match 'Windows port\.' -and $_.Current.Name -match 'https://github.com/NihongoTopics/Pilcrow' -and $_.Current.Name -match 'Affero' }).Count -gt 0) 'About description, website or license is absent.'
        Press $about @('OK')
    }
    Scenario 'delete-and-postpone-cancel' @('DLG-delete-documents', 'DLG-postpone') {
        Reset-Browser; Select-Document 'Parity Gamma'
        foreach ($command in @('Delete from Collection', 'Postpone Document')) {
            Open-MenuPath $script:Browser ('File/' + $command)
            $dialog = Wait-Until "$command confirmation" {
                foreach ($w in @(Get-AppWindows)) { if (Find-Element $w @('Cancel') 'Button') { return $w } }
            }
            $action = if ($command -eq 'Delete from Collection') { 'Delete Document' } else { 'Postpone Document' }
            Wait-Element $dialog @($action) 'Button' | Out-Null
            Press $dialog @('Cancel'); Select-Document 'Parity Gamma'
        }
    }
    Scenario 'study-button-and-all-done' @('PAGE-study-button', 'STU-states') {
        Reset-Browser; Select-Document 'Parity Gamma' -Open
        # A document's page studies New or Review; Parity Gamma has no card to review.
        Click-Element (Wait-Element $script:Browser @('Study') 'Button' '' 'Main')
        Wait-Element $script:Browser @('New') 'Text' '' 'Main' | Out-Null
        Click-Element (Wait-Element $script:Browser @('Review') 'Text' '' 'Main')
        Start-Sleep -Milliseconds 1500
        Assert-True (!(Find-Window 'Study')) 'An unavailable study choice started studying.'
        Click-Element (Wait-Element $script:Browser @('New') 'Text' '' 'Main')
        $study = Wait-Window 'Study'; Wait-Element $study @('Flip') 'Button' | Out-Null
        Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study closed' { !(Find-Window 'Study') } | Out-Null
        Press $script:Browser @('New')
        $study = Wait-Window 'Study'
        for ($answers = 0; ; $answers++) {
            $state = Wait-Until 'a card or the end' {
                if (Find-Element $study @('All Done', 'All Done for Today')) { 'done' } elseif (Find-Element $study @('Flip') 'Button') { 'card' }
            }
            if ($state -eq 'done') { break }
            Assert-True ($answers -lt 12) 'Parity Gamma never ran out of new cards.'
            Press $study @('Flip'); Press $study @('Easy'); $script:ExpectedReviews++
            Wait-Until 'answer taken' { !(Find-Element $study @('Easy') 'Button') } | Out-Null
        }
        # Its title names what was studied: "the new cards of “Parity Gamma”" for New.
        Assert-True (@(Get-Elements $study | Where-Object { $_.Current.Name -match '^You’’ve gone through .*Parity Gamma.*\.$' -or $_.Current.Name -eq 'This deck has no more cards due today.' }).Count -gt 0) 'All Done does not say what was gone through.'
        Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study closed' { !(Find-Window 'Study') } | Out-Null
    }
    Scenario 'study-question-answer-controls' @('STU-open', 'STU-flip-button', 'STU-answer-buttons', 'STU-source-text-button', 'STU-paragraph-buttons', 'STU-format-buttons', 'SC-flip',
        'MENU-study-flip', 'MENU-study-study-list', 'MENU-study-list-items') {
        # Today studies All, New or Review; a document's page reads Study Document, with New and Review.
        Reset-Browser; Click-Named $script:Browser @('Today') 'Sidebar'
        Wait-Element $script:Browser @('Today') '' 'title' 'Main' | Out-Null
        Open-MenuPath $script:Browser 'Study' -Inspect
        try {
            foreach ($choice in @('All', 'New', 'Review')) { Assert-True ($null -ne (Get-MenuEntry $script:Browser "Study/Study List/$choice")) "Study List lacks $choice." }
        } finally { Close-Menus $script:Browser }
        Reset-Browser; Select-Document 'Parity Alpha' -Open
        # A document's page studies New or Review (BrowserModel.studyChoices); All is Today's.
        Open-MenuPath $script:Browser 'Study/Study Document/New'
        $script:Study = Wait-Window 'Study'; Assert-MenuBar $script:Study
        Wait-Element $script:Study @('Flip') 'Button' | Out-Null
        foreach ($name in @('Source Text', 'Merge Previous', 'Merge Next', 'Extract', 'Bold', 'Italic', 'Underline', 'Highlight', 'Superscript', 'Subscript', 'Create', 'Bookmark Card')) { Wait-Element $script:Study @($name) | Out-Null }
        Assert-MenuState $script:Study 'Study/Flip' $true 'Ctrl+Enter'
        Assert-MenuState $script:Study 'Study/Good' $false
        Focus-Window $script:Study; Send-Keys '^{ENTER}'
        foreach ($name in @('Not Yet', 'Hard', 'Good', 'Easy', 'Discard')) { Wait-Element $script:Study @($name) 'Button' | Out-Null }
        Assert-MenuState $script:Study 'Study/Flip' $false
        Assert-MenuState $script:Study 'Study/Good' $true '3'
        Press $script:Study @('Good'); $script:ExpectedReviews++
        Wait-Element $script:Study @('Flip') 'Button' | Out-Null
    }
    Scenario 'study-format-menu' @('MENU-format-bold', 'MENU-format-italic', 'MENU-format-underline', 'MENU-format-highlight', 'MENU-format-superscript', 'MENU-format-subscript') {
        # The front's paragraph is editable: its text selected, each Format item applies its style, which the
        # menu then marks, and the same item takes it off again.
        $study = Wait-Window 'Study'; Wait-Element $study @('Flip') 'Button' | Out-Null
        $marked = { param($style)
            Open-MenuPath $study 'Format' -Inspect
            try { (Get-MenuEntry $study "Format/$style").Checked } finally { Close-Menus $study }
        }
        $page = @(Get-Elements $study | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Document } |
            Sort-Object { $_.Current.BoundingRectangle.Width * $_.Current.BoundingRectangle.Height } -Descending)[0]
        # The studied paragraph is editable, and UI Automation shows it as the card page's only group.
        $paragraph = @(Get-Elements $page | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Group -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty })[0]
        Assert-True ($null -ne $paragraph) 'The card has no editable paragraph.'
        Focus-Window $study; Click-Element $paragraph; Start-Sleep -Milliseconds 300; Send-Keys '^a'
        foreach ($style in @('Bold', 'Italic', 'Underline', 'Highlight', 'Superscript', 'Subscript')) {
            Open-MenuPath $study "Format/$style"
            Wait-Until "$style marked" { & $marked $style } | Out-Null
            Open-MenuPath $study "Format/$style"
            Wait-Until "$style taken off" { !(& $marked $style) } | Out-Null
        }
        Focus-Window $study; Send-Keys '{ESC}'
    }
    Scenario 'study-bookmark-infinite-and-create' @('SC-bookmark', 'STU-bookmark-button', 'STU-infinite-toggle', 'STU-create-menu', 'MENU-study-bookmark', 'MENU-study-infinite-review') {
        $study = Wait-Window 'Study'; Focus-Window $study
        Send-Keys '^d'; Wait-Element $study @('Remove Bookmark') | Out-Null
        Open-MenuPath $study 'Study/Infinite Review'
        Open-MenuPath $study 'Study' -Inspect
        Assert-True (Get-MenuEntry $study 'Study/Infinite Review').Checked 'Infinite Review did not become checked.'
        Send-Keys '{ESC}'; Open-MenuPath $study 'Study/Infinite Review'
        Press $study @('Flip')
        Press $study @('Create')
        foreach ($name in @('Cloze', 'Basic', 'True or False', 'Multiple Choice', 'Enumeration')) {
            Wait-Until "Create popup '$name'" { [PilcrowParity.Native]::OpenMenuItems($script:App.Id) -contains $name } | Out-Null
        }
        Send-Keys '{ESC}'
        Press $study @('Good'); $script:ExpectedReviews++
        Wait-Element $study @('Flip') 'Button' | Out-Null
    }
    Scenario 'study-space-and-number-hotkeys' @('STU-space-key', 'STU-number-keys') {
        $study = Wait-Window 'Study'
        # A paragraph card's front puts the caret in the paragraph and keys type there until Esc leaves it
        # (IRPageScript, on Linux too), so Space comes after Esc. The card's page is the window's largest
        # document; its toolbars are documents too.
        $card = {
            @(Get-Elements $study | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Document } |
                Sort-Object { $_.Current.BoundingRectangle.Width * $_.Current.BoundingRectangle.Height } -Descending)[0]
        }
        foreach ($key in 1..5) {
            Focus-Window $study
            # The card page takes Space and 1-5 through a script set after each phase change; a person's
            # key comes well after it, so the driver waits as long as a quick person would.
            $page = & $card; $page.SetFocus(); Start-Sleep -Milliseconds 600
            Send-Keys '{ESC}'; Start-Sleep -Milliseconds 300
            Send-Keys ' '; Wait-Element $study @('Good') 'Button' | Out-Null
            $page = & $card; $page.SetFocus(); Start-Sleep -Milliseconds 600
            Send-Keys ([string]$key); $script:ExpectedReviews++
            if ($key -lt 5) { Wait-Element $study @('Flip') 'Button' | Out-Null }
        }
        Wait-Until 'next question or completed study after fifth answer' {
            (Find-Element $study @('Flip') 'Button') -or (Find-Element $study @('All Done', 'All Done for Today'))
        } | Out-Null
    }
    Scenario 'window-menu-study' @('WIN-menu', 'MENU-window-study', 'MENU-window-browser') {
        $study = Wait-Window 'Study'
        Open-MenuPath $script:Browser 'Window/Study'
        Wait-Front $study
        Open-MenuPath $study 'Window/Browser'
        Wait-Front $script:Browser
    }
    Scenario 'study-close-shortcut' @('STU-close', 'SC-close-window', 'MENU-file-close-window') {
        $study = Wait-Window 'Study'; Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study hidden' { !(Find-Window 'Study') } | Out-Null
        Focus-Window $script:Browser
        Open-MenuPath $script:Browser 'Window' -Inspect
        Assert-True (!(Get-MenuEntry $script:Browser 'Window/Study')) 'Window/Study remains after ending the session.'
        Send-Keys '{ESC}'
    }
    Scenario 'study-answers-from-menu' @('MENU-study-answer-1', 'MENU-study-answer-2', 'MENU-study-answer-3', 'MENU-study-answer-4', 'MENU-study-answer-5',
        'MENU-file-mark-as-read', 'MENU-file-delete-documents') {
        Reset-Browser
        $files = @('Parity Delta.txt', 'Parity Epsilon.txt') | ForEach-Object { '"' + (Join-Path $fixtureFolder $_) + '"' }
        $second = Start-Process -FilePath $script:Exe -WorkingDirectory (Split-Path $script:Exe) -PassThru -ArgumentList ($files -join ' ')
        $script:Processes.Add($second)
        Assert-True ($second.WaitForExit(7000)) 'Second process did not forward and exit.'
        # The import opens the last file's page; the list shows both once it is back on Collection.
        Wait-Element $script:Browser @('Parity Epsilon') '' 'title' 'Main' | Out-Null
        Reset-Browser; Select-Document 'Parity Epsilon'
        Select-Document 'Parity Delta' -Open
        Open-MenuPath $script:Browser 'Study/Study Document/New'
        $study = Wait-Window 'Study'
        foreach ($answer in @('Not Yet', 'Hard', 'Good', 'Easy', 'Discard')) {
            Wait-Element $study @('Flip') 'Button' | Out-Null
            Open-MenuPath $study 'Study/Flip'
            Wait-Element $study @('Good') 'Button' | Out-Null
            Open-MenuPath $study "Study/$answer"; $script:ExpectedReviews++
            Wait-Until "$answer taken" { (Find-Element $study @('Flip') 'Button') -or (Find-Element $study @('All Done', 'All Done for Today')) } | Out-Null
        }
        Focus-Window $study; Send-Keys '^w'
        Wait-Until 'Study closed' { !(Find-Window 'Study') } | Out-Null
        # Mark as Read applies to completely new documents, which Parity Epsilon no longer is afterwards.
        # Anki logs Mark as Read as a Good answer for each of the document's paragraph cards, one per paragraph.
        Reset-Browser; Select-Document 'Parity Epsilon'
        Open-MenuPath $script:Browser 'File/Mark as Read'
        $script:ExpectedReviews += @(Get-Content -LiteralPath (Join-Path $fixtureFolder 'Parity Epsilon.txt') | Where-Object { $_.Trim() }).Count
        Wait-Until 'Parity Epsilon read' {
            Open-MenuPath $script:Browser 'File' -Inspect
            try { !(Get-MenuEntry $script:Browser 'File/Mark as Read').Enabled } finally { Close-Menus $script:Browser }
        } | Out-Null
        Open-MenuPath $script:Browser 'File/Delete from Collection'
        $question = 'Are you sure you want to delete “Parity Epsilon” from your collection?'
        Press (Wait-WindowWith $question) @('Delete Document')
        Wait-Until 'Parity Epsilon deleted' { !(Find-Element $script:Browser @('Parity Epsilon') '' '' 'Main') } | Out-Null
    }
    Scenario 'menu-bar-every-window' @('MENU-bar') {
        # Each window's bar was read in order where it opened (Assert-MenuBar).
        foreach ($name in @('Browser', 'Study', 'Collection Statistics', "Parity Alpha $([char]0x2013) Original", "Parity Alpha $([char]0x2013) Current")) {
            Assert-True $script:MenuBars.ContainsKey($name) "The menu bar of '$name' was not checked."
        }
    }
    Scenario 'sidebar-collapse' @('SIDE-collapse') {
        # Left collapsed: the reopened collection must show it so.
        Reset-Browser
        $heading = { Wait-Element $script:Browser @('Dossiers') 'Button' '' 'Sidebar' }
        $expanded = { (& $heading).GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Current.ExpandCollapseState -eq 'Expanded' }
        Wait-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar' | Out-Null
        Assert-True (& $expanded) 'Dossiers is open but does not say so.'
        Click-Element (& $heading)
        Wait-Until 'Dossiers collapsed' { !(Find-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar') -and !(& $expanded) } | Out-Null
        Click-Element (& $heading)
        Wait-Until 'Dossiers open' { (Find-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar') -and (& $expanded) } | Out-Null
        Click-Element (& $heading)
        Wait-Until 'Dossiers collapsed again' { !(Find-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar') } | Out-Null
    }
    # Every MENU row's entry and shortcut are checked in the native menu bar. A row no scenario drives is
    # reported ENTRY, not PASS: the action behind the entry is Commands.swift, shared with Linux, and runs
    # through the same WM_COMMAND dispatch the driven rows use, but this row's own effect is not observed.
    # A driven row stays its scenario's; a missing entry or shortcut still fails the run.
    $declared = @{}
    foreach ($match in [regex]::Matches([IO.File]::ReadAllText($PSCommandPath), "Scenario '[^']+' @\((?<rows>[^)]*)\)")) {
        foreach ($id in [regex]::Matches($match.Groups['rows'].Value, "'([^']+)'")) { $declared[$id.Groups[1].Value] = $true }
    }
    Scenario 'menu-entries' @() {
        Reset-Browser
        foreach ($row in $matrixRows) {
            if ($row.Mode -ne 'Auto' -or $row.Id -notlike 'MENU-*') { continue }
            $driven = $declared.ContainsKey($row.Id)
            $how = ($row.Steps -split '\|')[3].Trim()
            if ($how -notmatch '^(?<path>(?:File|Edit|View|Format|Go|Study|Window|Help)(?: > [^>(]+?)+?)(?: \((?<key>[^)]+)\))?(?:\. |\.$|$| with )') { continue }
            $key = if ($Matches.ContainsKey('key')) { $Matches.key } else { '' }
            $paths = @($Matches.path.Trim() -replace ' > ', '/')
            if ($how -match 'Also reads: (?<also>[^|]+?)\.?\s*$') {
                $paths += @($Matches.also -split ', ' | ForEach-Object { ($_.Trim().TrimEnd('.')) -replace ' > ', '/' })
            }
            $entry = $paths | ForEach-Object { Get-MenuEntry $script:Browser $_ } | Where-Object { $_ } | Select-Object -First 1
            if (!$entry) { continue }
            if ($key -and $entry.Label -notmatch ("\t" + [regex]::Escape($key) + '$')) {
                Add-Result "entry:$($row.Id)" 'FAIL' "Menu entry '$($entry.Path)' lacks shortcut '$key': '$($entry.Label)'." $(if ($driven) { @() } else { @($row.Id) })
                continue
            }
            if ($driven) { continue }
            $shortcut = if ($key) { " with shortcut $key" } else { '' }
            Add-Result "entry:$($row.Id)" 'ENTRY' "Native menu entry '$($entry.Path)'$shortcut is present; its effect is not driven." @($row.Id)
        }
    }
    Scenario 'quit-save-and-read-only-persistence' @('APP-quit', 'APP-collection-persist', 'MENU-file-quit') {
        Reset-Browser; Quit-App
        $notes = [int](Read-Scalar 'select count(*) from notes')
        # Answers only: Set Reminder reschedules cards, which Anki logs as manual entries (type 4 and up).
        $reviews = [int](Read-Scalar 'select count(*) from revlog where type < 4')
        Assert-True ($notes -ge 10) "Only $notes imported paragraph notes persisted."
        Assert-True ($script:ExpectedReviews -gt 0) 'No successful answer action was observed.'
        Assert-True ($reviews -eq $script:ExpectedReviews) "Saved $reviews reviews; expected $script:ExpectedReviews successful answer actions."
        Assert-True ([int](Read-Scalar "select count(*) from notes where flds like '%paritygammaneedle%'") -ge 1) 'Forwarded single-instance import did not persist.'
        Assert-True ([int](Read-Scalar "select count(*) from notes where (' ' || trim(tags) || ' ') like '% marked %'") -ge 1) 'No bookmarked note persisted with Anki marked tag.'
        $dossiers = @(Get-Content -LiteralPath (Join-Path $script:Media '_ir2_dossiers.json') -Raw -Encoding UTF8 | ConvertFrom-Json)
        Assert-True (@($dossiers | Where-Object { $_.name -eq 'Parity Renamed' -and @($_.documents).Count -eq 1 }).Count -eq 1) 'Dossier membership or rename did not persist.'
        [pscustomobject]@{ Notes = $notes; Reviews = $reviews; ExpectedReviews = $script:ExpectedReviews; Dossiers = $dossiers.Count } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutputDirectory 'persisted-outcomes.json') -Encoding UTF8
    }
    Scenario 'reopen-persisted-collection' @() {
        $script:App = Start-App
        Reset-Browser; Select-Document 'Parity Alpha'; Select-Document 'Parity Gamma'
        # Dossiers was left collapsed, which the collection keeps.
        $heading = Wait-Element $script:Browser @('Dossiers') 'Button' '' 'Sidebar'
        Assert-True (!(Find-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar')) 'Dossiers did not stay collapsed.'
        Click-Element $heading
        Wait-Element $script:Browser @('Parity Renamed') '' '' 'Sidebar' | Out-Null
        Click-Named $script:Browser @('Bookmarks') 'Sidebar'
        Wait-Element $script:Browser @('Text') '' '' 'Main' | Out-Null
        Reset-Browser; Quit-App
    }
} catch {
    Add-Result 'driver' 'FAIL' ($_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage)
    if ($script:App -and !$script:App.HasExited) { Save-Diagnostics 'driver' }
} finally {
    foreach ($process in $script:Processes) {
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
    }
    foreach ($name in $priorEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $priorEnvironment[$name], 'Process') }
    if (!$KeepScratch -and (Test-Path -LiteralPath $script:Scratch)) {
        $children = Get-CimInstance Win32_Process -Filter "Name = 'msedgewebview2.exe'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($script:Scratch) }
        foreach ($child in $children) {
            $process = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
            if ($process) { $null = $process.WaitForExit(5000) }
        }
        try { Remove-Item -LiteralPath $script:Scratch -Recurse -Force }
        catch { Write-Warning "Could not remove scratch '$script:Scratch': $($_.Exception.Message)" }
    } elseif ($KeepScratch) { Write-Host "SCRATCH $script:Scratch" }
}
foreach ($row in $matrixRows) {
    if ($row.Mode -eq 'Manual') { Write-Host "MANUAL $($row.Id) $($row.Steps)" }
    elseif ($script:Rows.ContainsKey($row.Id)) {
        $result = $script:Rows[$row.Id]
        Write-Host "$($result.Status) $($row.Id) [$($result.Id)]"
    } else { Add-Result $row.Id 'NOT-COVERED' 'No complete automated oracle for this matrix row; it has not passed.' }
}
$script:Results | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutputDirectory 'results.json') -Encoding UTF8
Write-Host "REPORT $OutputDirectory"
if (@($script:Results | Where-Object { $_.Status -ne 'PASS' }).Count) { exit 1 }
exit 0
