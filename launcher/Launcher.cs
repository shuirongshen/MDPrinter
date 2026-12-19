using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

namespace MdToPdfLauncher
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            string appDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            string guiScript = Path.Combine(appDir, "gui.ps1");

            if (!File.Exists(guiScript))
            {
                MessageBox.Show(
                    "未找到 gui.ps1，请确认整个压缩包已完整解压后再双击运行。",
                    "MD转PDF",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return;
            }

            string extraArgs = "";
            if (args != null && args.Length > 0)
            {
                var sb = new System.Text.StringBuilder();
                foreach (string a in args)
                {
                    if (sb.Length > 0) sb.Append(" ");
                    sb.Append('"').Append(a.Replace("\"", "\\\"")).Append('"');
                }
                extraArgs = " -Paths " + sb.ToString();
            }

            string psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + guiScript + "\"" + extraArgs;

            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe"),
                    Arguments = psArgs,
                    WorkingDirectory = appDir,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };
                if (!File.Exists(psi.FileName))
                {
                    psi.FileName = "powershell.exe";
                }
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "启动失败：" + ex.Message,
                    "MD转PDF",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
            }
        }
    }
}
