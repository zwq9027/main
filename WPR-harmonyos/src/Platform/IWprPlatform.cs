// Platform abstraction extracted from the 9 Android-coupled sites in upstream WPR:
//   Core/WPR.Common/Filesystem.cs        (AssetManager)
//   Core/WPR.Common/ImageUtils.cs        (Android.Graphics.Bitmap)
//   Core/WPR.Common/NativeUI.cs          (AndroidNotificationManager)
//   Core/Microsoft.Device.Sensors/Accelerometer.cs (Xamarin.Essentials)
//   Core/WPR/AudioCompabilityConverter.cs (ffmpeg-kit Java bindings)
//
// Upstream guards all of these with `#if __ANDROID__`. On HarmonyOS there is no
// Xamarin.Android / Java bridge, so the port replaces that conditional block
// with this interface and an OhosPlatform implementation backed by OHOS NDK
// P/Invoke + dlopen'd native libraries.

using System;
using System.IO;
using System.Threading.Tasks;

namespace WPR.HarmonyOS.Platform
{
    public readonly struct AccelerometerReading
    {
        public double X { get; init; }
        public double Y { get; init; }
        public double Z { get; init; }
    }

    public interface IWprPlatform
    {
        // Replaces Filesystem.CopyFolderFromAssets(AssetManager, ...)
        void CopyAssets(string sourcePath, string targetPath);

        // Replaces ImageUtils.SplitAndSave(BitmapFactory ...) -> tile file paths
        Task<string[]> SplitImageAsync(
            Stream originalImageStream,
            string storePath,
            string filenameFormat,
            int rowCount,
            int columnCount);

        // Replaces NativeUI.NotificationManager (achievement pop-ups)
        void ShowNotification(string title, string message);

        // Replaces Xamarin.Essentials.Accelerometer
        event EventHandler<AccelerometerReading>? ReadingChanged;
        void StartAccelerometer();
        void StopAccelerometer();

        // Replaces ffmpeg-kit WMA -> OGG conversion; may shell out to a bundled
        // linux-musl-arm64 ffmpeg binary or call libavcodec via dlopen.
        Task<bool> ConvertWmaToOggAsync(string source, string dest);
    }
}
