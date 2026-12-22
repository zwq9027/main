using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Xml;
using Newtonsoft.Json;
using WPR.Common;
using WPR.Models;

namespace WPR
{
    public sealed class WprHarmonyAppInfo
    {
        public string ProductId { get; set; } = "";
        public string Assembly { get; set; } = "";
        public string EntryPoint { get; set; } = "";
        public string Name { get; set; } = "";
        public string Author { get; set; } = "";
        public string Publisher { get; set; } = "";
        public string Version { get; set; } = "";
        public string Description { get; set; } = "";
        public string IconPath { get; set; } = "";
    }

    // HarmonyOS host entry points for WPR.Core. This deliberately avoids EF/SQLite:
    // the HAP extracts the XAP with the platform zlib (no MonoPosixHelper needed),
    // then this class copies the extracted tree into AppData, patches its managed
    // assemblies with WPR's ApplicationPatcher and launches it with
    // ApplicationLaunch.Start.
    public static class WprHarmonyHost
    {
        private const string AppInfoFileName = "last_app.json";
        private const string HostLogFileName = "wpr_host.log";

        private static string? _dataDir;
        private static string? _logPath;

        private static void Log(string message)
        {
            try
            {
                if (!string.IsNullOrEmpty(_logPath))
                {
                    File.AppendAllText(_logPath!, message + "\n");
                }
            }
            catch
            {
                // Logging must never break launching.
            }
        }

        private static void InitPaths()
        {
            _dataDir = Environment.GetEnvironmentVariable("WPR_DATA_DIR");
            _logPath = Environment.GetEnvironmentVariable("WPR_LOG_FILE");
            if (string.IsNullOrEmpty(_dataDir))
            {
                _dataDir = Path.Combine(Path.GetTempPath(), "wpr-harmony");
            }
            if (string.IsNullOrEmpty(_logPath))
            {
                _logPath = Path.Combine(_dataDir!, HostLogFileName);
            }
            try
            {
                Directory.CreateDirectory(_dataDir!);
            }
            catch
            {
            }
        }

        public static int SelfTest()
        {
            try
            {
                InitPaths();
                string probeFile = Path.Combine(_dataDir!, "wpr_selftest.txt");
                string payload = "selftest-" + Environment.TickCount.ToString();
                File.WriteAllText(probeFile, payload);
                if (!File.Exists(probeFile))
                {
                    Log("SELFTEST FAILED: File.Exists returned false");
                    return 11;
                }
                string readBack = File.ReadAllText(probeFile);
                if (readBack != payload)
                {
                    Log("SELFTEST FAILED: read back mismatch");
                    return 12;
                }
                Log("SELFTEST OK " + payload);
                return 0;
            }
            catch (Exception ex)
            {
                Log("SELFTEST EXCEPTION " + ex);
                return 13;
            }
        }

