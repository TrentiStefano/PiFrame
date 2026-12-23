using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

internal sealed class ProcessGroup
{
    private const int ExtendedLimitInformation = 9;
    private const int BasicAccountingInformation = 1;
    private const int CpuRateInformation = 15;
    private const uint KillOnJobClose = 0x2000;
    private const uint JobMemory = 0x200;
    private const uint CpuRateHardCap = 0x1 | 0x4;
    // Committed memory of the helper and every WebView2 process together.
    internal const long MemoryLimitBytes = 512L * 1024 * 1024;
    // At most two logical processors' worth of time, and never more than half of a small machine.
    private const int ProcessorBudget = 2;
    private const int WholeMachineRate = 10000;
    internal static readonly int CpuRate =
        Math.Min(WholeMachineRate / 2, WholeMachineRate * ProcessorBudget / Environment.ProcessorCount);
    private readonly SafeFileHandle handle;

    internal readonly bool Budgeted;

    private ProcessGroup(SafeFileHandle handle, bool budgeted)
    {
        this.handle = handle;
        Budgeted = budgeted;
    }

    // The probes and the self-test hold many surfaces in one helper, so they alone run without the budgets.
    internal static ProcessGroup AttachCurrentProcess(bool budgeted)
    {
        var handle = CreateJobObject(IntPtr.Zero, null);
        if (handle.IsInvalid) throw new Win32Exception();
        try
        {
            var info = new ExtendedLimits();
            info.Basic.LimitFlags = budgeted ? KillOnJobClose | JobMemory : KillOnJobClose;
            info.JobMemoryLimit = new UIntPtr((ulong)MemoryLimitBytes);
            var cpu = new CpuRateControl { ControlFlags = CpuRateHardCap, CpuRate = (uint)CpuRate };
            using (var current = Process.GetCurrentProcess())
            {
                if (!SetInformationJobObject(handle, ExtendedLimitInformation, ref info,
                        Marshal.SizeOf(typeof(ExtendedLimits))) ||
                    budgeted && !SetInformationJobObject(handle, CpuRateInformation, ref cpu,
                        Marshal.SizeOf(typeof(CpuRateControl))) ||
                    !AssignProcessToJobObject(handle, current.Handle))
                {
                    throw new Win32Exception();
                }
            }
            // Keep the handle alive until this helper exits. A forced exit closes the
            // handle in the kernel and terminates any remaining child processes.
            return new ProcessGroup(handle, budgeted);
        }
        catch
        {
            handle.Dispose();
            throw;
        }
    }

    internal bool Contains(Process process)
    {
        bool contained;
        return IsProcessInJob(process.Handle, handle, out contained) && contained;
    }

    internal long PeakMemoryBytes
    {
        get
        {
            var info = new ExtendedLimits();
            if (!QueryInformationJobObject(handle, ExtendedLimitInformation, ref info,
                    Marshal.SizeOf(typeof(ExtendedLimits)), IntPtr.Zero)) throw new Win32Exception();
            return (long)info.PeakJobMemoryUsed.ToUInt64();
        }
    }

    // User and kernel time of every process that was ever in the job.
    internal TimeSpan ProcessorTime
    {
        get
        {
            var info = new Accounting();
            if (!QueryInformationJobObject(handle, BasicAccountingInformation, ref info,
                    Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw new Win32Exception();
            return TimeSpan.FromTicks(info.TotalUserTime + info.TotalKernelTime);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CpuRateControl
    {
        internal uint ControlFlags;
        internal uint CpuRate;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Accounting
    {
        internal long TotalUserTime;
        internal long TotalKernelTime;
        internal long ThisPeriodTotalUserTime;
        internal long ThisPeriodTotalKernelTime;
        internal uint TotalPageFaultCount;
        internal uint TotalProcesses;
        internal uint ActiveProcesses;
        internal uint TotalTerminatedProcesses;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BasicLimits
    {
        internal long PerProcessUserTimeLimit;
        internal long PerJobUserTimeLimit;
        internal uint LimitFlags;
        internal UIntPtr MinimumWorkingSetSize;
        internal UIntPtr MaximumWorkingSetSize;
        internal uint ActiveProcessLimit;
        internal UIntPtr Affinity;
        internal uint PriorityClass;
        internal uint SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IoCounters
    {
        internal ulong ReadOperationCount;
        internal ulong WriteOperationCount;
        internal ulong OtherOperationCount;
        internal ulong ReadTransferCount;
        internal ulong WriteTransferCount;
        internal ulong OtherTransferCount;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimits
    {
        internal BasicLimits Basic;
        internal IoCounters Io;
        internal UIntPtr ProcessMemoryLimit;
        internal UIntPtr JobMemoryLimit;
        internal UIntPtr PeakProcessMemoryUsed;
        internal UIntPtr PeakJobMemoryUsed;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateJobObject(IntPtr attributes, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int informationClass,
        ref ExtendedLimits information, int informationLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int informationClass,
        ref CpuRateControl information, int informationLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool QueryInformationJobObject(SafeFileHandle job, int informationClass,
        ref ExtendedLimits information, int informationLength, IntPtr returnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool QueryInformationJobObject(SafeFileHandle job, int informationClass,
        ref Accounting information, int informationLength, IntPtr returnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool IsProcessInJob(IntPtr process, SafeFileHandle job, out bool contained);

}
