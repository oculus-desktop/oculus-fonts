/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The fonts that are really on the computer. Fonts has its own fontconfig configuration so that the fonts of the
 * Flatpak runtime, which no other app sees, are never listed. */
namespace Fonts {
    public enum Origin {
        BUILT_IN,
        EVERYONE,
        MINE
    }

    /* A folder fonts live in, as Fonts sees it */
    public class FontRoot : Object {
        public string path { get; construct; }
        public Origin origin { get; construct; }
        /* Where the same folder may be changed, if it may */
        public string? writable { get; construct; }

        public FontRoot (string path, Origin origin, string? writable = null) {
            Object (path: path, origin: origin, writable: writable);
        }
    }

    public class Face : Object {
        public string family { get; set; }
        public string style { get; set; }
        public string file { get; set; }
        public int index { get; set; }
        public int weight { get; set; }
        public int slant { get; set; }
        public Origin origin { get; set; }
        /* Characters to show a face with that has no Latin letters; empty for the rest */
        public string own_sample { get; set; default = ""; }
    }

    public class Family : Object {
        public string name { get; construct; }
        public GenericArray<Face> faces = new GenericArray<Face> ();

        public Family (string name) {
            Object (name: name);
        }

        public bool has (Origin origin) {
            foreach (unowned var face in faces.data) {
                if (face.origin == origin) {
                    return true;
                }
            }
            return false;
        }

        /* Installed by someone and shipped by the OS as well */
        public bool also_built_in {
            get { return has (Origin.BUILT_IN) && (has (Origin.MINE) || has (Origin.EVERYONE)); }
        }

        public string[] style_names () {
            var seen = new GenericSet<string> (str_hash, str_equal);
            string[] names = {};
            foreach (unowned var face in faces.data) {
                if (!seen.contains (face.style)) {
                    seen.add (face.style);
                    names += face.style;
                }
            }
            return names;
        }

        /* The face a family is shown with: upright and closest to regular */
        public Face regular () {
            var best = faces[0];
            foreach (unowned var face in faces.data) {
                if ((face.slant - best.slant) * 1000 + (face.weight - 80).abs () - (best.weight - 80).abs () < 0) {
                    best = face;
                }
            }
            return best;
        }
    }

    public class Inventory : Object {
        public signal void changed ();

        private FontRoot[] roots;
        private HashTable<string, Family> families = new HashTable<string, Family> (str_hash, str_equal);
        private Fc.Config config;

        public Inventory (owned FontRoot[] roots) {
            this.roots = (owned) roots;
        }

        /* The host's folders as a Flatpak sees them. `data_home` is the person's own, outside the sandbox. */
        public static FontRoot[] host_roots (string data_home, string home) {
            var mine = Path.build_filename (data_home, "fonts");
            var old = Path.build_filename (home, ".fonts");
            return {
                new FontRoot ("/run/host/fonts", Origin.BUILT_IN),
                new FontRoot ("/run/host/local-fonts", Origin.EVERYONE),
                new FontRoot (mine, Origin.MINE, mine),
                new FontRoot (old, Origin.MINE, old)
            };
        }

        /* The configuration that holds exactly what is listed, for drawing with */
        public unowned Fc.Config fontconfig () {
            return config;
        }