        private static bool ReadAppInfo(string dir, out WprHarmonyAppInfo info, out string error)
        {
            info = new WprHarmonyAppInfo();
            error = "";

            string wmPath = Path.Combine(dir, "WMAppManifest.xml");
            string appPath = Path.Combine(dir, "AppManifest.xaml");
            if (!File.Exists(wmPath))
            {
                error = "WMAppManifest.xml is missing";
                return false;
            }
            if (!File.Exists(appPath))
            {
                error = "AppManifest.xaml is missing";
                return false;
            }

            XmlDocument wm = new XmlDocument();
            wm.Load(wmPath);
            XmlElement? appNode = wm.SelectSingleNode("//App") as XmlElement;
            if (appNode == null)
            {
                error = "WMAppManifest.xml has no App node";
                return false;
            }

            string title = appNode.GetAttribute("Title");
            string runtimeType = appNode.GetAttribute("RuntimeType");
            string version = appNode.GetAttribute("Version");
            string productId = appNode.GetAttribute("ProductID");
            if (string.IsNullOrEmpty(title) || string.IsNullOrEmpty(runtimeType) ||
                string.IsNullOrEmpty(version) || string.IsNullOrEmpty(productId))
            {
                error = "WMAppManifest.xml is missing required App attributes";
                return false;
            }

            productId = productId.Trim('{', '}');
            ApplicationType parsedType;
            if (!Enum.TryParse<ApplicationType>(runtimeType, true, out parsedType) ||
                parsedType != ApplicationType.XNA)
            {
                error = "unsupported RuntimeType: " + runtimeType;
                return false;
            }

            XmlDocument appManifest = new XmlDocument();
            appManifest.Load(appPath);
            XmlElement? deployment = appManifest.DocumentElement;
            if (deployment == null)
            {
                error = "AppManifest.xaml has no root element";
                return false;
            }

            string entryAssembly = deployment.GetAttribute("EntryPointAssembly");
            string entryType = deployment.GetAttribute("EntryPointType");
            if (string.IsNullOrEmpty(entryAssembly) || string.IsNullOrEmpty(entryType))
            {
                error = "AppManifest.xaml is missing EntryPointAssembly/EntryPointType";
                return false;
            }

            XmlNamespaceManager nsmgr = new XmlNamespaceManager(appManifest.NameTable);
            nsmgr.AddNamespace("a", "http://schemas.microsoft.com/client/2007/deployment");
            XmlNodeList? parts = appManifest.SelectNodes("//a:Deployment.Parts//a:AssemblyPart", nsmgr);
            if (parts == null)
            {
                error = "AppManifest.xaml has no Deployment.Parts";
                return false;
            }

            string entrySource = "";
            string wanted = Path.GetFileNameWithoutExtension(entryAssembly);
            foreach (XmlNode node in parts)
            {
                XmlElement? part = node as XmlElement;
                if (part == null)
                {
                    continue;
                }
                string partName = "";
                string partSource = "";
                foreach (XmlAttribute attribute in part.Attributes)
                {
                    if (attribute.LocalName == "Name")
                    {
                        partName = attribute.Value;
                    }
                    else if (attribute.LocalName == "Source")
                    {
                        partSource = attribute.Value;
                    }
                }
                if (string.IsNullOrEmpty(partSource))
                {
                    continue;
                }
                if (partName == entryAssembly ||
                    Path.GetFileNameWithoutExtension(partName) == wanted)
                {
                    entrySource = partSource;
                    break;
                }
            }
            if (string.IsNullOrEmpty(entrySource))
            {
                error = "entry assembly part not found: " + entryAssembly;
                return false;
            }

            string iconPath = "";
            XmlNode? iconNode = wm.SelectSingleNode("//IconPath");
            if (iconNode != null)
            {
                iconPath = iconNode.InnerText;
            }

            info = new WprHarmonyAppInfo
            {
                ProductId = productId,
                // The patcher may rename assemblies whose names contain exotic
                // characters; mirror its standardized file name here.
                Assembly = AssemblyNameStandardization.Process(entrySource),
                EntryPoint = entryType,
                Name = title,
                Author = appNode.GetAttribute("Author"),
                Publisher = appNode.GetAttribute("Publisher"),
                Version = version,
                Description = appNode.GetAttribute("Description"),
                IconPath = iconPath
            };
            if (string.IsNullOrEmpty(info.Author))
            {
                info.Author = "Unknown";
            }
            if (string.IsNullOrEmpty(info.Publisher))
            {
                info.Publisher = "Unknown";
            }
            return true;
        }

        private static void CopyDirectory(string sourceDir, string targetDir)
        {
            Directory.CreateDirectory(targetDir);
            foreach (string file in Directory.GetFiles(sourceDir))
            {
                string target = Path.Combine(targetDir, Path.GetFileName(file));
                File.Copy(file, target, true);
            }
            foreach (string subDir in Directory.GetDirectories(sourceDir))
            {
                CopyDirectory(subDir, Path.Combine(targetDir, Path.GetFileName(subDir)));
            }
        }

        private static bool InstallFromExtractedDirectory(string extractedDir, out WprHarmonyAppInfo info)
        {
            info = new WprHarmonyAppInfo();
            string error;
            if (!ReadAppInfo(extractedDir, out info, out error))
            {
                Log("INSTALL FAILED: " + error);
                return false;
            }

            string appDataRoot = Path.Combine(_dataDir!, Application.DataStoreFolder);
            string productDir = Path.Combine(appDataRoot, info.ProductId);
            try
            {
                Log("INSTALL product=" + info.ProductId + " title=" + info.Name);
                Directory.CreateDirectory(appDataRoot);
                if (Directory.Exists(productDir))
                {
                    Directory.Delete(productDir, true);
                }
                CopyDirectory(extractedDir, productDir);
                Log("INSTALL copied entries");

                ApplicationPatcher patcher = new ApplicationPatcher();
                patcher.Patch(productDir, progress => { }, CancellationToken.None);
                Log("INSTALL patched assemblies");

                string entryPath = Path.Combine(productDir, info.Assembly);
                if (!File.Exists(entryPath))
                {
                    // Some XAPs list the entry source without .dll or with a
                    // different casing; fall back to a case-insensitive match.
                    string[] candidates = Directory.GetFiles(productDir, "*.dll", SearchOption.AllDirectories);
                    bool found = false;
                    foreach (string candidate in candidates)
                    {
                        if (string.Equals(Path.GetFileName(candidate), info.Assembly, StringComparison.OrdinalIgnoreCase))
                        {
                            info.Assembly = Path.GetFileName(candidate);
                            found = true;
                            break;
                        }
                    }
                    if (!found)
                    {
                        Log("INSTALL FAILED: entry assembly missing after patch: " + info.Assembly);
                        return false;
                    }
                }
            }
            catch (Exception ex)
            {
                Log("INSTALL EXCEPTION " + ex);
                return false;
            }

            try
            {
                string infoPath = Path.Combine(_dataDir!, AppInfoFileName);
                File.WriteAllText(infoPath, JsonConvert.SerializeObject(info));
                Log("INSTALL saved " + AppInfoFileName);
            }
            catch (Exception ex)
            {
                Log("INSTALL WARNING: could not save app info: " + ex);
            }
            return true;
        }

