// HarmonyOS native platform backend for WPR.
//
// Runtime constraint (HarmonyOS 5.0+ / API 12+):
//   Anonymous mmap(PROT_EXEC) is forbidden; third-party JIT is not allowed.
//   Therefore CoreCLR / Mono-JIT cannot be used. Two candidate paths:
//     (A) pure interpreter: dlopen a linux-musl-arm64 Mono built with
//         --disable-jit / interpreter-only, load XAP IL assemblies into it.
//     (B) NativeAOT: compile runner + specific pre-translated XAP assemblies
//         into a .so (loses arbitrary-XAP support).
//   This file uses `delegate* unmanaged` function pointers rather than
//   Marshal.GetDelegateForFunctionPointer, which depends on dynamic stubs.
//
// Reference: OpenHarmony-NET/OpenHarmony.Avalonia (NativeAOT + dlopen + NDK)

using System;
using System.Runtime.InteropServices;

namespace WPR.HarmonyOS.Platform
{
    internal static unsafe class OhosNdk
    {
        private const string LibNativeWindow = "libnative_window.so";
        private const string LibNativeXComponent = "libnative_xcomponent.so";
        private const string LibSensor = "libsensor.so";
        private const string LibDl = "libc.so";

        // OH_NativeWindow_FromIBinder / OH_NativeWindow_GetSurfaceId etc.
        [DllImport(LibNativeWindow, EntryPoint = "OH_NativeWindow_GetWidth")]
        internal static extern int NativeWindowGetWidth(IntPtr window);

        [DllImport(LibNativeWindow, EntryPoint = "OH_NativeWindow_GetHeight")]
        internal static extern int NativeWindowGetHeight(IntPtr window);

        // OH_Sensor_Subscribe / OH_Sensor_Unsubscribe (accelerometer)
        [DllImport(LibSensor, EntryPoint = "OH_SensorSubscriber_Create")]
        internal static extern IntPtr SensorSubscriberCreate();

        [DllImport(LibDl, EntryPoint = "dlopen")]
        internal static extern IntPtr DlOpen(byte* path, int flags);

        [DllImport(LibDl, EntryPoint = "dlsym")]
        internal static extern IntPtr DlSym(IntPtr handle, byte* symbol);

        [DllImport(LibDl, EntryPoint = "dlclose")]
        internal static extern int DlClose(IntPtr handle);

        internal const int RTLD_NOW = 2;
        internal const int RTLD_LOCAL = 0;

        // Call a C entry point without Marshal.GetDelegateForFunctionPointer.
        internal static T LoadFunction<T>(IntPtr handle, string symbol) where T : unmanaged
        {
            var bytes = System.Text.Encoding.ASCII.GetBytes(symbol + "\0");
            fixed (byte* p = bytes)
            {
                IntPtr addr = DlSym(handle, p);
                if (addr == IntPtr.Zero)
                    throw new EntryPointNotFoundException(symbol);
                return *(T*)&addr;
            }
        }
    }

    /// <summary>
    /// Entry point invoked from the ArkTS/NAPI side after dlopen of the NativeAOT
    /// or interpreter-host .so. Avoids dynamic code generation entirely.
    /// </summary>
    public static unsafe class OhosEntry
    {
        [UnmanagedCallersOnly(EntryPoint = "WPR_HarmonyOS_Init")]
        public static int Init(IntPtr nativeWindow, IntPtr assetsPath)
        {
            int width = OhosNdk.NativeWindowGetWidth(nativeWindow);
            int height = OhosNdk.NativeWindowGetHeight(nativeWindow);
            if (width <= 0 || height <= 0)
                return -1;

            // TODO: hand (nativeWindow, width, height) to FNA3D's Vulkan backend
            // once SDL2's OHOS video driver is implemented.
            return 0;
        }

        [UnmanagedCallersOnly(EntryPoint = "WPR_HarmonyOS_LoadXap")]
        public static int LoadXap(byte* filePath)
        {
            // TODO: hand the XAP path to the IL interpreter / translator pipeline.
            return -1;
        }
    }
}
