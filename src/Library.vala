/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Everything the window shows and does, apart from its widgets */
public class Fonts.Library : Object {
    private const string CATALOG_URL =
        "https://raw.githubusercontent.com/oculus-desktop/oculus-fonts/main/data/catalog/catalog.json";

    public signal void changed ();
    public signal void catalog_changed ();

    public Inventory inventory { get; private set; }
    public UserStore store { get; private set; }
    public Fetcher fetcher { get; private set; }
    public FontService service { get; private set; default = new FontService (); }
    public Catalog catalog { get; private set; default = new Catalog (); }
    /* Draws the installed fonts */
    public Pango.FontMap installed_map { get; private set; }

    /* Draws fonts that aren't installed, added one file at a time */
    private Pango.FontMap preview_map;
    private Fc.Config preview_config = new Fc.Config ();
    private HashTable<string, string> previews = new HashTable<string, string> (str_hash, str_equal);
    private string cache;

    construct {
        var home = Environment.get_home_dir ();
        var data = Environment.get_variable ("HOST_XDG_DATA_HOME");
        if (data == null || data == "") {
            data = Path.build_filename (home, ".local", "share");
        }
        cache = Path.build_filename (Environment.get_user_cache_dir (), "fonts");
        // Left over from a run that did not end properly
        delete_tree (File.new_for_path (Path.build_filename (cache, "downloads")));

        inventory = new Inventory (Inventory.host_roots (data, home));
        store = new UserStore (Path.build_filename (data, "fonts"), Path.build_filename (cache, "removed"));
        store.other = Path.build_filename (home, ".fonts");
        fetcher = new Fetcher (cache);

        preview_config.parse ("<?xml version=\"1.0\"?><fontconfig><dir>/run/host/fonts</dir></fontconfig>", false);
        preview_config.build ();
        preview_map = PangoFc.new_map (Cairo.FontType.FT);
        PangoFc.set_config (preview_map, preview_config);

        reload ();
        load_catalog.begin ();
        service.connect.begin ();
    }

    public void reload () {
        inventory.load ();
        var map = PangoFc.new_map (Cairo.FontType.FT);
        PangoFc.set_config (map, inventory.fontconfig ());
        installed_map = map;
        changed ();
    }

    public void close () {
        store.empty_trash ();
    }

    /* The map and family name to draw a file that isn't installed */
    public Pango.FontMap? preview_file (string path, out string family) {
        family = previews[path];
        if (family == null) {
            int count;
            var pattern = Fc.query_file (path, 0, null, out count);
            unowned string? name = null;
            if (pattern == null || pattern.get_string ("family", 0, out name) != Fc.Result.Match
                || !preview_config.add_file (path)) {
                family = "";
                return null;
            }
            family = name;
            previews[path] = name;
            PangoFc.config_changed (preview_map);
        }
        return preview_map;
    }

    /* The catalog shipped with the app, then a newer one from the project if there is one */
    private async void load_catalog () {
        var saved = Path.build_filename (cache, "catalog.json");
        foreach (unowned var path in new string[] { Path.build_filename (Config.PKGDATADIR, "catalog.json"), saved }) {
            try {
                uint8[] data;
                yield File.new_for_path (path).load_contents_async (null, out data, null);
                use_if_newer (Catalog.parse ((string) data));
            } catch (Error e) {
                debug ("%s: %s", path, e.message);
            }
        }

        if (!NetworkMonitor.get_default ().network_available) {
            return;
        }
        try {
            var data = yield fetcher.get_bytes (CATALOG_URL, 16 * 1024 * 1024, null);
            var text = new StringBuilder ();
            text.append_len ((string) data.get_data (), (ssize_t) data.length);
            if (use_if_newer (Catalog.parse (text.str))) {
                DirUtils.create_with_parents (cache, 0755);
                FileUtils.set_contents (saved, text.str);
            }
        } catch (Error e) {
            debug ("No newer catalog: %s", e.message);
        }
    }

    private bool use_if_newer (Catalog other) {
        if (other.families.length == 0 || strcmp (other.generated, catalog.generated) <= 0) {
            return false;
        }
        catalog = other;
        catalog_changed ();
        return true;
    }

    private string download_directory () {
        return Path.build_filename (cache, "downloads", Uuid.string_random ());
    }

    public async void install_from_catalog (CatalogFamily family, bool everyone, Cancellable cancellable,
                                            FileProgressCallback progress) throws Error {
        var directory = download_directory ();
        try {
            var download = yield fetcher.fetch (family, directory, cancellable, progress);
            yield install (download.fonts.data, download.licences.data, everyone);
        } finally {
            delete_tree (File.new_for_path (directory));
        }
    }

    public async void install (string[] fonts, string[] licences, bool everyone) throws Error {
        if (everyone) {
            string[] files = {};
            foreach (unowned var path in fonts) {
                files += path;
            }
            foreach (unowned var path in licences) {
                files += path;
            }
            yield service.install (files);
        } else {
            store.install (fonts, licences);
        }
        reload ();
    }

    /* The person's own copies of a family. The result undoes it. */
    public Removal uninstall_mine (Family family) throws Error {
        string[] files = {};
        foreach (unowned var face in family.faces.data) {
            if (face.origin == Origin.MINE) {
                files += face.file;
            }
        }
        var removal = store.remove (files);
        reload ();
        return removal;
    }

    public void undo (Removal removal) throws Error {
        store.undo (removal);
        reload ();
    }

    /* The service's names for the folders holding a family installed for everyone. Empty for fonts put there by
     * hand: only an administrator's tools remove those. */
    public string[] everyone_ids (Family family) {
        string[] ids = {};
        foreach (unowned var face in family.faces.data) {
            var parts = face.file.split ("/oculus-fonts/", 2);
            if (face.origin == Origin.EVERYONE && parts.length == 2) {
                var id = parts[1].split ("/")[0];
                if (!(id in ids)) {
                    ids += id;
                }
            }
        }
        return ids;
    }

    public async void uninstall_everyone (Family family) throws Error {
        foreach (unowned var id in everyone_ids (family)) {
            yield service.remove (id);
        }
        reload ();
    }
}