        public static int InstallXapOnly()
        {
            InitPaths();
            try
            {
                string? sourceDir = Environment.GetEnvironmentVariable("WPR_XAP_DIR");
                if (string.IsNullOrEmpty(sourceDir) || !Directory.Exists(sourceDir))
                {
                    Log("INSTALL FAILED: WPR_XAP_DIR missing or not a directory: " + sourceDir);
                    return 20;
                }
                WprHarmonyAppInfo info;
                if (!InstallFromExtractedDirectory(sourceDir!, out info))
                {
                    return 21;
                }
                return 0;
            }
            catch (Exception ex)
            {
                Log("INSTALL UNHANDLED EXCEPTION " + ex);
                return 22;
            }
        }

        private static int Launch(WprHarmonyAppInfo info)
        {
            string productDir = Path.Combine(_dataDir!, Application.DataStoreFolder, info.ProductId);
            if (!Directory.Exists(productDir))
            {
                Log("LAUNCH FAILED: product folder missing: " + productDir);
                return 30;
            }

            try
            {
                Configuration.Current = new Configuration(_dataDir!);
                Configuration.Current.DataStorePath = _dataDir;

                Application app = new Application
                {
                    Name = info.Name,
                    ApplicationType = ApplicationType.XNA,
                    Version = info.Version,
                    IconPath = info.IconPath,
                    Publisher = info.Publisher,
                    Author = info.Author,
                    Description = info.Description,
                    ProductId = info.ProductId,
                    Assembly = info.Assembly,
                    EntryPoint = info.EntryPoint,
                    InstalledTime = DateTime.Now,
                    PatchedVersion = ApplicationPatcher.Version
                };

                Log("LAUNCH begin product=" + info.ProductId + " assembly=" + info.Assembly + " entry=" + info.EntryPoint);
                // ApplicationLaunch.Start runs the Game on a worker thread and
                // returns when the game exits. Block this native worker thread
                // until then; the HAP keeps its UI thread and surface alive.
                ApplicationLaunch.Start(app).GetAwaiter().GetResult();
                Log("LAUNCH game exited");
                return 0;
            }
            catch (Exception ex)
            {
                Log("LAUNCH EXCEPTION " + ex);
                return 31;
            }
        }

        public static int RunInstalled()
        {
            InitPaths();
            try
            {
                string infoPath = Path.Combine(_dataDir!, AppInfoFileName);
                if (!File.Exists(infoPath))
                {
                    Log("LAUNCH FAILED: " + AppInfoFileName + " not found");
                    return 32;
                }
                WprHarmonyAppInfo? info = JsonConvert.DeserializeObject<WprHarmonyAppInfo>(File.ReadAllText(infoPath));
                if (info == null)
                {
                    Log("LAUNCH FAILED: could not parse " + AppInfoFileName);
                    return 33;
                }
                return Launch(info);
            }
            catch (Exception ex)
            {
                Log("LAUNCH UNHANDLED EXCEPTION " + ex);
                return 34;
            }
        }

        public static int RunXap()
        {
            InitPaths();
            try
            {
                string? sourceDir = Environment.GetEnvironmentVariable("WPR_XAP_DIR");
                if (string.IsNullOrEmpty(sourceDir) || !Directory.Exists(sourceDir))
                {
                    Log("RUN FAILED: WPR_XAP_DIR missing or not a directory: " + sourceDir);
                    return 40;
                }
                WprHarmonyAppInfo info;
                Log("RUN install phase");
                if (!InstallFromExtractedDirectory(sourceDir!, out info))
                {
                    return 41;
                }
                Log("RUN launch phase");
                return Launch(info);
            }
            catch (Exception ex)
            {
                Log("RUN UNHANDLED EXCEPTION " + ex);
                return 42;
            }
        }
    }
}
