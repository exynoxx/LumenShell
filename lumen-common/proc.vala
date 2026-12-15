namespace LumenCommon {
    public class Proc {
        public delegate void Job();

        // `work` on a worker thread, then `done` on the main loop. Results
        // travel in locals both closures capture.
        public static void off_main(string name, owned Job work, owned Job done) {
            new Thread<void>(name, () => {
                work();
                Idle.add(() => { done(); return Source.REMOVE; });
            });
        }

        // null only on spawn failure; a nonzero exit still returns stdout.
        // `env`: "KEY=VALUE" overrides on top of the inherited environment.
        public static string? run_capture(string[] argv, string[]? env = null) {
            try {
                var flags = GLib.SubprocessFlags.STDOUT_PIPE
                          | GLib.SubprocessFlags.STDERR_SILENCE;
                GLib.Subprocess sp;
                if (env == null) {
                    sp = new GLib.Subprocess.newv(argv, flags);
                } else {
                    var launcher = new GLib.SubprocessLauncher(flags);
                    foreach (var kv in env) {
                        int eq = kv.index_of_char('=');
                        if (eq > 0)
                            launcher.setenv(kv.substring(0, eq), kv.substring(eq + 1), true);
                    }
                    sp = launcher.spawnv(argv);
                }
                string? outbuf = null;
                sp.communicate_utf8(null, null, out outbuf, null);
                return outbuf;
            } catch (GLib.Error e) {
                return null;
            }
        }

        // Errors are swallowed.
        public static void spawn_detached(string[] argv) {
            try {
                GLib.Pid pid;
                GLib.Process.spawn_async(null, argv, null,
                    GLib.SpawnFlags.SEARCH_PATH, null, out pid);
                GLib.Process.close_pid(pid);
            } catch (GLib.SpawnError e) {}
        }
    }

    // Latest-value-wins throttle for slider drags: one spawn per window instead
    // of one per step, spaced so they can't finish out of order.
    public class Coalescer : GLib.Object {
        public delegate void Apply(int value);

        private const uint WINDOW_MS = 40;

        private Apply apply;
        private int   pending = 0;
        private uint  timer   = 0;

        public Coalescer(owned Apply apply) {
            this.apply = (owned) apply;
        }

        public bool busy { get { return timer != 0; } }

        public void push(int value) {
            pending = value;
            if (timer != 0) return;
            timer = GLib.Timeout.add(WINDOW_MS, () => {
                timer = 0;
                apply(pending);
                return GLib.Source.REMOVE;
            });
        }
    }
}
