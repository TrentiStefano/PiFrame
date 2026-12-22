using System;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

// The job's hard limits bound what a surface can take. This watches the surface and replaces
// it with the fallback when it stops answering, fails or runs into the memory limit.
internal sealed partial class SurfaceProbe
{
    private const int SupervisePollMs = 250;
    // Well above the longest legitimate stall seen, the first WebRTC object of a renderer.
    private const int UnresponsiveLimitMs = 10000;
    // Close enough to the limit that the surface can no longer allocate anything useful.
    private const long MemoryStopBytes = ProcessGroup.MemoryLimitBytes / 10 * 9;
    private bool processFailed;

    private async Task Supervise()
    {
        var core = view.CoreWebView2;
        core.ProcessFailed += (sender, args) => processFailed = true;
        Task<string> ping = null;
        var waiting = new Stopwatch();
        while (active)
        {
            if (ping == null || ping.IsCompleted)
            {
                ping = core.ExecuteScriptAsync("0");
                waiting.Restart();
            }
            await Task.Delay(SupervisePollMs);
            if (!active) return;
            string reason = group.PeakMemoryBytes >= MemoryStopBytes ? "memory"
                : processFailed ? "process-failed"
                : !ping.IsCompleted && waiting.ElapsedMilliseconds >= UnresponsiveLimitMs ? "unresponsive"
                : null;
            if (reason == null) continue;
            Terminate();
            Console.WriteLine("reason=" + reason);
            ShowFallback();
            return;
        }
    }

    private void Terminate()
    {
        active = false;
        view.Dispose();
    }
}
