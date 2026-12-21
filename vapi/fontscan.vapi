/* The part of fontconfig Fonts uses. Vala ships no binding for it. */
[CCode (cheader_filename = "fontconfig/fontconfig.h")]
namespace Fc {
    [Compact]
    [CCode (cname = "FcConfig", free_function = "FcConfigDestroy")]
    public class Config {
        [CCode (cname = "FcConfigCreate")]
        public Config ();
        [CCode (cname = "FcConfigParseAndLoadFromMemory")]
        public bool parse (string xml, bool complain);
        [CCode (cname = "FcConfigBuildFonts")]
        public bool build ();
        [CCode (cname = "FcConfigGetFonts")]
        public unowned FontSet? fonts (SetName which);
        [CCode (cname = "FcConfigAppFontAddFile")]
        public bool add_file (string file);
        [CCode (cname = "FcConfigReference")]
        public unowned Config reference ();
    }

    [CCode (cname = "FcSetName", cprefix = "FcSet", has_type_id = false)]
    public enum SetName {
        System,
        Application
    }

    [Compact]
    [CCode (cname = "FcFontSet", free_function = "FcFontSetDestroy")]
    public class FontSet {
        public int nfont;
        [CCode (array_length = false)]
        public unowned Pattern[] fonts;
    }

    [Compact]
    [CCode (cname = "FcPattern", free_function = "FcPatternDestroy")]
    public class Pattern {
        [CCode (cname = "FcPatternGetString")]
        public Result get_string (string object, int n, out unowned string value);
        [CCode (cname = "FcPatternGetInteger")]
        public Result get_integer (string object, int n, out int value);
        [CCode (cname = "FcPatternGetCharSet")]
        public Result get_charset (string object, int n, out unowned CharSet value);
    }

    [Compact]
    [CCode (cname = "FcCharSet", free_function = "FcCharSetDestroy")]
    public class CharSet {
        [CCode (cname = "FcCharSetHasChar")]
        public bool has_char (uint32 character);
    }

    [CCode (cname = "FcResult", cprefix = "FcResult", has_type_id = false)]
    public enum Result {
        Match,
        NoMatch,
        TypeMismatch,
        NoId,
        OutOfMemory
    }

    /* Reads one face of a font file without adding it to any configuration */
    [CCode (cname = "FcFreeTypeQuery", cheader_filename = "fontconfig/fcfreetype.h")]
    public Pattern? query_file (
        [CCode (type = "const FcChar8*")] string file, uint id, void* blanks, out int count);
}
