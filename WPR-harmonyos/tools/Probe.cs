// Minimal managed IL payload for the HarmonyOS Mono-interpreter probe.
// Build with: mcs -target:library -out:probe.dll Probe.cs
// The NAPI side invokes Probe.Entry.Run() and expects an int return value.

namespace Probe
{
    public static class Entry
    {
        public static int Run()
        {
            int sum = 0;
            for (int i = 1; i <= 100; i++)
                sum += i * i;
            return sum; // 338350
        }
    }
}
