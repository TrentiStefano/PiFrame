using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

// The command stream from the parent. Dart, so the Flutter preview, hands its child an
// overlapped pipe, on which the console reader receives neither a line nor the end of input.
internal static class ParentInput
{
    private const int StandardInput = -10;
    private const int BufferSize = 4096;

    internal static TextReader Open()
    {
        var handle = new SafeFileHandle(GetStdHandle(StandardInput), false);
        try
        {
            return new StreamReader(new FileStream(handle, FileAccess.Read, BufferSize, true));
        }
        catch (IOException)
        {
            // An ordinary pipe, as PowerShell and Node create, refuses asynchronous access.
            return Console.In;
        }
        catch (ArgumentException)
        {
            return Console.In;
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int kind);
}
