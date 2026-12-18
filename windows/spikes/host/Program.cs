using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

// Spike host. Usage:
//   Host dll          — call PilcrowCore.dll through LibraryImport
//   Host dll-script   — only the script-load op (may crash; that is data)
//   Host helper <exe> — same contract over stdin/stdout to PilcrowCore.exe
// Prints one JSON line per op; exit code 0 only if every op replied ok.

var mode = args.Length > 0 ? args[0] : "dll";
var failures = 0;

void Report(string op, string replyJson)
{
    Console.WriteLine($"{op}: {replyJson}");
    try
    {
        using var doc = JsonDocument.Parse(replyJson);
        if (!doc.RootElement.GetProperty("ok").GetBoolean()) failures++;
    }
    catch
    {
        failures++;
    }
}

string TempCollection(string name) =>
    Path.Combine(Path.GetTempPath(), $"pilcrow-spike-{name}-{Guid.NewGuid():N}", "collection.anki2");

(string Small, string Large) TempImages()
{
    var dir = Directory.CreateDirectory(
        Path.Combine(Path.GetTempPath(), $"pilcrow-spike-images-{Guid.NewGuid():N}")).FullName;
    var small = Path.Combine(dir, "small.png");
    var large = Path.Combine(dir, "large.png");
    File.WriteAllBytes(small, new byte[100]);
    File.WriteAllBytes(large, new byte[5000]);
    return (small, large);
}

string Json(object value) => JsonSerializer.Serialize(value);

if (mode is "dll" or "dll-script")
{
    string Call(object request)
    {
        var bytes = Encoding.UTF8.GetBytes(Json(request));
        var code = Native.pilcrow_spike_call(bytes, bytes.Length, out var reply, out var replyLength);
        if (code != 0) return $"{{\"ok\":false,\"error\":\"façade returned {code}\"}}";
        try
        {
            return Marshal.PtrToStringUTF8(reply, replyLength) ?? "{\"ok\":false}";
        }
        finally
        {
            Native.pilcrow_spike_free(reply, replyLength);
        }
    }

    if (mode == "dll-script")
    {
        Report("script-load", Call(new { v = 1, op = "script-load" }));
    }
    else
    {
        // Façade calls run on the thread pool, as the WinUI app would.
        async Task<string> CallAsync(object request) => await Task.Run(() => Call(request));

        Report("echo", await CallAsync(new { v = 1, op = "echo", value = "héllo 日本語" }));
        Report("bundle", await CallAsync(new { v = 1, op = "bundle" }));
        Report("open-collection", await CallAsync(new { v = 1, op = "open-collection", path = TempCollection("dll") }));
        var (small, large) = TempImages();
        Report("largest-image", await CallAsync(new { v = 1, op = "largest-image", paths = new[] { small, large } }));
        Report("mainactor-probe", await CallAsync(new { v = 1, op = "mainactor-probe" }));
    }
}
else if (mode == "helper")
{
    var exe = args.Length > 1 ? args[1] : "PilcrowCore.exe";
    using var process = new Process
    {
        StartInfo = new ProcessStartInfo
        {
            FileName = exe,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            UseShellExecute = false,
        },
    };
    process.Start();

    async Task<string> Call(object request)
    {
        await process.StandardInput.WriteLineAsync(Json(request));
        await process.StandardInput.FlushAsync();
        var line = await process.StandardOutput.ReadLineAsync()
            .WaitAsync(TimeSpan.FromSeconds(60));
        return line ?? "{\"ok\":false,\"error\":\"helper closed stdout\"}";
    }

    Report("echo", await Call(new { v = 1, op = "echo", value = "héllo 日本語" }));
    Report("bundle", await Call(new { v = 1, op = "bundle" }));
    Report("script-load", await Call(new { v = 1, op = "script-load" }));
    Report("open-collection", await Call(new { v = 1, op = "open-collection", path = TempCollection("helper") }));
    var (small, large) = TempImages();
    Report("largest-image", await Call(new { v = 1, op = "largest-image", paths = new[] { small, large } }));
    Report("mainactor-probe", await Call(new { v = 1, op = "mainactor-probe" }));
    Report("shutdown", await Call(new { v = 1, op = "shutdown" }));
    var exited = process.WaitForExit(10000);
    Console.WriteLine($"helper exited: {exited} code={(exited ? process.ExitCode : -1)}");
    if (!exited) { process.Kill(); failures++; }
}
else
{
    Console.Error.WriteLine($"unknown mode {mode}");
    return 2;
}

Console.WriteLine(failures == 0 ? "SPIKE HOST: all ops ok" : $"SPIKE HOST: {failures} failure(s)");
return failures == 0 ? 0 : 1;

internal static partial class Native
{
    [LibraryImport("PilcrowCore")]
    internal static partial int pilcrow_spike_call(
        byte[] request, int requestLength, out IntPtr reply, out int replyLength);

    [LibraryImport("PilcrowCore")]
    internal static partial void pilcrow_spike_free(IntPtr reply, int replyLength);
}
