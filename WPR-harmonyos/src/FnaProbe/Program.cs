using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Graphics;
using Microsoft.Xna.Framework.Input.Touch;

namespace FnaProbe
{
    internal static class ProbeLog
    {
        // P/Invoke to libwprinterp.so: the minimal Mono runtime has no
        // System.Native/libmono-native, so managed File I/O throws and the
        // diagnostics must go through the already-loaded native bridge.
        [DllImport("wprinterp", EntryPoint = "wpr_append_managed_log", CallingConvention = CallingConvention.Cdecl)]
        private static extern void NativeAppend([MarshalAs(UnmanagedType.LPStr)] string message);

        public static void Write(string message)
        {
            try
            {
                NativeAppend(message);
            }
            catch
            {
                // Diagnostics must never take down the game.
            }
        }
    }

    public static class Program
    {
        public static int Run()
        {
            ProbeLog.Write("Program.Run begin");
            try
            {
                ProbeLog.Write("before new ProbeGame");
                using (var game = new ProbeGame())
                {
                    ProbeLog.Write("after new ProbeGame");
                    game.Run();
                    ProbeLog.Write("game.Run returned");
                }
                ProbeLog.Write("Program.Run end");
                return 0;
            }
            catch (Exception ex)
            {
                ProbeLog.Write("Program.Run exception: " + ex);
                throw;
            }
        }

        [DllImport("System.Native", EntryPoint = "SystemNative_GetTimestamp", CallingConvention = CallingConvention.Cdecl, SetLastError = false)]
        private static extern long NativeGetTimestamp();

        [DllImport("System.Native", EntryPoint = "SystemNative_GetTimestamp", CallingConvention = CallingConvention.Cdecl, SetLastError = true)]
        private static extern long NativeGetTimestampLastError();

        public static int TimestampProbe()
        {
            try
            {
                return NativeGetTimestamp() != 0 ? 1 : 0;
            }
            catch (Exception)
            {
                return -1;
            }
        }

        public static int TimestampLastErrorProbe()
        {
            try
            {
                return NativeGetTimestampLastError() != 0 ? 2 : 0;
            }
            catch (Exception)
            {
                return -1;
            }
        }

        public static int FileExistsProbe()
        {
            try
            {
                return File.Exists("/work/fna_managed/nope") ? 2 : 1;
            }
            catch (Exception)
            {
                return -1;
            }
        }

        // Diagnose System.IO.File/System.Native availability under the
        // AOT+interpreter runtime. Returns -1 if File I/O throws.
        public static int FileProbe()
        {
            try
            {
                bool exists = File.Exists("/work/fna_managed/fileprobe.txt");
                File.WriteAllText("/work/fna_managed/fileprobe.txt", "ok");
                return exists ? 2 : 1;
            }
            catch (Exception)
            {
                return -1;
            }
        }

        // Pure managed probe: loads FNA.dll and its netstandard facade without
        // touching SDL2/FNA3D. Used to validate the managed framework set in a
        // headless Linux/Mono harness.
        public static int ManagedProbe()
        {
            return Color.CornflowerBlue.R;
        }
    }

    public sealed class ProbeGame : Game
    {
        private readonly GraphicsDeviceManager _graphics;
        private bool _firstUpdate = true;
        private bool _firstDraw = true;
        private bool _exitRequested;
        private int _lastTouchCount = -1;
        private bool _touchActive;

        public ProbeGame()
        {
            ProbeLog.Write("ProbeGame ctor begin");
            ProbeLog.Write("before new GraphicsDeviceManager");
            _graphics = new GraphicsDeviceManager(this);
            ProbeLog.Write("after new GraphicsDeviceManager");

            _graphics.PreferredBackBufferWidth = 800;
            _graphics.PreferredBackBufferHeight = 480;

            // Match the XComponent surface. The native bridge passes the real
            // surface dimensions because the OHOS SDL2 NativeWindow driver
            // creates the EGL surface from the external surface tuple.
            string? w = Environment.GetEnvironmentVariable("FNA_PROBE_WIDTH");
            string? h = Environment.GetEnvironmentVariable("FNA_PROBE_HEIGHT");
            if (int.TryParse(w, out int width) && width > 0)
            {
                _graphics.PreferredBackBufferWidth = width;
            }
            if (int.TryParse(h, out int height) && height > 0)
            {
                _graphics.PreferredBackBufferHeight = height;
            }

            IsMouseVisible = true;
            ProbeLog.Write($"ProbeGame ctor end backbuffer={_graphics.PreferredBackBufferWidth}x{_graphics.PreferredBackBufferHeight}");
        }

        protected override void Initialize()
        {
            ProbeLog.Write("Initialize begin");
            base.Initialize();
            ProbeLog.Write("Initialize end");
        }

        protected override void LoadContent()
        {
            ProbeLog.Write("LoadContent begin");
            base.LoadContent();
            ProbeLog.Write("LoadContent end");
        }

        protected override void UnloadContent()
        {
            ProbeLog.Write("UnloadContent begin");
            base.UnloadContent();
            ProbeLog.Write("UnloadContent end");
        }

        protected override void Update(GameTime gameTime)
        {
            TouchCollection touches = TouchPanel.GetState();
            if (touches.Count != _lastTouchCount)
            {
                _lastTouchCount = touches.Count;
                _touchActive = touches.Count > 0;
                string touchLog = "Touch count=" + touches.Count;
                if (touches.Count > 0)
                {
                    TouchLocation first = touches[0];
                    touchLog += " id=" + first.Id + " state=" + (int)first.State +
                        " x=" + (int)first.Position.X + " y=" + (int)first.Position.Y;
                }
                ProbeLog.Write(touchLog);
            }

            if (_firstUpdate)
            {
                _firstUpdate = false;
                ProbeLog.Write("Update first total_ms=" + (int)gameTime.TotalGameTime.TotalMilliseconds);
            }
            if (!_exitRequested && gameTime.TotalGameTime.TotalSeconds >= 20.0)
            {
                _exitRequested = true;
                ProbeLog.Write("Update Exit requested");
                Exit();
            }
            base.Update(gameTime);
        }

        protected override void Draw(GameTime gameTime)
        {
            if (_firstDraw)
            {
                _firstDraw = false;
                ProbeLog.Write("Draw first");
            }
            if (_touchActive)
            {
                // Touch test: while any finger is down the surface turns pure red.
                GraphicsDevice.Clear(new Color(255, 0, 0));
            }
            else
            {
                float t = (float)gameTime.TotalGameTime.TotalSeconds;
                byte r = (byte)(127 + 127 * Math.Sin(t));
                byte g = (byte)(127 + 127 * Math.Sin(t + 2.0943951));
                byte b = (byte)(127 + 127 * Math.Sin(t + 4.1887902));
                GraphicsDevice.Clear(new Color(r, g, b));
            }
            base.Draw(gameTime);
        }

        protected override void Dispose(bool disposing)
        {
            ProbeLog.Write($"Dispose begin disposing={disposing}");
            base.Dispose(disposing);
            ProbeLog.Write("Dispose end");
        }
    }
}
