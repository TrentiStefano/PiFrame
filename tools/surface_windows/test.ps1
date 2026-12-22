param([switch]$OnPrivateDesktop)
$ErrorActionPreference = 'Stop'

# The whole run happens on a desktop of its own that is never switched to, so no probe window,
# popup or console can appear on screen or take the focus from whoever is at the machine.
# Every process started from here inherits that desktop.
if (-not $OnPrivateDesktop) {
    Add-Type @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class PrivateDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct Startup {
        public int Size; public string Reserved, Desktop, Title;
        public int X, Y, Width, Height, Columns, Rows, Fill, Flags;
        public short Show, Extra; public IntPtr ExtraData, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Started { public IntPtr Process, Thread; public int Id, ThreadId; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode, int flags, uint access, IntPtr security);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateProcess(string application, string commandLine, IntPtr process, IntPtr thread,
        bool inherit, uint flags, IntPtr environment, string directory, ref Startup startup, out Started started);
    [DllImport("kernel32.dll")] private static extern IntPtr GetStdHandle(int kind);
    [DllImport("kernel32.dll")] private static extern bool SetHandleInformation(IntPtr handle, int mask, int flags);
    [DllImport("kernel32.dll")] private static extern int WaitForSingleObject(IntPtr handle, int milliseconds);
    [DllImport("kernel32.dll")] private static extern bool TerminateProcess(IntPtr process, int code);
    [DllImport("kernel32.dll")] private static extern bool GetExitCodeProcess(IntPtr process, out int code);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);

    public static int Run(string commandLine, int limitMs) {
        const uint AllAccess = 0x10000000;
        const int UseStandardHandles = 0x100, Inherit = 1;
        string name = "PiFrameProbes-" + Guid.NewGuid().ToString("N");
        IntPtr desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0, AllAccess, IntPtr.Zero);
        if (desktop == IntPtr.Zero) throw new Win32Exception();
        try {
            var startup = new Startup { Desktop = name, Flags = UseStandardHandles,
                Input = GetStdHandle(-10), Output = GetStdHandle(-11), Error = GetStdHandle(-12) };
            startup.Size = Marshal.SizeOf(startup);
            foreach (var handle in new[] { startup.Input, startup.Output, startup.Error })
                SetHandleInformation(handle, Inherit, Inherit);
            Started started;
            if (!CreateProcess(null, commandLine, IntPtr.Zero, IntPtr.Zero, true, 0, IntPtr.Zero, null,
                    ref startup, out started)) throw new Win32Exception();
            int code;
            if (WaitForSingleObject(started.Process, limitMs) != 0) TerminateProcess(started.Process, 1);
            WaitForSingleObject(started.Process, limitMs);
            GetExitCodeProcess(started.Process, out code);
            CloseHandle(started.Thread);
            CloseHandle(started.Process);
            return code;
        }
        finally { CloseDesktop(desktop); }
    }
}
'@
    $shell = (Get-Process -Id $PID).Path
    exit [PrivateDesktop]::Run(
        "`"$shell`" -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -OnPrivateDesktop", 600000)
}

& "$PSScriptRoot/build.ps1"
$probe = Join-Path $PSScriptRoot 'bin/SurfaceProbe.exe'
$result = & $probe --verify-control
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'value=7 backlog=13') {
    throw 'The WebView2 control did not report the expected simulation value.'
}
if ($result -notcontains 'theme=light') {
    throw 'The WebView2 control did not apply the supplied theme.'
}
$result = & $probe --verify-boundaries
$result
if ($LASTEXITCODE -ne 0) { throw 'The Windows isolation probe failed.' }
foreach ($expected in @('file=blocked', 'network=blocked', 'navigation=blocked', 'cross-instance=blocked', 'bridge=validated')) {
    if ($result -notcontains $expected) { throw "Missing boundary result $expected." }
}
$result = & $probe --verify-termination
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'renderer=terminated' -or $result -notcontains 'status=fallback') {
    throw 'The renderer did not terminate with a readable fallback.'
}
# Arbitrary scripts against private loopback listeners. 'open' is the positive control: a path
# that no listener saw there proves nothing when it is silent elsewhere.
$egress = @{}
# Another local program on the old fixed proxy port must receive nothing from a surface.
$squatter = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 9)
$squatter.Start()
foreach ($layers in 'open', 'document', 'network', 'full') {
    $result = & $probe --verify-egress $layers
    $result
    if ($LASTEXITCODE -ne 0) { throw "The $layers egress probe failed." }
    foreach ($expected in 'file', 'scheme') {
        if ($layers -in 'document', 'full' -and
            $result -notcontains "$expected.$layers=$(@{ file = 'blocked'; scheme = 'canceled frame,top' }[$expected])") {
            throw "The $layers layer did not stop the $expected probe."
        }
    }
    foreach ($line in $result -match "^egress\.$layers\.") {
        $null = $line -match "^egress\.$layers\.(.+)=(reached|blocked)$"
        $egress["$layers $($Matches[1])"] = $Matches[2]
    }
}
$squatted = $squatter.Pending()
$squatter.Stop()
if ($squatted) { throw 'Another local program could act as the surface proxy.' }
$paths = 'fetch', 'fetch-no-cors', 'xhr', 'websocket', 'eventsource', 'beacon', 'image', 'stylesheet',
    'script', 'preconnect', 'prefetch', 'ping', 'worker', 'shared-worker', 'service-worker',
    'blank-frame-fetch', 'iframe', 'popup', 'popup-anchor', 'download', 'form-post', 'form-blank',
    'navigation', 'webrtc-stun', 'webrtc-turn', 'webrtc-peer', 'webtransport'
foreach ($path in $paths) {
    # The proxy and WebRTC policy alone must hold, so that a lifted document policy opens nothing.
    foreach ($layers in 'network', 'full') {
        if ($egress["$layers $path"] -ne 'blocked') { throw "The $layers layer did not block $path." }
    }
    # No control exists for a service worker: its script cannot be served from the synthetic origin.
    if ($path -ne 'service-worker' -and $egress["open $path"] -ne 'reached') {
        throw "The control run did not reach the $path listener, so the probe proves nothing."
    }
}

$result = & $probe --verify-names
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'dns.lookups=0') { throw 'The browser looked up a name.' }

# Runaway work under the job limits. Every script also stops by itself well below a harmful size.
$result = & $probe --verify-budget memory
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'reason=memory' -or $result -notcontains 'status=fallback' -or
    $result -notcontains 'host=responsive' -or $result -notcontains 'job.within-limit=true') {
    throw 'Runaway allocation was not contained.'
}
$result = & $probe --verify-budget cap
$result
if ($LASTEXITCODE -ne 0 -or $result -match '^allocation=(allocated|null)$' -or
    $result -notcontains 'job.within-limit=true' -or $result -notcontains 'host=responsive') {
    throw 'The job memory limit did not hold by itself.'
}
$result = & $probe --verify-budget script
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'reason=unresponsive' -or $result -notcontains 'status=fallback' -or
    $result -notcontains 'host=responsive') {
    throw 'A runaway script was not terminated.'
}
$result = & $probe --verify-budget cpu
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'job.cpu=capped' -or $result -notcontains 'host=responsive') {
    throw 'Parallel busy work exceeded the processor budget.'
}

# A killed helper cannot remove its profile. The next helper does, and leaves a live one alone.
function Start-HeldSurface {
    $start = [System.Diagnostics.ProcessStartInfo]::new($probe, '--hold')
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $held = [System.Diagnostics.Process]::Start($start)
    $deadline = [datetime]::UtcNow.AddSeconds(20)
    while ($true) {
        $read = $held.StandardOutput.ReadLineAsync()
        if (-not $read.Wait($deadline - [datetime]::UtcNow)) { $held.Kill(); throw 'The held surface did not start.' }
        if ($read.Result -match '^profile=(.+)$') { $directory = $Matches[1] }
        if ($read.Result -eq 'status=ready') { return @{ Process = $held; Profile = $directory } }
    }
}
# A helper can also die between claiming a profile and creating it, which leaves only the claim.
$orphan = Join-Path ([System.IO.Path]::GetTempPath()) "piframe-surface-$([guid]::NewGuid().ToString('N')).lock"
$null = New-Item -ItemType File $orphan
$live = Start-HeldSurface
$interrupted = Start-HeldSurface
try {
    $interrupted.Process.Kill()
    $interrupted.Process.WaitForExit()
    if (-not (Test-Path -LiteralPath $interrupted.Profile)) { throw 'The interrupted helper left no profile to recover.' }
    # The job ends the browser with the helper, which takes a moment to release its files.
    $deadline = [datetime]::UtcNow.AddSeconds(10)
    do { $null = & $probe --verify-control } while ((Test-Path -LiteralPath $interrupted.Profile) -and [datetime]::UtcNow -lt $deadline)
    if (Test-Path -LiteralPath $interrupted.Profile) { throw 'The leftover profile was not removed.' }
    if (-not (Test-Path -LiteralPath $live.Profile)) { throw 'A running surface lost its profile.' }
    if (Test-Path -LiteralPath $orphan) { throw 'An orphaned profile claim was not removed.' }
    'profile=recovered'
}
finally {
    $live.Process.StandardInput.Close()
    if (-not $live.Process.WaitForExit(10000)) { $live.Process.Kill() }
}
if (Test-Path -LiteralPath $live.Profile) { throw 'An orderly exit left its profile.' }

$result = dart "$PSScriptRoot/pipe_probe.dart" $probe
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'pipe=delivered') { throw 'A Dart parent cannot command the surface.' }

$result = & $probe --disabled
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'status=fallback' -or $result -match 'runtime=') {
    throw 'The disabled path did not present a fallback with execution disabled.'
}