        public void load () {
            var xml = new StringBuilder ("<?xml version=\"1.0\"?>\n<fontconfig>\n");
            foreach (unowned var root in roots) {
                xml.append_printf ("<dir>%s</dir>\n", Markup.escape_text (root.path));
            }
            // The host's caches, so that nothing already cached is read again
            xml.append ("<remap-dir as-path=\"/usr/share/fonts\">/run/host/fonts</remap-dir>\n");
            xml.append ("<remap-dir as-path=\"/usr/local/share/fonts\">/run/host/local-fonts</remap-dir>\n");
            xml.append_printf ("<cachedir>%s</cachedir>\n",
                               Markup.escape_text (Path.build_filename (Environment.get_user_cache_dir (),
                                                                        "fontconfig")));
            xml.append ("<cachedir>/run/host/fonts-cache</cachedir>\n</fontconfig>\n");

            config = new Fc.Config ();
            if (!config.parse (xml.str, true) || !config.build ()) {
                warning ("Could not read the fonts");
            }

            var found = new HashTable<string, Family> (str_hash, str_equal);
            unowned var set = config.fonts (Fc.SetName.System);
            for (int i = 0; set != null && i < set.nfont; i++) {
                unowned var pattern = set.fonts[i];
                unowned string? name = null;
                unowned string? file = null;
                unowned string? style = null;
                if (pattern.get_string ("family", 0, out name) != Fc.Result.Match
                    || pattern.get_string ("file", 0, out file) != Fc.Result.Match) {
                    continue;
                }
                var root = root_of (file);
                if (root == null) {
                    continue;
                }
                if (pattern.get_string ("style", 0, out style) != Fc.Result.Match) {
                    style = "Regular";
                }
                var face = new Face () {
                    family = name, style = style, file = file, origin = root.origin, weight = 80
                };
                int number;
                if (pattern.get_integer ("index", 0, out number) == Fc.Result.Match) {
                    face.index = number;
                }
                if (pattern.get_integer ("weight", 0, out number) == Fc.Result.Match) {
                    face.weight = number;
                }
                if (pattern.get_integer ("slant", 0, out number) == Fc.Result.Match) {
                    face.slant = number;
                }
                unowned Fc.CharSet? characters = null;
                if (pattern.get_charset ("charset", 0, out characters) == Fc.Result.Match
                    && !characters.has_char ('a')) {
                    face.own_sample = sample_of (characters);
                }
                var family = found[name];
                if (family == null) {
                    family = new Family (name);
                    found[name] = family;
                }
                family.faces.add (face);
            }
            families = found;
            changed ();
        }

        /* The first few letters, or failing that symbols, of what a face holds */
        private static string sample_of (Fc.CharSet characters) {
            var letters = new StringBuilder ();
            var symbols = new StringBuilder ();
            int found = 0, others = 0;
            for (uint32 code = 0x21; code < 0x20000 && found < 24; code++) {
                if (!characters.has_char (code)) {
                    continue;
                }
                var c = (unichar) code;
                if (c.isalpha ()) {
                    letters.append_unichar (c);
                    if (++found % 8 == 0) {
                        letters.append_c (' ');
                    }
                } else if (others < 24 && c.isgraph () && code > 0x7f) {
                    symbols.append_unichar (c);
                    others++;
                }
            }
            return found > 0 ? letters.str.strip () : symbols.str;
        }

        public FontRoot? root_of (string file) {
            foreach (unowned var root in roots) {
                if (file.has_prefix (root.path + "/")) {
                    return root;
                }
            }
            return null;
        }

        public unowned Family? lookup (string name) {
            return families[name];
        }

        /* Sorted by name; with an origin, only the families that have a face there */
        public GenericArray<Family> list (Origin? origin = null) {
            var result = new GenericArray<Family> ();
            families.foreach ((name, family) => {
                if (origin == null || family.has (origin)) {
                    result.add (family);
                }
            });
            result.sort ((a, b) => a.name.collate (b.name));
            return result;
        }

        /* Whether any character is in the face */
        public bool has_character (Face face, unichar character) {
            unowned var set = config.fonts (Fc.SetName.System);
            for (int i = 0; set != null && i < set.nfont; i++) {
                unowned var pattern = set.fonts[i];
                unowned string? file = null;
                int index = 0;
                unowned Fc.CharSet? characters = null;
                if (pattern.get_string ("file", 0, out file) == Fc.Result.Match && file == face.file
                    && (pattern.get_integer ("index", 0, out index) != Fc.Result.Match || index == face.index)
                    && pattern.get_charset ("charset", 0, out characters) == Fc.Result.Match) {
                    return characters.has_char ((uint32) character);
                }
            }
            return false;
        }
    }
}
