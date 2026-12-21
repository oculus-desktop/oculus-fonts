/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The person's own fonts. Removed files are kept aside until Fonts closes, so that removing can be undone. */
namespace Fonts {
    public class Removal : Object {
        public GenericArray<string> from = new GenericArray<string> ();
        public GenericArray<string> kept = new GenericArray<string> ();
    }

    public class UserStore : Object {
        public string folder { get; construct; }
        public string trash { get; construct; }
        /* ~/.fonts, where older programs put fonts: removable, never installed into */
        public string? other { get; set; }

        public UserStore (string folder, string trash) {
            Object (folder: folder, trash: trash);
        }

        /* Copies the fonts into a folder named for their family. All are checked before any is copied. */
        public string[] install (string[] sources, string[] licences = {}) throws Error {
            var infos = new GenericArray<FontFileInfo> ();
            foreach (unowned var source in sources) {
                infos.add (FontFile.inspect (source));
            }

            string[] installed = {};
            for (int i = 0; i < sources.length; i++) {
                var directory = Path.build_filename (folder, FontFile.safe_name (infos[i].family, "Font"));
                make_directory (directory);
                var name = FontFile.safe_name (Path.get_basename (sources[i]), "font");
                var dot = name.last_index_of (".");
                name = "%s.%s".printf (dot > 0 ? name.substring (0, dot) : name, infos[i].extension);
                var target = File.new_for_path (Path.build_filename (directory, name));
                File.new_for_path (sources[i]).copy (target, FileCopyFlags.OVERWRITE);
                installed += target.get_path ();
                if (i == 0) {
                    foreach (unowned var licence in licences) {
                        var licence_name = FontFile.safe_name (Path.get_basename (licence), "LICENSE.txt");
                        File.new_for_path (licence).copy (
                            File.new_for_path (Path.build_filename (directory, licence_name)), FileCopyFlags.OVERWRITE);
                    }
                }
            }
            return installed;
        }

        public Removal remove (string[] files) throws Error {
            var removal = new Removal ();
            var keep = Path.build_filename (trash, Uuid.string_random ());
            make_directory (keep);
            foreach (unowned var path in files) {
                var inside = path.has_prefix (folder + "/") || (other != null && path.has_prefix (other + "/"));
                if (!inside || ".." in path.split ("/")) {
                    throw new FontError.NOT_OURS (_("This font can’t be removed"));
                }
            }
            for (int i = 0; i < files.length; i++) {
                if (removal.from.find_with_equal_func (files[i], str_equal)) {
                    continue; // a collection holds more than one face
                }
                var kept = Path.build_filename (keep, "%d".printf (i));
                File.new_for_path (files[i]).move (File.new_for_path (kept), FileCopyFlags.NONE);
                removal.from.add (files[i]);
                removal.kept.add (kept);
            }
            foreach (unowned var path in removal.from.data) {
                prune (Path.get_dirname (path));
            }
            return removal;
        }

        public void undo (Removal removal) throws Error {
            for (int i = 0; i < removal.from.length; i++) {
                make_directory (Path.get_dirname (removal.from[i]));
                File.new_for_path (removal.kept[i]).move (File.new_for_path (removal.from[i]), FileCopyFlags.NONE);
            }
        }

        /* Forgets what was removed */
        public void empty_trash () {
            delete_tree (File.new_for_path (trash));
        }

        /* A folder left with nothing but a licence goes too */
        private void prune (string directory) {
            if (directory == folder || directory == other) {
                return;
            }
            try {
                var dir = Dir.open (directory);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    var lower = name.down ();
                    if (!lower.has_suffix (".txt") && !lower.has_suffix (".md") && !lower.has_prefix ("license")
                        && !lower.has_prefix ("ofl")) {
                        return;
                    }
                }
                delete_tree (File.new_for_path (directory));
            } catch (FileError e) {
                debug ("%s", e.message);
            }
        }

        private static void make_directory (string path) throws Error {
            if (DirUtils.create_with_parents (path, 0755) != 0) {
                throw new IOError.FAILED (_("Could not create %s"), path);
            }
        }
    }

    public void delete_tree (File file) {
        try {
            if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
                var children = file.enumerate_children (FileAttribute.STANDARD_NAME,
                                                        FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                FileInfo? info;
                while ((info = children.next_file ()) != null) {
                    delete_tree (file.get_child (info.get_name ()));
                }
            }
            file.delete ();
        } catch (Error e) {
            debug ("%s", e.message);
        }
    }
}
