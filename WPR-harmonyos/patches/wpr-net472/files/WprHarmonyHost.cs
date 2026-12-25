using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;
using Microsoft.Xna.Framework.GamerServices;
using Mono.Cecil;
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
        public string IconFile { get; set; } = "";
    }

    // HarmonyOS host entry points for WPR.Core. This deliberately avoids EF/SQLite:
    // the HAP extracts the XAP with the platform zlib (no MonoPosixHelper needed),
    // then this class copies the extracted tree into AppData, patches its managed
    // assemblies with WPR's ApplicationPatcher and launches it with
    // ApplicationLaunch.Start.
    public static class WprHarmonyHost
    {
        private const string PatchRevFile = ".wpr_patch_rev";
        private const string PatchRev = "5";

        private sealed class XnaCandidate
        {
            public string File = "";
            public string Type = "";
        }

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

        private static string ResolveIconFile(string productDir, string iconPath)
        {
            try
            {
                string normalized = (iconPath ?? "").Replace('\\', '/').Trim().TrimStart('/');
                if (normalized.Length > 0)
                {
                    string direct = Path.Combine(productDir, normalized.Replace('/', Path.DirectorySeparatorChar));
                    if (File.Exists(direct))
                    {
                        return direct;
                    }
                    string fileName = Path.GetFileName(normalized);
                    string? found = FindFileCaseInsensitive(productDir, fileName, SearchOption.AllDirectories);
                    if (found != null)
                    {
                        return found;
                    }
                }
                string[] fallbackNames = new string[] { "GameThumbnail.png", "Background.png", "Icon.png", "icon.png", "app_icon.png" };
                foreach (string fallback in fallbackNames)
                {
                    string? found = FindFileCaseInsensitive(productDir, fallback, SearchOption.AllDirectories);
                    if (found != null)
                    {
                        return found;
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        private static string? FindFileCaseInsensitive(string dir, string fileName, SearchOption searchOption)
        {
            try
            {
                if (!Directory.Exists(dir))
                {
                    return null;
                }
                List<string> matches = new List<string>();
                foreach (string path in Directory.EnumerateFiles(dir, "*", searchOption))
                {
                    if (string.Equals(Path.GetFileName(path), fileName, StringComparison.OrdinalIgnoreCase))
                    {
                        matches.Add(path);
                    }
                }
                if (matches.Count == 0)
                {
                    return null;
                }
                matches.Sort((a, b) => a.Length.CompareTo(b.Length));
                return matches[0];
            }
            catch
            {
                return null;
            }
        }

        private static string GetRelativeToRoot(string root, string fullPath)
        {
            string r = root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            if (fullPath.StartsWith(r, StringComparison.Ordinal))
            {
                return fullPath.Substring(r.Length).TrimStart(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            }
            return Path.GetFileName(fullPath);
        }

        private static void MoveDirectoryContents(string source, string target)
        {
            Directory.CreateDirectory(target);
            foreach (string file in Directory.GetFiles(source))
            {
                string dest = Path.Combine(target, Path.GetFileName(file));
                if (File.Exists(dest))
                {
                    File.Delete(dest);
                }
                File.Move(file, dest);
            }
            foreach (string sub in Directory.GetDirectories(source))
            {
                MoveDirectoryContents(sub, Path.Combine(target, Path.GetFileName(sub)));
            }
        }

        private static int NormalizeDirectory(string root, string dir, int depth)
        {
            if (depth > 64)
            {
                return 0;
            }
            int moved = 0;
            string[] entries;
            try
            {
                entries = Directory.GetFileSystemEntries(dir);
            }
            catch
            {
                return 0;
            }
            foreach (string entry in entries)
            {
                string name = Path.GetFileName(entry);
                bool isDir = Directory.Exists(entry);
                if (name.Contains("\\"))
                {
                    string rel = GetRelativeToRoot(root, entry);
                    string targetRel = rel.Replace('\\', '/');
                    string target = Path.Combine(root, targetRel);
                    try
                    {
                        if (isDir)
                        {
                            if (Directory.Exists(target))
                            {
                                MoveDirectoryContents(entry, target);
                                Directory.Delete(entry, true);
                            }
                            else
                            {
                                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                                Directory.Move(entry, target);
                            }
                        }
                        else
                        {
                            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                            if (File.Exists(target))
                            {
                                File.Delete(target);
                            }
                            File.Move(entry, target);
                        }
                        moved++;
                    }
                    catch
                    {
                    }
                    if (Directory.Exists(target))
                    {
                        moved += NormalizeDirectory(root, target, depth + 1);
                    }
                }
                else if (isDir)
                {
                    moved += NormalizeDirectory(root, entry, depth + 1);
                }
            }
            return moved;
        }

        private static void NormalizeBackslashPaths(string root)
        {
            int moved = NormalizeDirectory(root, root, 0);
            if (moved > 0)
            {
                Log("INSTALL normalized " + moved + " backslash path entries");
            }
        }

        private static string FindAppRoot(string extractedDir)
        {
            string? wm = FindFileCaseInsensitive(extractedDir, "WMAppManifest.xml", SearchOption.TopDirectoryOnly);
            if (wm == null)
            {
                wm = FindFileCaseInsensitive(extractedDir, "WMAppManifest.xml", SearchOption.AllDirectories);
            }
            return wm == null ? extractedDir : (Path.GetDirectoryName(wm) ?? extractedDir);
        }

        private static string BuildDirectorySummary(string dir)
        {
            try
            {
                string[] entries = Directory.GetFileSystemEntries(dir);
                Array.Sort(entries, StringComparer.OrdinalIgnoreCase);
                int limit = Math.Min(entries.Length, 20);
                List<string> names = new List<string>();
                for (int i = 0; i < limit; i++)
                {
                    string name = Path.GetFileName(entries[i]);
                    if (Directory.Exists(entries[i]))
                    {
                        name += "/";
                    }
                    names.Add(name);
                }
                string summary = string.Join(" ", names);
                if (entries.Length > limit)
                {
                    summary += " ...";
                }
                return summary;
            }
            catch
            {
                return "(could not list directory)";
            }
        }

        private static void LogDirectoryDetails(string dir, string label)
        {
            Log(label + " root files: " + BuildDirectorySummary(dir));
            try
            {
                int found = 0;
                string prefix = dir.EndsWith(Path.DirectorySeparatorChar.ToString(), StringComparison.Ordinal)
                    ? dir : dir + Path.DirectorySeparatorChar;
                foreach (string path in Directory.EnumerateFiles(dir, "*", SearchOption.AllDirectories))
                {
                    string name = Path.GetFileName(path);
                    if (name.IndexOf("manifest", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        continue;
                    }
                    string relative = path.StartsWith(prefix, StringComparison.Ordinal) ? path.Substring(prefix.Length) : path;
                    Log(label + " manifest candidate: " + relative);
                    found++;
                    if (found >= 20)
                    {
                        break;
                    }
                }
            }
            catch
            {
            }
        }

        private static bool TryInferXnaEntryPoint(string appRoot, out string assemblyFile, out string entryType, out string error)
        {
            assemblyFile = "";
            entryType = "";
            error = "";
            List<XnaCandidate> candidates = new List<XnaCandidate>();
            try
            {
                foreach (string path in Directory.EnumerateFiles(appRoot, "*", SearchOption.TopDirectoryOnly))
                {
                    if (!path.EndsWith(".dll", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }
                    string fileName = Path.GetFileName(path);
                    if (fileName.StartsWith("Microsoft.Xna.Framework", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(fileName, "FNA.dll", StringComparison.OrdinalIgnoreCase) ||
                        fileName.StartsWith("WPR.", StringComparison.OrdinalIgnoreCase) ||
                        fileName.StartsWith("System.", StringComparison.OrdinalIgnoreCase) ||
                        fileName.StartsWith("Mono.", StringComparison.OrdinalIgnoreCase) ||
                        fileName.StartsWith("Newtonsoft.", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(fileName, "mscorlib.dll", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(fileName, "netstandard.dll", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }
                    try
                    {
                        using (AssemblyDefinition assembly = AssemblyDefinition.ReadAssembly(path))
                        {
                            foreach (TypeDefinition type in assembly.MainModule.Types)
                            {
                                if (!type.IsClass || type.IsAbstract || type.HasGenericParameters || !type.IsPublic)
                                {
                                    continue;
                                }
                                if (type.BaseType == null ||
                                    !string.Equals(type.BaseType.FullName, "Microsoft.Xna.Framework.Game", StringComparison.Ordinal))
                                {
                                    continue;
                                }
                                bool hasPublicCtor = false;
                                foreach (MethodDefinition method in type.Methods)
                                {
                                    if (method.IsConstructor && !method.IsStatic && method.IsPublic && method.Parameters.Count == 0)
                                    {
                                        hasPublicCtor = true;
                                        break;
                                    }
                                }
                                if (!hasPublicCtor)
                                {
                                    continue;
                                }
                                candidates.Add(new XnaCandidate { File = path, Type = type.FullName });
                            }
                        }
                    }
                    catch
                    {
                        // Native or otherwise unreadable DLLs are not candidates.
                    }
                }
            }
            catch (Exception ex)
            {
                error = "could not scan assemblies: " + ex.Message;
                return false;
            }

            if (candidates.Count == 0)
            {
                error = "no public XNA Game subclass with a parameterless constructor was found";
                return false;
            }

            candidates.Sort((a, b) => string.CompareOrdinal(a.File, b.File));
            foreach (XnaCandidate candidate in candidates)
            {
                Log("INSTALL inferred candidate " + Path.GetFileName(candidate.File) + " : " + candidate.Type);
            }
            assemblyFile = Path.GetFileName(candidates[0].File);
            entryType = candidates[0].Type;
            Log("INSTALL inferred entry " + assemblyFile + " : " + entryType);
            return true;
        }

        private static bool ReadAppInfo(string dir, out WprHarmonyAppInfo info, out string error)
        {
            info = new WprHarmonyAppInfo();
            error = "";

            string? wmPath = FindFileCaseInsensitive(dir, "WMAppManifest.xml", SearchOption.TopDirectoryOnly);
            if (wmPath == null)
            {
                error = "WMAppManifest.xml is missing; root files: " + BuildDirectorySummary(dir);
                return false;
            }

            XmlDocument wm = new XmlDocument();
            try
            {
                wm.Load(wmPath);
            }
            catch (Exception ex)
            {
                error = "WMAppManifest.xml is invalid: " + ex.Message;
                return false;
            }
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
                error = "unsupported RuntimeType: " + runtimeType + " (WPR runs XNA apps only)";
                return false;
            }

            string iconPath = "";
            XmlNode? iconNode = wm.SelectSingleNode("//IconPath");
            if (iconNode != null)
            {
                iconPath = iconNode.InnerText;
            }

            string entryAssembly = "";
            string entryType = "";
            string entrySource = "";
            string manifestError = "";

            string? appPath = FindFileCaseInsensitive(dir, "AppManifest.xaml", SearchOption.TopDirectoryOnly);
            if (appPath == null)
            {
                appPath = FindFileCaseInsensitive(dir, "AppManifest.xml", SearchOption.TopDirectoryOnly);
            }

            if (appPath == null)
            {
                manifestError = "AppManifest.xaml is missing";
            }
            else
            {
                try
                {
                    XmlDocument appManifest = new XmlDocument();
                    appManifest.Load(appPath);
                    XmlElement? deployment = appManifest.DocumentElement;
                    if (deployment == null)
                    {
                        manifestError = Path.GetFileName(appPath) + " has no root element";
                    }
                    else
                    {
                        entryAssembly = deployment.GetAttribute("EntryPointAssembly");
                        entryType = deployment.GetAttribute("EntryPointType");
                        if (string.IsNullOrEmpty(entryAssembly) || string.IsNullOrEmpty(entryType))
                        {
                            manifestError = Path.GetFileName(appPath) + " is missing EntryPointAssembly/EntryPointType";
                        }
                        else
                        {
                            XmlNamespaceManager nsmgr = new XmlNamespaceManager(appManifest.NameTable);
                            nsmgr.AddNamespace("a", "http://schemas.microsoft.com/client/2007/deployment");
                            XmlNodeList? parts = appManifest.SelectNodes("//a:Deployment.Parts//a:AssemblyPart", nsmgr);
                            if (parts == null || parts.Count == 0)
                            {
                                parts = appManifest.GetElementsByTagName("AssemblyPart");
                            }
                            if (parts == null || parts.Count == 0)
                            {
                                manifestError = Path.GetFileName(appPath) + " has no Deployment.Parts";
                            }
                            else
                            {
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
                                    if (string.Equals(partName, entryAssembly, StringComparison.OrdinalIgnoreCase) ||
                                        string.Equals(Path.GetFileNameWithoutExtension(partName), wanted, StringComparison.OrdinalIgnoreCase))
                                    {
                                        entrySource = partSource;
                                        break;
                                    }
                                }
                                if (string.IsNullOrEmpty(entrySource))
                                {
                                    manifestError = "entry assembly part not found: " + entryAssembly;
                                }
                            }
                        }
                    }
                }
                catch (Exception ex)
                {
                    manifestError = Path.GetFileName(appPath) + " parse error: " + ex.Message;
                }
            }

            string finalAssembly = "";
            string finalEntry = "";
            if (string.IsNullOrEmpty(manifestError))
            {
                finalAssembly = AssemblyNameStandardization.Process(entrySource);
                finalEntry = entryType;
            }
            else
            {
                LogDirectoryDetails(dir, "INSTALL " + manifestError);
                string inferredAssembly;
                string inferredEntry;
                string inferError;
                if (TryInferXnaEntryPoint(dir, out inferredAssembly, out inferredEntry, out inferError))
                {
                    finalAssembly = inferredAssembly;
                    finalEntry = inferredEntry;
                    Log("INSTALL NOTE: " + manifestError + "; inferred entry " + finalAssembly + " : " + finalEntry);
                }
                else
                {
                    error = manifestError + "; " + inferError + "; root files: " + BuildDirectorySummary(dir);
                    return false;
                }
            }

            info = new WprHarmonyAppInfo
            {
                ProductId = productId,
                Assembly = finalAssembly,
                EntryPoint = finalEntry,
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
            NormalizeBackslashPaths(extractedDir);
            string appRoot = FindAppRoot(extractedDir);
            string error;
            if (!string.Equals(appRoot, extractedDir, StringComparison.Ordinal))
            {
                Log("INSTALL using nested app root: " + Path.GetFileName(appRoot));
            }
            if (!ReadAppInfo(appRoot, out info, out error))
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
                CopyDirectory(appRoot, productDir);
                Log("INSTALL copied entries");

                ApplicationPatcher patcher = new ApplicationPatcher();
                patcher.Patch(productDir, progress => { }, CancellationToken.None);
                File.WriteAllText(Path.Combine(productDir, PatchRevFile), PatchRev);
                Log("INSTALL patched assemblies rev=" + PatchRev);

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

        // Called from the HarmonyOS launcher UI to stop the running game and
        // return to the game library (FNA Game.RequestExit sets the loop flag).
        public static string RequestExitGame()
        {
            Microsoft.Xna.Framework.Game.RequestExit();
            return "ok";
        }

        // Remove an installed game's product folder. The product id arrives via
        // WPR_DELETE_PRODUCT_ID so the native bridge avoids Mono string marshalling.
        public static string DeleteGameFromEnv()
        {
            string productId = (Environment.GetEnvironmentVariable("WPR_DELETE_PRODUCT_ID") ?? "").Trim();
            if (productId.Length == 0 || productId.Length > 64)
            {
                return "invalid product id";
            }
            foreach (char c in productId)
            {
                bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
                    (c >= 'A' && c <= 'F') || c == '-';
                if (!ok)
                {
                    return "invalid product id";
                }
            }
            try
            {
                InitPaths();
                string productDir = Path.Combine(_dataDir!, Application.DataStoreFolder, productId);
                if (Directory.Exists(productDir))
                {
                    Directory.Delete(productDir, true);
                }
                Log("DELETE product=" + productId + " removed");
                return "deleted";
            }
            catch (Exception ex)
            {
                Log("DELETE FAILED product=" + productId + ": " + ex);
                return "delete failed";
            }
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

                // Games installed by older HAP builds were patched with an older
                // ApplicationPatcher. Re-patch once when the patch revision changes
                // so existing installations pick up fixes without re-importing.
                string revPath = Path.Combine(productDir, PatchRevFile);
                string rev = File.Exists(revPath) ? File.ReadAllText(revPath).Trim() : "";
                if (rev != PatchRev)
                {
                    Log("LAUNCH repatch from rev=" + rev + " to " + PatchRev);
                    new ApplicationPatcher().Patch(productDir, progress => { }, CancellationToken.None);
                    File.WriteAllText(revPath, PatchRev);
                    Log("LAUNCH repatch done");
                }

                // WPR.UI normally installs these in ServicesSetup.Start(). This HAP
                // has no Avalonia UI, so provide headless defaults: dialogs return
                // the first/default button instead of throwing NullReferenceException
                // on a GamerServices thread.
                Guide.ShowMessageBoxFunc = (title, text, buttons, focusButton, icon) => Task.FromResult(0);
                Guide.ShowInputBoxFunc = (title, description, defaultText) => Task.FromResult<string?>(defaultText);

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

        public static string ListInstalledJson()
        {
            InitPaths();
            try
            {
                string appRoot = Path.Combine(_dataDir!, Application.DataStoreFolder);
                List<WprHarmonyAppInfo> games = new List<WprHarmonyAppInfo>();
                if (Directory.Exists(appRoot))
                {
                    foreach (string productDir in Directory.GetDirectories(appRoot))
                    {
                        WprHarmonyAppInfo info;
                        string error;
                        if (!ReadAppInfo(productDir, out info, out error))
                        {
                            Log("LIBRARY skip " + Path.GetFileName(productDir) + ": " + error);
                            continue;
                        }
                        info.IconFile = ResolveIconFile(productDir, info.IconPath);
                        games.Add(info);
                    }
                }
                games.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase));
                Log("LIBRARY listed " + games.Count + " games");
                return JsonConvert.SerializeObject(games);
            }
            catch (Exception ex)
            {
                Log("LIBRARY EXCEPTION " + ex);
                return "[]";
            }
        }

        public static int RunInstalled()
        {
            InitPaths();
            try
            {
                string? requestedId = Environment.GetEnvironmentVariable("WPR_PRODUCT_ID");
                if (!string.IsNullOrEmpty(requestedId))
                {
                    string id = requestedId.Trim().Trim('{', '}');
                    if (id.Length == 0 || id.IndexOf('/') >= 0 || id.IndexOf('\\') >= 0 || id == "." || id == "..")
                    {
                        Log("LAUNCH FAILED: invalid product id: " + requestedId);
                        return 35;
                    }
                    string requestedDir = Path.Combine(_dataDir!, Application.DataStoreFolder, id);
                    if (!Directory.Exists(requestedDir))
                    {
                        Log("LAUNCH FAILED: product folder missing: " + requestedDir);
                        return 35;
                    }
                    WprHarmonyAppInfo requestedInfo;
                    string requestedError;
                    if (!ReadAppInfo(requestedDir, out requestedInfo, out requestedError))
                    {
                        Log("LAUNCH FAILED: " + requestedError);
                        return 36;
                    }
                    return Launch(requestedInfo);
                }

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
