/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The fonts that can be downloaded: one file written by tools/make-catalog.py with every address and hash pinned */
namespace Fonts {
    /* A file to download. `hash` is "sha256:…" or "git:…", git's name for a file's contents. */
    public class CatalogFile : Object {
        public string name { get; set; default = ""; }
        public string url { get; set; default = ""; }
        public string hash { get; set; default = ""; }
    }

    public class CatalogFamily : Object {
        public string id { get; set; }
        public string source { get; set; }
        public string name { get; set; }
        public string category { get; set; default = ""; }
        public string licence { get; set; default = ""; }
        public string designer { get; set; default = ""; }
        public GenericArray<CatalogFile> files = new GenericArray<CatalogFile> ();
        /* Instead of files: one archive. With members, they are what is checked; without, the archive is. */
        public CatalogFile? archive;
        public HashTable<string, string> members = new HashTable<string, string> (str_hash, str_equal);
        public CatalogFile? licence_file;
        public CatalogFile? preview;
    }

    public class CatalogSource : Object {
        public string id { get; set; }
        public string name { get; set; }
    }

    public class Catalog : Object {
        /* Downloads come from nowhere else, whatever the catalog says */
        private const string[] HOSTS = {
            "raw.githubusercontent.com", "github.com", "gitlab.com"
        };

        public string generated { get; private set; default = ""; }
        public GenericArray<CatalogSource> sources = new GenericArray<CatalogSource> ();
        public GenericArray<CatalogFamily> families = new GenericArray<CatalogFamily> ();
        public GenericArray<CatalogFamily> popular = new GenericArray<CatalogFamily> ();

        public static bool allowed (string url) {
            try {
                var uri = Uri.parse (url, UriFlags.NONE);
                return uri.get_scheme () == "https" && uri.get_host () in HOSTS && uri.get_port () == -1
                       && uri.get_userinfo () == null;
            } catch (UriError e) {
                return false;
            }
        }

        public static Catalog parse (string json) throws Error {
            var root = Json.from_string (json);
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT
                || root.get_object ().get_int_member_with_default ("version", 0) != 1) {
                throw new FontError.DOWNLOAD (_("The font catalog can’t be read"));
            }
            var object = root.get_object ();
            var catalog = new Catalog ();
            catalog.generated = object.get_string_member_with_default ("generated", "");

            foreach (var node in array (object, "sources")) {
                var source = node.get_object ();
                catalog.sources.add (new CatalogSource () {
                    id = text (source, "id"), name = text (source, "name")
                });
            }

            var by_id = new HashTable<string, CatalogFamily> (str_hash, str_equal);
            foreach (var node in array (object, "families")) {
                var entry = node.get_object ();
                var family = new CatalogFamily () {
                    id = text (entry, "id"), source = text (entry, "source"), name = text (entry, "name"),
                    category = text (entry, "category"), licence = text (entry, "licence"),
                    designer = text (entry, "designer")
                };
                foreach (var file_node in array (entry, "files")) {
                    var file = read_file (file_node.get_object ());
                    if (file != null) {
                        family.files.add (file);
                    }
                }
                family.archive = member_file (entry, "archive");
                family.licence_file = member_file (entry, "licence_file");
                family.preview = member_file (entry, "preview");
                if (entry.has_member ("members")) {
                    entry.get_object_member ("members").foreach_member ((o, path, hash) => {
                        family.members[path] = hash.get_string ();
                    });
                }
                if (family.name == "" || (family.files.length == 0 && family.archive == null)) {
                    continue;
                }
                catalog.families.add (family);
                by_id[family.id] = family;
            }
            catalog.families.sort ((a, b) => a.name.collate (b.name));

            foreach (var node in array (object, "popular")) {
                var family = by_id[node.get_string ()];
                if (family != null) {
                    catalog.popular.add (family);
                }
            }
            return catalog;
        }

        private static List<unowned Json.Node> array (Json.Object object, string name) {
            return object.has_member (name) ? object.get_array_member (name).get_elements ()
                                            : new List<unowned Json.Node> ();
        }

        private static string text (Json.Object object, string name) {
            return object.get_string_member_with_default (name, "");
        }

        private static CatalogFile? member_file (Json.Object object, string name) {
            return object.has_member (name) ? read_file (object.get_object_member (name)) : null;
        }

        /* Null for a file that could not be checked or comes from somewhere else */
        private static CatalogFile? read_file (Json.Object object) {
            var file = new CatalogFile () {
                name = text (object, "name"), url = text (object, "url"), hash = text (object, "hash")
            };
            return allowed (file.url) ? file : null;
        }
    }
}
