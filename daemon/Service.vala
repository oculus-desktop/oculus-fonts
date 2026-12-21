/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* com.oculusdesktop.Fonts1: fonts that everyone on the computer has. Callers hand over open files; no path of theirs
 * is ever opened. Each family has a folder of its own, and only those folders can be removed. */
[DBus (name = "com.oculusdesktop.Fonts1")]
public class Fonts.Daemon : Object {
    private const string INSTALL = "com.oculusdesktop.fonts.install";
    private const string REMOVE = "com.oculusdesktop.fonts.remove";
    private const int MAX_FILES = 256;
    private const int64 MAX_TOTAL = 1024 * 1024 * 1024;
    private const int64 MAX_LICENCE = 1024 * 1024;

    /* A request began or ended: the service exits only when none is left */
    internal signal void busy (bool active);

    private string folder;
    private bool check_callers;

    internal Daemon (string folder, bool check_callers) {
        this.folder = folder;
        this.check_callers = check_callers;
    }

    /* `bundle` holds the files end to end; `names` and `sizes` say where each begins and what it is called */
    public async string install (UnixInputStream bundle, string[] names, uint64[] sizes, BusName sender)
        throws Error {
        busy (true);
        try {
            yield authorize (sender, INSTALL);
            return add (bundle.fd, names, sizes);
        } finally {
            busy (false);
        }
    }

    public async void remove (string id, BusName sender) throws Error {
        busy (true);
        try {
            var target = family_folder (id);
            yield authorize (sender, REMOVE);
            delete_folder (target);
        } finally {
            busy (false);
        }
    }

    private async void authorize (BusName sender, string action) throws Error {
        if (!check_callers) {
            return;
        }
        var authority = yield Polkit.Authority.get_async ();
        var result = yield authority.check_authorization (
            new Polkit.SystemBusName (sender), action, null,
            Polkit.CheckAuthorizationFlags.ALLOW_USER_INTERACTION, null);
        if (!result.get_is_authorized ()) {
            throw new DBusError.ACCESS_DENIED ("Not allowed");
        }
    }

    private string family_folder (string id) throws Error {
        if (id != FontFile.safe_name (id, "") || id == "") {
            throw new FontError.NOT_OURS ("No such font");
        }
        var path = Path.build_filename (folder, id);
        if (!FileUtils.test (path, FileTest.IS_DIR) || FileUtils.test (path, FileTest.IS_SYMLINK)) {
            throw new FontError.NOT_OURS ("No such font");
        }
        return path;
    }

    private static bool is_licence (string name) {
        var lower = name.down ();
        return lower.has_prefix ("ofl") || lower.has_prefix ("license") || lower.has_prefix ("licence")
               || lower.has_prefix ("copying") || lower.has_prefix ("open font license");
    }

    /* Copies everything aside, checks it, and only then puts it where fonts are looked for */
    private string add (int bundle, string[] names, uint64[] sizes) throws Error {
        if (names.length == 0 || names.length != sizes.length || names.length > MAX_FILES) {
            throw new FontError.TOO_LARGE ("Too many files");
        }
        // Only an ordinary file is read: a pipe could keep the service waiting
        Posix.Stat status;
        if (Posix.fstat (bundle, out status) != 0 || !Posix.S_ISREG (status.st_mode)) {
            throw new FontError.NOT_A_FONT ("Not a file");
        }
        var staging = DirUtils.mkdtemp (Path.build_filename (folder, ".staging-XXXXXX"));
        if (staging == null) {
            throw new IOError.FAILED ("The fonts folder can't be written to");
        }
        try {
            string[] staged = {};
            string[] licences = {};
            var infos = new GenericArray<FontFileInfo> ();
            int64 offset = 0;
            for (int i = 0; i < names.length; i++) {
                var name = FontFile.safe_name (names[i], "font%d".printf (i));
                var licence = is_licence (name);
                var path = Path.build_filename (staging, "%d".printf (i));
                if (sizes[i] > (licence ? MAX_LICENCE : MAX_FONT_BYTES) || offset + (int64) sizes[i] > MAX_TOTAL) {
                    throw new FontError.TOO_LARGE ("These fonts are too large");
                }
                copy (bundle, offset, (int64) sizes[i], path);
                offset += (int64) sizes[i];
                if (licence) {
                    licences += name;
                    move (path, Path.build_filename (staging, "l-" + name));
                    continue;
                }
                var info = FontFile.inspect (path);
                infos.add (info);
                var dot = name.last_index_of (".");
                var font_name = "%s.%s".printf (dot > 0 ? name.substring (0, dot) : name, info.extension);
                move (path, Path.build_filename (staging, "f-" + font_name));
                staged += font_name;
            }
            if (staged.length == 0) {
                throw new FontError.NOT_A_FONT ("There is no font here");
            }

            var id = FontFile.safe_name (infos[0].family, "Font");
            var target = Path.build_filename (folder, id);
            if (FileUtils.test (target, FileTest.IS_SYMLINK) || DirUtils.create_with_parents (target, 0755) != 0) {
                throw new IOError.FAILED ("Could not create the font's folder");
            }
            FileUtils.chmod (target, 0755);
            foreach (unowned var name in staged) {
                move (Path.build_filename (staging, "f-" + name), Path.build_filename (target, name));
            }
            foreach (unowned var name in licences) {
                move (Path.build_filename (staging, "l-" + name), Path.build_filename (target, name));
            }
            return id;
        } finally {
            delete_folder (staging);
        }
    }

    private static void move (string from, string to) throws Error {
        if (FileUtils.rename (from, to) != 0) {
            throw new IOError.FAILED ("Could not store the font");
        }
    }

    private static void copy (int bundle, int64 offset, int64 size, string path) throws Error {
        var out = File.new_for_path (path).create (FileCreateFlags.NONE);
        var buffer = new uint8[65536];
        for (int64 done = 0; done < size;) {
            var wanted = (size_t) int64.min (buffer.length, size - done);
            var read = Posix.pread (bundle, buffer, wanted, (Posix.off_t) (offset + done));
            if (read <= 0) {
                throw new IOError.FAILED ("Could not read the file");
            }
            out.write_all (buffer[0:read], null);
            done += read;
        }
        out.close ();
        FileUtils.chmod (path, 0644);
    }

    /* The service's folders hold only files */
    private static void delete_folder (string path) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null) {
                FileUtils.unlink (Path.build_filename (path, name));
            }
        } catch (FileError e) {
            warning ("%s", e.message);
        }
        DirUtils.remove (path);
    }
}
