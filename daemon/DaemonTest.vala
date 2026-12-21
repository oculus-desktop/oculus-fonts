/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Runs oculus-fontsd on a private bus. Arguments: the program. */

private DBusConnection bus;
private string root;

private string sample_font () {
    foreach (unowned var path in new string[] {
        "/usr/share/fonts/liberation-fonts/LiberationSans-Regular.ttf",
        "/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf",
        "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Regular.ttf",
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf"
    }) {
        if (FileUtils.test (path, FileTest.EXISTS)) {
            return path;
        }
    }
    assert_not_reached ();
}

private Variant call (string method, Variant arguments, UnixFDList? descriptors = null) throws Error {
    return bus.call_with_unix_fd_list_sync ("com.oculusdesktop.Fonts1", "/com/oculusdesktop/Fonts1",
                                            "com.oculusdesktop.Fonts1", method, arguments, null, DBusCallFlags.NONE,
                                            30000, descriptors);
}

private string install (string[] paths, string[] names) throws Error {
    string bundle;
    var fd = FileUtils.open_tmp ("bundle-XXXXXX", out bundle);
    var all = new ByteArray ();
    var sizes = new VariantBuilder (new VariantType ("at"));
    foreach (unowned var path in paths) {
        uint8[] data;
        FileUtils.get_data (path, out data);
        all.append (data);
        sizes.add ("t", (uint64) data.length);
    }
    assert_cmpint ((int) Posix.write (fd, all.data, all.len), CompareOperator.EQ, (int) all.len);
    var descriptors = new UnixFDList ();
    var handle = descriptors.append (fd);
    Posix.close (fd);
    FileUtils.unlink (bundle);
    var reply = call ("Install", new Variant.tuple ({ new Variant.handle (handle), new Variant.strv (names),
                                                      sizes.end () }), descriptors);
    return reply.get_child_value (0).get_string ();
}

private int entries (string path) throws Error {
    var dir = Dir.open (path);
    int count = 0;
    while (dir.read_name () != null) {
        count++;
    }
    return count;
}

public int main (string[] args) {
    var program = args[1];
    var test_bus = new TestDBus (TestDBusFlags.NONE);
    test_bus.up ();
    try {
        root = DirUtils.make_tmp ("fontsd-XXXXXX");
        var service = new Subprocess (SubprocessFlags.NONE, program, "--test", "--root", root, "--idle", "3");
        bus = Bus.get_sync (BusType.SESSION);
        for (int i = 0; i < 100; i++) {
            var reply = bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                       "NameHasOwner", new Variant ("(s)", "com.oculusdesktop.Fonts1"), null,
                                       DBusCallFlags.NONE, 1000);
            if (reply.get_child_value (0).get_boolean ()) {
                break;
            }
            Thread.usleep (50000);
        }

        var bad = Path.build_filename (root, "..", Path.get_basename (root) + ".bad");
        FileUtils.set_contents (bad, "no font");
        try {
            install ({ sample_font (), bad }, { "a.ttf", "b.ttf" });
            assert_not_reached ();
        } catch (Error e) {
            // One bad file and nothing is installed
            assert_cmpint (entries (root), CompareOperator.EQ, 0);
        }

        var id = install ({ sample_font (), bad }, { "../../escape.ttf", "OFL.txt" });
        var folder = Path.build_filename (root, id);
        assert_true (FileUtils.test (Path.build_filename (folder, "_.._escape.ttf"), FileTest.EXISTS));
        assert_true (FileUtils.test (Path.build_filename (folder, "OFL.txt"), FileTest.EXISTS));
        assert_cmpint (entries (root), CompareOperator.EQ, 1);

        foreach (unowned var wrong in new string[] { "", "..", ".", "../" + id, "gone" }) {
            try {
                call ("Remove", new Variant ("(s)", wrong));
                assert_not_reached ();
            } catch (Error e) {
                assert_cmpint (entries (root), CompareOperator.EQ, 1);
            }
        }
        call ("Remove", new Variant ("(s)", id));
        assert_cmpint (entries (root), CompareOperator.EQ, 0);

        // It leaves by itself once there is nothing to do
        var cancel = new Cancellable ();
        var timeout = Timeout.add_seconds (20, () => {
            cancel.cancel ();
            return Source.REMOVE;
        });
        var loop = new MainLoop ();
        bool exited = false;
        service.wait_async.begin (cancel, (object, result) => {
            try {
                exited = service.wait_async.end (result);
            } catch (Error e) {
                service.force_exit ();
            }
            loop.quit ();
        });
        loop.run ();
        assert_true (exited);
        Source.remove (timeout);
        FileUtils.unlink (bad);
        DirUtils.remove (root);
    } catch (Error e) {
        printerr ("%s\n", e.message);
        return 1;
    }
    bus = null;
    test_bus.stop ();
    return 0;
}
