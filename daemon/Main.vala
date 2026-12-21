/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Started by D-Bus when Fonts installs or removes a font for everyone, and gone again when that is done */
namespace Fonts {
    private static string? root = null;
    private static bool testing = false;
    private static int idle_seconds = 30;

    private const OptionEntry[] OPTIONS = {
        { "root", 0, 0, OptionArg.FILENAME, ref root, "Where fonts are kept", "DIR" },
        { "idle", 0, 0, OptionArg.INT, ref idle_seconds, "Exit after this long with nothing to do", "SECONDS" },
        { "test", 0, 0, OptionArg.NONE, ref testing,
          "For tests: serve on the session bus and let anybody on it change things", null },
        { null }
    };

    public int main (string[] args) {
        var context = new OptionContext ("- fonts for everyone");
        context.add_main_entries (OPTIONS, null);
        try {
            context.parse (ref args);
        } catch (OptionError e) {
            printerr ("%s\n", e.message);
            return 2;
        }
        Posix.umask (0022);

        var loop = new MainLoop ();
        int status = 0;
        uint timer = 0;
        int active = 0;

        SourceFunc quit = () => {
            timer = 0;
            loop.quit ();
            return Source.REMOVE;
        };
        Bus.own_name (testing ? BusType.SESSION : BusType.SYSTEM, "com.oculusdesktop.Fonts1", BusNameOwnerFlags.NONE,
            (connection) => {
                var daemon = new Daemon (root ?? "/var/usrlocal/share/fonts/oculus-fonts", !testing);
                daemon.busy.connect ((starting) => {
                    active += starting ? 1 : -1;
                    if (timer != 0) {
                        Source.remove (timer);
                        timer = 0;
                    }
                    if (active == 0) {
                        timer = Timeout.add_seconds (idle_seconds, quit);
                    }
                });
                try {
                    connection.register_object ("/com/oculusdesktop/Fonts1", daemon);
                } catch (IOError e) {
                    critical ("Registering: %s", e.message);
                    status = 1;
                    loop.quit ();
                }
                timer = Timeout.add_seconds (idle_seconds, quit);
            },
            null,
            () => {
                critical ("Could not get the name com.oculusdesktop.Fonts1");
                status = 1;
                loop.quit ();
            });

        loop.run ();
        return status;
    }
}
