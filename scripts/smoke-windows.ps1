# Tries a packaged Windows ZIP the way a person would, in a temporary collection: imports a document,
# answers a card, checks the saved review log, and reopens the collection.
#   powershell -STA -File scripts/smoke-windows.ps1 -Archive build\windows\Pilcrow-<version>-windows-x64.zip
param([Parameter(Mandatory)][string]$Archive)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class PilcrowSmokeDatabase {
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_open_v2(byte[] utf8, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_prepare_v2(IntPtr db, byte[] utf8, int length, out IntPtr stmt, IntPtr tail);
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_step(IntPtr stmt);
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_column_int(IntPtr stmt, int index);
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_finalize(IntPtr stmt);
    [DllImport("winsqlite3", CallingConvention = CallingConvention.Cdecl)]
    private static extern int sqlite3_close(IntPtr db);

    public static int Count(string path, string sql) {
        IntPtr db = IntPtr.Zero, stmt = IntPtr.Zero;
        try {
            Check(sqlite3_open_v2(System.Text.Encoding.UTF8.GetBytes(path + "\0"), out db, 1, IntPtr.Zero), 0);
            Check(sqlite3_prepare_v2(db, System.Text.Encoding.UTF8.GetBytes(sql + "\0"), -1, out stmt, IntPtr.Zero), 0);
            Check(sqlite3_step(stmt), 100);
            return sqlite3_column_int(stmt, 0);
        } finally {
            if (stmt != IntPtr.Zero) sqlite3_finalize(stmt);
            if (db != IntPtr.Zero) sqlite3_close(db);
        }
    }

    private static void Check(int result, int expected) {
        if (result != expected) throw new InvalidOperationException("SQLite status: " + result);
    }
}
'@

function Wait-ForButton($app, [string[]]$names) {
    $title = [Windows.Automation.OrCondition]::new([Windows.Automation.Condition[]]@(
        foreach ($name in $names) { [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $name) }
        [Windows.Automation.Condition]::FalseCondition))
    $button = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
    $condition = [Windows.Automation.AndCondition]::new($title, $button)
    $root = [Windows.Automation.AutomationElement]::RootElement
    $owner = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)
    $until = [DateTime]::UtcNow.AddSeconds(35)
    do {
        if ($app.HasExited) { throw "Pilcrow exited before '$($names -join "' or '")' appeared (exit $($app.ExitCode))." }
        foreach ($window in $root.FindAll([Windows.Automation.TreeScope]::Children, $owner)) {
            $candidate = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
            if ($candidate -and $candidate.Current.IsEnabled -and !$candidate.Current.IsOffscreen) { return $candidate }
        }
        Start-Sleep -Milliseconds 200
    } until ([DateTime]::UtcNow -ge $until)
    $shown = foreach ($window in $root.FindAll([Windows.Automation.TreeScope]::Children, $owner)) {
        $buttons = $window.FindAll([Windows.Automation.TreeScope]::Descendants, $button) | ForEach-Object { "$($_.Current.Name)$(if (!$_.Current.IsEnabled) { ' (off)' })" }
        "$($window.Current.Name): $($buttons -join ', ')"
    }
    throw "Timed out waiting for '$($names -join "' or '")' in Pilcrow. Windows: $($shown -join ' | ')"
}

function Invoke-Button($app, [string[]]$names) {
    $element = Wait-ForButton $app $names
    $element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}

# A press on the Study button right after the import can be lost while the page is still drawn again for the
# imported document (the shared BrowserPage ignores it unless canStudy holds then), so it is pressed again, as
# a person would, if no card comes up.
function Start-Study($app) {
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        Invoke-Button $app 'All', 'New', 'Review'
        $until = [DateTime]::UtcNow.AddSeconds(8)
        do {
            try { return Wait-ForButtonBriefly $app 'Flip' } catch { Start-Sleep -Milliseconds 200 }
        } until ([DateTime]::UtcNow -ge $until)
    }
    $null = Wait-ForButton $app 'Flip'
}

function Wait-ForButtonBriefly($app, [string]$name) {
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $name),
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button))
    $owner = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)
    foreach ($window in [Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children, $owner)) {
        $found = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
        if ($found -and $found.Current.IsEnabled) { return $found }
    }
    throw "No '$name' yet."
}

function Close-Browser($app) {
    $root = [Windows.Automation.AutomationElement]::RootElement
    $pidFilter = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)
    $nameFilter = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Browser')
    $browser = $root.FindFirst([Windows.Automation.TreeScope]::Children, [Windows.Automation.AndCondition]::new($pidFilter, $nameFilter))
    if (!$browser) { throw 'The Browser window could not be found.' }
    $browser.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    if (!$app.WaitForExit(5000) -or $app.ExitCode -ne 0) { throw 'Pilcrow did not close its collection cleanly.' }
}

$scratch = Join-Path ([IO.Path]::GetTempPath()) "Pilcrow smoke $([guid]::NewGuid())"
$priorData = $env:PILCROW_DATA
$p = $null
try {
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $env:PILCROW_DATA = Join-Path $scratch 'collection root'
    Expand-Archive -LiteralPath $Archive -DestinationPath (Join-Path $scratch 'app')
    $file = Join-Path $scratch 'A test document.txt'
    "A Pilcrow smoke document`n`nThe first paragraph is for today.`n`nThe second paragraph is reviewed later." | Set-Content -LiteralPath $file -Encoding utf8
    $p = Start-Process -FilePath (Join-Path $scratch 'app\Pilcrow.exe') -ArgumentList "`"$file`"" -PassThru
    # The Study button under the imported document's title is named for its choice: All, New or Review.
    Start-Study $p
    Invoke-Button $p 'Flip'
    Invoke-Button $p 'Good'
    $null = Wait-ForButton $p 'Flip'
    Close-Browser $p
    $database = Join-Path $env:PILCROW_DATA 'Pilcrow\collection.anki2'
    if ([PilcrowSmokeDatabase]::Count($database, 'select count(*) from notes') -lt 2) { throw 'The imported paragraphs did not persist.' }
    if ([PilcrowSmokeDatabase]::Count($database, 'select count(*) from revlog') -ne 1) { throw 'The review did not persist.' }
    $p = Start-Process -FilePath (Join-Path $scratch 'app\Pilcrow.exe') -PassThru
    Start-Study $p
    Close-Browser $p
    Write-Output 'Imported a document, answered a card, checked the saved review log, and reopened the collection.'
} finally {
    if ($p -and !$p.HasExited) { $p.Kill(); $p.WaitForExit() }
    $env:PILCROW_DATA = $priorData
    if (Test-Path -LiteralPath $scratch) {
        # The WebView2 browser process can still be closing its profile after Pilcrow exits.
        $children = Get-CimInstance Win32_Process -Filter "Name = 'msedgewebview2.exe'" |
            Where-Object { $_.CommandLine -and $_.CommandLine.Contains($scratch) }
        foreach ($child in $children) {
            $process = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
            if ($process) { $null = $process.WaitForExit(5000) }
        }
        try { Remove-Item -LiteralPath $scratch -Recurse -Force }
        catch [System.IO.IOException] { Write-Warning "WebView2 is still closing. Test files remain in $scratch." }
    }
}
