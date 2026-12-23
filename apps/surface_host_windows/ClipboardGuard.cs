using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// A script may write the clipboard after a click, and no setting of the browser forbids it. The
// visual's own copy keys do nothing, so a write by its browser is the script's: what it wrote is
// removed and the visual ends.
internal sealed class ClipboardGuard : NativeWindow, IDisposable
{
    private const int ClipboardUpdate = 0x031D;
    private static readonly IntPtr MessageOnly = new IntPtr(-3);
    private readonly ProcessGroup group;
    private readonly Action written;

    internal ClipboardGuard(ProcessGroup group, Action written)
    {
        this.group = group;
        this.written = written;
        CreateHandle(new CreateParams { Parent = MessageOnly });
        if (!AddClipboardFormatListener(Handle)) throw new Win32Exception();
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == ClipboardUpdate && WrittenByTheVisual())
        {
            if (OpenClipboard(Handle))
            {
                EmptyClipboard();
                CloseClipboard();
            }
            written();
        }
        base.WndProc(ref message);
    }

    private bool WrittenByTheVisual()
    {
        IntPtr owner = GetClipboardOwner();
        if (owner == IntPtr.Zero) return false;
        uint pid;
        GetWindowThreadProcessId(owner, out pid);
        try
        {
            using (var process = Process.GetProcessById((int)pid))
            {
                // Not this process: emptying the clipboard makes it the owner.
                return pid != Process.GetCurrentProcess().Id && group.Contains(process);
            }
        }
        catch (ArgumentException)
        {
            return false;
        }
        catch (Win32Exception)
        {
            return false;
        }
    }

    public void Dispose()
    {
        if (Handle == IntPtr.Zero) return;
        RemoveClipboardFormatListener(Handle);
        DestroyHandle();
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool RemoveClipboardFormatListener(IntPtr window);

    [DllImport("user32.dll")]
    private static extern IntPtr GetClipboardOwner();

    [DllImport("user32.dll")]
    private static extern bool OpenClipboard(IntPtr owner);

    [DllImport("user32.dll")]
    private static extern bool EmptyClipboard();

    [DllImport("user32.dll")]
    private static extern bool CloseClipboard();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
}
