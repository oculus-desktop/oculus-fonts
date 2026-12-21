/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* What a file claims to be, checked before it is copied anywhere. Used by the app and by oculus-fontsd. */
namespace Fonts {
    public errordomain FontError {
        NOT_A_FONT,
        TOO_LARGE,
        NOT_OURS,
        DOWNLOAD
    }

    /* The largest CJK collections are about 120 MB */
    public const int64 MAX_FONT_BYTES = 256 * 1024 * 1024;

    public class FontFileInfo : Object {
        public string family { get; set; }
        public GenericArray<string> styles = new GenericArray<string> ();
        public string extension { get; set; }
    }

    namespace FontFile {
        /* The extension that goes with the first bytes, or null: only TrueType, OpenType and collections */
        public string? sniff (uint8[] head) {
            if (head.length < 4) {
                return null;
            }
            if (head[0] == 0 && head[1] == 1 && head[2] == 0 && head[3] == 0) {
                return "ttf";
            }
            var tag = "%c%c%c%c".printf (head[0], head[1], head[2], head[3]);
            switch (tag) {
                case "true": return "ttf";
                case "OTTO": return "otf";
                case "ttcf": return "ttc";
                default: return null;
            }
        }

        public FontFileInfo inspect (string path) throws Error {
            var file = File.new_for_path (path);
            var size = file.query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
            if (size > MAX_FONT_BYTES) {
                throw new FontError.TOO_LARGE (_("This font file is too large"));
            }

            var head = new uint8[4];
            size_t read;
            file.read ().read_all (head, out read);
            var extension = sniff (head[0:read]);
            if (extension == null) {
                throw new FontError.NOT_A_FONT (_("This is not a TrueType or OpenType font"));
            }

            var info = new FontFileInfo () { extension = extension };
            int count = 1;
            for (int face = 0; face < count; face++) {
                var pattern = Fc.query_file (path, face, null, out count);
                unowned string? family = null;
                if (pattern == null || pattern.get_string ("family", 0, out family) != Fc.Result.Match) {
                    throw new FontError.NOT_A_FONT (_("This font file is damaged"));
                }
                if (face == 0) {
                    info.family = family.make_valid ();
                }
                unowned string style;
                if (pattern.get_string ("style", 0, out style) == Fc.Result.Match) {
                    info.styles.add (style.make_valid ());
                }
            }
            return info;
        }

        /* A file or folder name made from text that came from outside: no separators, no leading dot */
        public string safe_name (string text, string fallback) {
            var result = new StringBuilder ();
            unichar c;
            for (int i = 0; text.make_valid ().get_next_char (ref i, out c);) {
                result.append_unichar (c.iscntrl () || c == '/' || c == '\\' || c == ':' ? '_' : c);
                if (result.len > 120) {
                    break;
                }
            }
            var name = result.str.strip ();
            while (name.has_prefix (".")) {
                name = name.substring (1);
            }
            return name == "" ? fallback : name;
        }
    }
}
