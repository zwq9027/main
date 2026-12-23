using Microsoft.Xna.Framework.Input.Touch;
using Microsoft.Xna.Framework;
using System.Reflection;
#if NET5_0_OR_GREATER
using System.Runtime.Loader;
#endif
using WPR.Models;
using WPR.Common;

using Microsoft.Phone.Shell;
using Microsoft.Xna.Framework.GamerServices;

using System;
using System.IO;
using System.Threading.Tasks;
using WPR.XnaCompability;

namespace WPR
{
    public static class ApplicationLaunch
    {
        private static string CurrentProductFolder => Path.Combine(Configuration.Current.DataPath(Application.DataStoreFolder),
            WindowsCompability.Application.Current!.ProductId!);

        static ApplicationLaunch()
        {
#if NET5_0_OR_GREATER
            AssemblyLoadContext.Default.Resolving += (loadContext, name) =>
            {
                return loadContext.LoadFromAssemblyPath(Path.Combine(CurrentProductFolder, name.Name + ".dll"));
            };
#else
            // The remoting/interpreter bug that crashed AppDomain events is fixed
            // in our Mono runtime, so restore the product-folder resolver. FNA's
            // ContentTypeReaderManager calls Type.GetType from FNA's context for
            // custom XNB types (e.g. ReflectiveReader<iBM_Data.WorldData>); those
            // dependencies live in the per-game product folder, not the runtime
            // folder. Without this, custom content loading fails on a background
            // thread and the game process is terminated.
            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                try
                {
                    AssemblyName name = new AssemblyName(args.Name);
                    string path = Path.Combine(CurrentProductFolder, name.Name + ".dll");
                    if (File.Exists(path))
                    {
                        try
                        {
                            Console.Error.WriteLine("WPR resolved product assembly: " + name.Name);
                        }
                        catch
                        {
                        }
                        return Assembly.LoadFrom(path);
                    }
                }
                catch
                {
                }
                return null;
            };
#endif
        }

        public static async Task Start(Application app, Action<DisplayOrientation>? requestOrientation = null)
        {
            if (app.ApplicationType != ApplicationType.XNA)
            {
                throw new NotSupportedException("Only XNA app is supported!");
            }

            // Setting game folder path
            WindowsCompability.Application.Current.ProductId = app.ProductId;
            string folderPath = CurrentProductFolder;

            FNAPlatform.TitleLocation = folderPath;
            string curDir = Directory.GetCurrentDirectory();

#if NET5_0_OR_GREATER
            Assembly assem = AssemblyLoadContext.Default.LoadFromAssemblyPath(Path.Combine(folderPath, AssemblyNameStandardization.Process(app.Assembly)));
#else
            Assembly assem = Assembly.LoadFrom(Path.Combine(folderPath, AssemblyNameStandardization.Process(app.Assembly)));
#endif

            Directory.SetCurrentDirectory(folderPath);

            // Instatiate
            Type? mainType = assem.GetType(app.EntryPoint);

            // Run on separate thread to not affect the UI
            await Task.Run(() =>
            {
                using (Game? obj = Activator.CreateInstance(mainType!) as Game)
                {
                    obj!.IsMouseVisible = true;
                    obj!.Window.Title = $"{app.Name} - {app.Author} (Publisher: {app.Publisher})";

                    // HarmonyOS: the HAP forwards native touches to SDL as
                    // FINGERDOWN/MOTION/UP events; polling a mouse would hide
                    // them because TouchPanel.Update only checks the mouse
                    // when MouseAsTouch is enabled.
                    TouchPanel.MouseAsTouch = false;
                    TouchPanel.EnabledGestures = GestureType.DoubleTap | GestureType.Tap | GestureType.Hold |
                        GestureType.HorizontalDrag | GestureType.VerticalDrag | GestureType.FreeDrag |
                        GestureType.Pinch | GestureType.Flick | GestureType.DragComplete | GestureType.PinchComplete;

                    GraphicsDeviceManager2.RequestOrientation = requestOrientation;
                    SignedInGamer.Reset();

                    obj.Activated += (obj, args) =>
                    {
                        PhoneApplicationService.Current!.HandleApplicationStart(true);
                    };

                    GraphicsDeviceManager? manager = obj.Services.GetService(typeof(IGraphicsDeviceManager)) as GraphicsDeviceManager;
                    if (manager != null)
                    {
                        manager.PreparingDeviceSettings += (obj, args) =>
                        {
                            GraphicsDeviceManager2.RequestOrientationChange(
                                args.GraphicsDeviceInformation.PresentationParameters.BackBufferWidth,
                                args.GraphicsDeviceInformation.PresentationParameters.BackBufferHeight
                            );
                        };
                    }

                    obj.Run();

                    try
                    {
                        PhoneApplicationService.Current!.HandleApplicationExit();
                    }
                    catch (Exception ex)
                    {
                        Log.Warn(LogCategory.AppList, $"Ignored clean-up exception:\n {ex}");
                    }

                    obj.Exit();
                }
            });
        }
    }
}
