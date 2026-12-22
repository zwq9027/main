using System;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Graphics;

namespace FnaProbe
{
    public static class Program
    {
        public static int Run()
        {
            using (var game = new ProbeGame())
            {
                game.Run();
            }
            return 0;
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

        public ProbeGame()
        {
            _graphics = new GraphicsDeviceManager(this);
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
        }

        protected override void Update(GameTime gameTime)
        {
            if (gameTime.TotalGameTime.TotalSeconds >= 20.0)
            {
                Exit();
            }
            base.Update(gameTime);
        }

        protected override void Draw(GameTime gameTime)
        {
            float t = (float)gameTime.TotalGameTime.TotalSeconds;
            byte r = (byte)(127 + 127 * Math.Sin(t));
            byte g = (byte)(127 + 127 * Math.Sin(t + 2.0943951));
            byte b = (byte)(127 + 127 * Math.Sin(t + 4.1887902));
            GraphicsDevice.Clear(new Color(r, g, b));
            base.Draw(gameTime);
        }
    }
}
