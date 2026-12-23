using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// The surface's window as a child of the Flutter view of the app that started this helper. It is
// "hidden" by moving it outside the view, so that the page stays rendered for a still image.
internal sealed class ParentWindow : Form
{
    private const int Parked = -32000;
    internal IntPtr View;

    internal static ParentWindow Attach(int flutterPid)
    {
        IntPtr owner = IntPtr.Zero;
        while (true)
        {
            owner = FindWindowEx(IntPtr.Zero, owner, "FLUTTER_RUNNER_WIN32_WINDOW", null);
            if (owner == IntPtr.Zero) throw new InvalidOperationException("The PiFrame window was not found.");
            uint pid;
            GetWindowThreadProcessId(owner, out pid);
            if (pid == flutterPid) break;
        }
        IntPtr view = FindWindowEx(owner, IntPtr.Zero, "FLUTTERVIEW", null);
        if (view == IntPtr.Zero) throw new InvalidOperationException("The PiFrame view was not found.");

        var form = new ParentWindow { View = view };
        form.TopLevel = false;
        form.FormBorderStyle = FormBorderStyle.None;
        form.ShowInTaskbar = false;
        form.StartPosition = FormStartPosition.Manual;
        form.SetBounds(Parked, Parked, 1, 1);
        SetParent(form.Handle, view);
        if (GetParent(form.Handle) != view)
        {
            form.Dispose();
            throw new InvalidOperationException("The visual could not attach to the PiFrame view.");
        }
        return form;
    }

    // Physical pixels of the view's client area.
    internal void Place(Rectangle bounds)
    {
        SetWindowPos(Handle, IntPtr.Zero, bounds.X, bounds.Y, bounds.Width, bounds.Height, NoActivate);
        Size = bounds.Size;
    }

    internal void Park()
    {
        SetWindowPos(Handle, IntPtr.Zero, Parked, Parked, Width, Height, NoActivate);
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    // SWP_NOACTIVATE, on top of the view's other children.
    private const uint NoActivate = 0x10;

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string name);

    [DllImport("user32.dll")]
    private static extern IntPtr SetParent(IntPtr child, IntPtr parent);

    [DllImport("user32.dll")]
    private static extern IntPtr GetParent(IntPtr child);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
}
