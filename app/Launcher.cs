using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

namespace SuporteKit
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            try
            {
                string baseDir = AppDomain.CurrentDomain.BaseDirectory;
                string guiScript = Path.Combine(baseDir, "app", "SuporteKit.GUI.ps1");

                if (!File.Exists(guiScript))
                {
                    MessageBox.Show(
                        "Arquivo principal da interface não encontrado:\n\n" + guiScript,
                        "SuporteKit - Erro",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error
                    );
                    return;
                }

                string extra = (args != null && args.Length > 0) ? (" " + string.Join(" ", args)) : "";
                var psi = new ProcessStartInfo
                {
                    FileName = "powershell.exe",
                    Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + guiScript + "\"" + extra,
                    WorkingDirectory = baseDir,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };

                Process.Start(psi);
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Falha ao iniciar o SuporteKit:\n\n" + ex.Message,
                    "SuporteKit - Erro",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
            }
        }
    }
}
