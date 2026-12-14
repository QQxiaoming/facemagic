using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using FaceMagic;

internal static class Program
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateHardLinkW(string fileName, string existingFileName, IntPtr securityAttributes);

    private static void Main()
    {
        string root = Path.Combine(Path.GetTempPath(), "FaceMagic-file-identity-" + Guid.NewGuid().ToString("N"));
        string junction = Path.Combine(root, "junction");
        Directory.CreateDirectory(root);
        try
        {
            string inputDirectory = Path.Combine(root, "input");
            Directory.CreateDirectory(inputDirectory);
            string input = Path.Combine(inputDirectory, "input.png");
            string other = Path.Combine(root, "other.png");
            File.WriteAllText(input, "input");
            File.WriteAllText(other, "other");

            if (!FileIdentity.IsSameFile(input, input) || FileIdentity.IsSameFile(input, other))
                throw new Exception("File identity failed for identical or distinct files.");

            string hardLink = Path.Combine(root, "hardlink.png");
            if (!CreateHardLinkW(hardLink, input, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (!FileIdentity.IsSameFile(input, hardLink))
                throw new Exception("File identity failed for a hard link.");

            using (Process process = Process.Start(new ProcessStartInfo("cmd.exe")
            {
                UseShellExecute = false,
                ArgumentList = { "/c", "mklink", "/J", junction, inputDirectory }
            }) ?? throw new Exception("Could not start mklink."))
            {
                process.WaitForExit();
                if (process.ExitCode != 0) throw new Exception("Could not create junction.");
            }
            if (!FileIdentity.IsSameFile(input, Path.Combine(junction, "input.png")))
                throw new Exception("File identity failed for a directory junction.");

            try
            {
                FileIdentity.IsSameFile(input, Path.Combine(root, "missing.png"));
                throw new Exception("A missing file must prevent identity verification.");
            }
            catch (Win32Exception) { }
        }
        finally
        {
            if (Directory.Exists(junction)) Directory.Delete(junction);
            Directory.Delete(root, true);
        }
    }
}
