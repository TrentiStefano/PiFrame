using System;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows.Forms;

// Runaway work against the job limits and the supervisor.
internal sealed partial class SurfaceProbe
{
    private const int HeartbeatMs = 100;
    // A host that misses heartbeats for longer than this is not responsive.
    private const int HeartbeatLimitMs = 2000;
    private const int BudgetDeadlineMs = 30000;
    private const int CpuWarmupMs = 1000;
    private const int CpuSampleMs = 3000;
    // The scripts stop by themselves here, so a missing limit cannot exhaust the machine.
    private const int AllocationMiB = 768;
    private const int AllocationStepMiB = 16;
    private const int BusyWorkers = 6;
    private const int BusyWorkerMs = 8000;

    private async Task VerifyBudget(string kind)
    {
        var clock = Stopwatch.StartNew();
        long beat = 0, longestGap = 0;
        using (var heartbeat = new Timer { Interval = HeartbeatMs })
        {
            heartbeat.Tick += (sender, args) =>
            {
                longestGap = Math.Max(longestGap, clock.ElapsedMilliseconds - beat);
                beat = clock.ElapsedMilliseconds;
            };
            heartbeat.Start();
            if (kind == "cpu") await VerifyProcessorCap();
            else if (kind == "cap") await VerifyHardCap();
            else
            {
                var supervisor = Supervise();
                // Not awaited: the call never returns once the surface is terminated.
                var runaway = view.CoreWebView2.ExecuteScriptAsync(kind == "memory"
                    ? "const hold = []; const take = () => { if (hold.length * " + AllocationStepMiB + " >= " + AllocationMiB + ") return;" +
                      "hold.push(new Uint8Array(" + AllocationStepMiB + " << 20).fill(1)); setTimeout(take, 20); }; take();"
                    : "const end = Date.now() + " + BudgetDeadlineMs + "; while (Date.now() < end) {}");
                await Within(supervisor, BudgetDeadlineMs);
                if (!await Task.Run(() => browser.WaitForExit(ProbeTimeoutMs)))
                {
                    throw new InvalidOperationException("WebView2's browser process survived the supervisor.");
                }
            }
            longestGap = Math.Max(longestGap, clock.ElapsedMilliseconds - beat);
        }
        Console.WriteLine("job.peak_mb=" + group.PeakMemoryBytes / (1024 * 1024));
        // Windows counts the refused request in the peak, so allow one allocation above the limit.
        Console.WriteLine("job.within-limit=" +
            (group.PeakMemoryBytes <= ProcessGroup.MemoryLimitBytes + AllocationStepMiB * 1024 * 1024
                ? "true" : "false"));
        Console.WriteLine("host.longest_gap_ms=" + longestGap);
        Console.WriteLine("host=" + (longestGap < HeartbeatLimitMs ? "responsive" : "stalled"));
    }

    // The kernel limit on its own, with no supervisor: a tight loop asks for more than the job may hold.
    private async Task VerifyHardCap()
    {
        var core = view.CoreWebView2;
        var failed = new TaskCompletionSource<string>();
        core.ProcessFailed += (sender, args) => failed.TrySetResult("\"process-failed\"");
        var allocation = core.ExecuteScriptAsync("const hold = []; try { while (hold.length < " +
            AllocationMiB / AllocationStepMiB + ") hold.push(new Uint8Array(" + AllocationStepMiB +
            " << 20).fill(1)); 'allocated' } catch (e) { 'refused' }");
        var outcome = await Within(Task.WhenAny(allocation, failed.Task), BudgetDeadlineMs);
        Console.WriteLine("allocation=" + (await outcome).Trim('"'));
    }

    // Workers need the document policy off: it forbids them, and one thread alone stays below the cap.
    private async Task VerifyProcessorCap()
    {
        await Execute("const source = 'const end = Date.now() + " + BusyWorkerMs + "; while (Date.now() < end) {}';" +
            "for (let i = 0; i < " + BusyWorkers + "; i++)" +
            "new Worker(URL.createObjectURL(new Blob([source], {type: 'text/javascript'})));");
        await Task.Delay(CpuWarmupMs);
        var before = group.ProcessorTime;
        var sample = Stopwatch.StartNew();
        await Task.Delay(CpuSampleMs);
        double processors = (group.ProcessorTime - before).TotalMilliseconds / sample.Elapsed.TotalMilliseconds;
        double cap = ProcessGroup.CpuRate * Environment.ProcessorCount / 10000.0;
        Console.WriteLine("job.cpu_processors=" + processors.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture) +
            " cap=" + cap.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture));
        // Accounting is sampled, so allow a quarter above the cap; six workers would take six processors.
        Console.WriteLine("job.cpu=" + (processors <= cap * 1.25 && processors >= cap * 0.5 ? "capped" : "not-capped"));
    }
}
