using System;
using System.IO;

// Each surface has a browser profile of its own, removed with it, or by the next helper after a crash.
internal static class Profile
{
    private const string Prefix = "piframe-surface-";

    internal static string NewPath()
    {
        return Path.Combine(Path.GetTempPath(), Prefix + Guid.NewGuid().ToString("N"));
    }

    // The owner holds this file open for as long as it lives, and Windows releases it when the
    // owner dies, however it dies.
    internal static FileStream Claim(string directory)
    {
        return new FileStream(directory + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    internal static void Sweep()
    {
        foreach (var directory in Directory.GetDirectories(Path.GetTempPath(), Prefix + "*"))
        {
            Remove(directory);
        }
        // A helper that died before creating its profile left only the claim.
        foreach (var claim in Directory.GetFiles(Path.GetTempPath(), Prefix + "*.lock"))
        {
            Remove(claim.Substring(0, claim.Length - ".lock".Length));
        }
    }

    // Removes a profile nobody owns. Anything still held open waits for the next helper.
    internal static void Remove(string directory)
    {
        try
        {
            using (Claim(directory))
            {
                if (Directory.Exists(directory)) Directory.Delete(directory, true);
            }
            File.Delete(directory + ".lock");
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }
}
