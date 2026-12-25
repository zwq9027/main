using System;
using System.IO;
using System.IO.IsolatedStorage;
using System.Reflection;

namespace WPR.WindowsCompability
{
    // Mono's IsolatedStorageFile.GetUserStoreFor* calls InitStore, which throws
    // "No ApplicationIdentity available for AppDomain" on the minimal
    // HarmonyOS runtime (no CAS/ApplicationIdentity). The internal
    // IsolatedStorageFile(scope, location) constructor sets the backing
    // directory directly, so use it to give games a working store under
    // WPR_DATA_DIR.
    public static class IsolatedStorageCompat
    {
        public static IsolatedStorageFile GetUserStoreForApplication()
        {
            return OpenStore(IsolatedStorageScope.User | IsolatedStorageScope.Application, "user_app");
        }

        public static IsolatedStorageFile GetUserStoreForAssembly()
        {
            return OpenStore(IsolatedStorageScope.User | IsolatedStorageScope.Assembly, "user_assembly");
        }

        public static IsolatedStorageFile GetUserStoreForDomain()
        {
            return OpenStore(IsolatedStorageScope.User | IsolatedStorageScope.Domain | IsolatedStorageScope.Assembly, "user_domain");
        }

        public static IsolatedStorageFile GetUserStoreForSite()
        {
            return OpenStore(IsolatedStorageScope.User | IsolatedStorageScope.Application, "user_site");
        }

        public static IsolatedStorageFile GetMachineStoreForApplication()
        {
            return OpenStore(IsolatedStorageScope.Machine | IsolatedStorageScope.Application, "machine_app");
        }

        public static IsolatedStorageFile GetMachineStoreForAssembly()
        {
            return OpenStore(IsolatedStorageScope.Machine | IsolatedStorageScope.Assembly, "machine_assembly");
        }

        public static IsolatedStorageFile GetMachineStoreForDomain()
        {
            return OpenStore(IsolatedStorageScope.Machine | IsolatedStorageScope.Domain | IsolatedStorageScope.Assembly, "machine_domain");
        }

        private static IsolatedStorageFile OpenStore(IsolatedStorageScope scope, string folder)
        {
            string? baseDir = Environment.GetEnvironmentVariable("WPR_DATA_DIR");
            if (string.IsNullOrEmpty(baseDir))
            {
                baseDir = Path.Combine(Path.GetTempPath(), "wpr");
            }
            string root = Path.Combine(baseDir!, "IsolatedStorage", folder);
            Directory.CreateDirectory(root);

            ConstructorInfo? ctor = typeof(IsolatedStorageFile).GetConstructor(
                BindingFlags.Instance | BindingFlags.NonPublic,
                null,
                new Type[] { typeof(IsolatedStorageScope), typeof(string) },
                null);
            if (ctor != null)
            {
                try
                {
                    return (IsolatedStorageFile)ctor.Invoke(new object[] { scope, root });
                }
                catch (TargetInvocationException ex)
                {
                    throw new IsolatedStorageException("IsolatedStorageCompat: " + (ex.InnerException?.Message ?? ex.Message));
                }
            }

            throw new IsolatedStorageException("IsolatedStorageCompat: IsolatedStorageFile backing constructor unavailable");
        }
    }
}
