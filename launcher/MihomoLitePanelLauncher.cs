using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

internal static class MihomoLitePanelLauncher
{
    [STAThread]
    private static int Main()
    {
        string root = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(root, "src", "MihomoLitePanel.ps1");
        try
        {
            if (!File.Exists(script)) throw new FileNotFoundException("找不到 src\\MihomoLitePanel.ps1。");
            var start = new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                Arguments = "-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File \"" + script + "\"",
                WorkingDirectory = root,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (Process child = Process.Start(start))
            {
                if (child == null) throw new InvalidOperationException("无法启动轻羽代理控制台。");
            }
            return 0;
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, "轻羽代理控制台", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
