using System;

namespace EventProbe
{
    public class Emitter
    {
        public event EventHandler Fired;
        public event EventHandler<EventArgs> FiredGeneric;
        public void Fire()
        {
            Fired?.Invoke(this, EventArgs.Empty);
            FiredGeneric?.Invoke(this, EventArgs.Empty);
        }
    }

    public class MbrEmitter : MarshalByRefObject
    {
        public event EventHandler Fired;
        public void Fire()
        {
            Fired?.Invoke(this, EventArgs.Empty);
        }
    }

    public static class Program
    {
        public static int CustomNonGeneric()
        {
            var e = new Emitter();
            EventHandler h = (s, a) => { };
            e.Fired += h;
            e.Fire();
            return 42;
        }

        public static int CustomGeneric()
        {
            var e = new Emitter();
            EventHandler<EventArgs> h = (s, a) => { };
            e.FiredGeneric += h;
            e.Fire();
            return 43;
        }

        public static int AppDomainProcessExit()
        {
            EventHandler h = (s, a) => { };
            AppDomain.CurrentDomain.ProcessExit += h;
            return 44;
        }

        public static int AppDomainUnhandled()
        {
            UnhandledExceptionEventHandler h = (s, a) => { };
            AppDomain.CurrentDomain.UnhandledException += h;
            return 45;
        }

        public static int AppDomainAssemblyResolve()
        {
            ResolveEventHandler h = (s, a) => null;
            AppDomain.CurrentDomain.AssemblyResolve += h;
            return 46;
        }

        public static int MbrEvent()
        {
            var e = new MbrEmitter();
            EventHandler h = (s, a) => { };
            e.Fired += h;
            e.Fire();
            return 47;
        }

        public static int Run()
        {
            return CustomNonGeneric();
        }
    }
}
