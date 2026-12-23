using System;
using System.Drawing;
using System.Windows.Forms;

// The window of a surface outside an app: off every screen, never activated and absent from the
// taskbar and the window switcher.
internal class UnseenForm : Form
{
    private const int NoActivate = 0x08000000;
    private const int ToolWindow = 0x80;
    private const int OffScreen = -32000;

    internal UnseenForm(Size size)
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        Opacity = 0;
        StartPosition = FormStartPosition.Manual;
        Location = new Point(OffScreen, OffScreen);
        ClientSize = size;
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams
    {
        get
        {
            var parameters = base.CreateParams;
            parameters.ExStyle |= NoActivate | ToolWindow;
            return parameters;
        }
    }
}
