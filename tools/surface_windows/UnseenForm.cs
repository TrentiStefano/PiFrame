using System;
using System.Drawing;
using System.Windows.Forms;

// The window of an automated run: off every screen, never activated and absent from the
// taskbar and the window switcher. Popups that WebView2 opens itself do not follow these, so
// test.ps1 also keeps the whole run on a desktop of its own.
internal class UnseenForm : Form
{
    private const int NoActivate = 0x08000000;
    private const int ToolWindow = 0x80;
    private const int OffScreen = -32000;
    private readonly bool unseen;

    internal UnseenForm(bool unseen)
    {
        this.unseen = unseen;
        if (!unseen) return;
        ShowInTaskbar = false;
        Opacity = 0;
        StartPosition = FormStartPosition.Manual;
        Location = new Point(OffScreen, OffScreen);
    }

    protected override bool ShowWithoutActivation { get { return unseen; } }

    protected override CreateParams CreateParams
    {
        get
        {
            var parameters = base.CreateParams;
            if (unseen) parameters.ExStyle |= NoActivate | ToolWindow;
            return parameters;
        }
    }
}
