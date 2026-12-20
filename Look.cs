// The dotted ball behind the window, and the dark title bar.
using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ScenarioTweaker
{
    static class Look
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        public static void DarkTitleBar(Window w)
        {
            int on = 1;
            try { DwmSetWindowAttribute(new WindowInteropHelper(w).Handle, 20, ref on, sizeof(int)); }
            catch (DllNotFoundException) { }
            catch (EntryPointNotFoundException) { }
        }

        // Draws a ball out of small dots: more dots where the light falls, fewer in the shade.
        public static BitmapSource DottedBall(int size)
        {
            var pixels = new byte[size * size * 4];
            var random = new Random(7);
            double r = size * 0.46, c = size / 2.0;
            for (int y = 0; y < size; y += 3)
                for (int x = 0; x < size; x += 3)
                {
                    double nx = (x - c) / r, ny = (y - c) / r, d = nx * nx + ny * ny;
                    double light;
                    if (d < 1)
                    {
                        double nz = Math.Sqrt(1 - d);
                        light = 0.04 + 0.75 * Math.Pow(Math.Max(0, -0.62 * nx + 0.5 * ny + 0.6 * nz), 1.8);
                    }
                    else light = 0.05 * Math.Max(0, 1.16 - d);      // a little dust around the edge
                    if (random.NextDouble() > light) continue;
                    byte a = (byte)(45 + random.Next(95));
                    for (int k = 0; k < 4; k++)
                    {
                        int px = x + (k & 1), py = y + (k >> 1);
                        if (px >= size || py >= size) continue;
                        int i = (py * size + px) * 4;
                        pixels[i] = pixels[i + 1] = pixels[i + 2] = pixels[i + 3] = a;
                    }
                }
            var b = BitmapSource.Create(size, size, 96, 96, PixelFormats.Pbgra32, null, pixels, size * 4);
            b.Freeze();
            return b;
        }
    }
}
