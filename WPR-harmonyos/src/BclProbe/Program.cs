using System;
using System.IO;
using System.IO.Compression;
using System.Xml;

namespace BclProbe
{
    public static class Program
    {
        public static int Run()
        {
            string dir = "/work/bclprobe";
            try
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
                Directory.CreateDirectory(dir);
                string file = Path.Combine(dir, "a.txt");
                File.WriteAllText(file, "hello-file-io");
                if (!File.Exists(file)) return 11;
                if (File.ReadAllText(file) != "hello-file-io") return 12;

                string zipPath = Path.Combine(dir, "t.zip");
                using (var z = ZipFile.Open(zipPath, ZipArchiveMode.Create))
                {
                    var e = z.CreateEntry("inner/b.txt");
                    using (var w = new StreamWriter(e.Open())) w.Write("zipped");
                }
                using (var z = ZipFile.OpenRead(zipPath))
                {
                    var e = z.GetEntry("inner/b.txt");
                    if (e == null) return 13;
                    using (var r = new StreamReader(e.Open()))
                        if (r.ReadToEnd() != "zipped") return 14;
                }

                var x = new XmlDocument();
                x.LoadXml("<a><b>7</b></a>");
                if (x.SelectSingleNode("//b")!.InnerText != "7") return 15;

                var now = DateTime.UtcNow;
                var sw = System.Diagnostics.Stopwatch.StartNew();
                int rnd = new Random(123).Next();
                if (now.Year < 2020) return 16;
                if (sw.ElapsedMilliseconds > 60000) return 17;
                if (rnd == 0) return 18;

                string[] files = Directory.GetFiles(dir);
                if (files.Length < 2) return 19;

                return 100;
            }
            catch (Exception ex)
            {
                try { File.WriteAllText("/work/bclprobe_error.txt", ex.ToString()); } catch { }
                return 20;
            }
        }
    }
}
