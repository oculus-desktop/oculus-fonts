/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The system service that installs fonts for everyone (oculus-fontsd). Files go to it as open descriptors: it never
 * opens a path of ours. */
public class Fonts.FontService : Object {
    private const string NAME = "com.oculusdesktop.Fonts1";
    private const string PATH = "/com/oculusdesktop/Fonts1";

    public bool available { get; private set; default = false; }
    private DBusConnection? bus;

    public async void connect () {
        try {
            bus = yield GLib.Bus.get (BusType.SYSTEM);
            var reply = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                        "ListActivatableNames", null, new VariantType ("(as)"), DBusCallFlags.NONE, -1);
            foreach (unowned var name in reply.get_child_value (0).get_strv ()) {
                if (name == NAME) {
                    available = true;
                }
            }
        } catch (Error e) {
            debug ("No system bus: %s", e.message);
        }
    }

    public async void install (string[] files) throws Error {
        var descriptors = new UnixFDList ();
        var builder = new VariantBuilder (new VariantType ("a(hs)"));
        foreach (unowned var path in files) {
            var fd = Posix.open (path, Posix.O_RDONLY);
            if (fd < 0) {
                throw new IOError.FAILED (_("Could not open %s"), Path.get_basename (path));
            }
            var handle = descriptors.append (fd);
            Posix.close (fd);
            builder.add ("(hs)", handle, Path.get_basename (path));
        }
        yield call ("Install", new Variant ("(a(hs))", builder), descriptors);
    }

    public async void remove (string id) throws Error {
        yield call ("Remove", new Variant ("(s)", id), null);
    }

    private async void call (string method, Variant arguments, UnixFDList? descriptors) throws Error {
        try {
            // No time limit: a password prompt may be open
            yield bus.call_with_unix_fd_list (NAME, PATH, NAME, method, arguments, null,
                                              DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, int.MAX, descriptors);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            throw e;
        }
    }
}
