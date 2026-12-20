using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal static class PreviewWindow
{
    internal static void Attach(Form form, int flutterPid)
    {
        IntPtr owner = IntPtr.Zero;
        while (true)
        {
            owner = FindWindowEx(IntPtr.Zero, owner, "FLUTTER_RUNNER_WIN32_WINDOW", null);
            if (owner == IntPtr.Zero)
            {
                throw new InvalidOperationException("The Flutter preview window was not found.");
            }
            uint pid;
            GetWindowThreadProcessId(owner, out pid);
            if (pid == flutterPid) break;
        }

        IntPtr parent = FindWindowEx(owner, IntPtr.Zero, null, null);
        if (parent == IntPtr.Zero)
        {
            throw new InvalidOperationException("The Flutter preview view was not found.");
        }

        form.TopLevel = false;
        form.FormBorderStyle = FormBorderStyle.None;
        form.ShowInTaskbar = false;
        form.SetBounds(0, 0, 1, 1);
        SetParent(form.Handle, parent);
        if (GetParent(form.Handle) != parent)
        {
            throw new InvalidOperationException("WebView2 could not attach to the Flutter preview view.");
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string name);

    [DllImport("user32.dll")]
    private static extern IntPtr SetParent(IntPtr child, IntPtr parent);

    [DllImport("user32.dll")]
    private static extern IntPtr GetParent(IntPtr child);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
}
