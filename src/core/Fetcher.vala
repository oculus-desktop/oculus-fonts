/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Downloads catalog entries and checks each file against the hash the catalog pins */
namespace Fonts {
    /* What was downloaded, in a folder of its own */
    public class Download : Object {
        public GenericArray<string> fonts = new GenericArray<string> ();
        public GenericArray<string> licences = new GenericArray<string> ();
    }

    public class Fetcher : Object {
        private const int64 MAX_ARCHIVE_BYTES = 512 * 1024 * 1024;

        public string cache { get; construct; }
        private Soup.Session session = new Soup.Session () { timeout = 60, user_agent = "oculus-fonts" };

        public Fetcher (string cache) {
            Object (cache: cache);
        }

        public static bool matches (Bytes data, string hash) {
            unowned var bytes = data.get_data ();
            if (hash.has_prefix ("sha256:")) {
                return Checksum.compute_for_data (ChecksumType.SHA256, bytes) == hash.substring (7);
            }
            if (hash.has_prefix ("git:")) {
                var sum = new Checksum (ChecksumType.SHA1);
                var header = "blob %d".printf (bytes.length);
                sum.update (header.data, header.length);
                sum.update ({ 0 }, 1);
                sum.update (bytes, bytes.length);
                return sum.get_string () == hash.substring (4);
            }
            return false;
        }

        public async Bytes get_bytes (string url, int64 limit, Cancellable? cancellable,
                                      FileProgressCallback? progress = null) throws Error {
            var message = new Soup.Message ("GET", url);
            var stream = yield session.send_async (message, Priority.DEFAULT, cancellable);
            // A redirect must not leave HTTPS
            if (message.status_code != 200 || message.uri.get_scheme () != "https") {
                throw new FontError.DOWNLOAD (_("The download failed (%u)"), message.status_code);
            }
            var total = message.response_headers.get_content_length ();
            var out = new MemoryOutputStream.resizable ();
            int64 done = 0;
            while (true) {
                var chunk = yield stream.read_bytes_async (65536, Priority.DEFAULT, cancellable);
                if (chunk.length == 0) {
                    break;
                }
                done += chunk.length;
                if (done > limit) {
                    throw new FontError.TOO_LARGE (_("The download is too large"));
                }
                out.write_all (chunk.get_data (), null);
                if (progress != null) {
                    progress (done, total);
                }
            }
            out.close ();
            return out.steal_as_bytes ();
        }

        private async Bytes get_checked (CatalogFile file, int64 limit, Cancellable? cancellable,
                                         FileProgressCallback? progress = null) throws Error {
            var data = yield get_bytes (file.url, limit, cancellable, progress);
            if (file.hash != "" && !matches (data, file.hash)) {
                throw new FontError.DOWNLOAD (_("The downloaded file is not the one expected"));
            }
            return data;
        }

        /* The one face a family is previewed with, kept in the cache */
        public async string? preview (CatalogFamily family, Cancellable? cancellable) throws Error {
            var file = family.preview;
            if (file == null || file.hash == "") {
                return null;
            }
            var path = Path.build_filename (cache, "previews", FontFile.safe_name (file.hash, "preview"));
            if (!FileUtils.test (path, FileTest.EXISTS)) {
                var data = yield get_checked (file, MAX_FONT_BYTES, cancellable);
                write (path, data);
            }
            return path;
        }

        public async Download fetch (CatalogFamily family, string directory, Cancellable? cancellable,
                                     FileProgressCallback? progress = null) throws Error {
            var download = new Download ();
            if (family.archive != null) {
                if (family.archive.hash == "" && family.members.size () == 0) {
                    throw new FontError.DOWNLOAD (_("This download can’t be checked"));
                }
                var data = yield get_checked (family.members.size () > 0 ? unchecked_copy (family.archive)
                                                                         : family.archive,
                                              MAX_ARCHIVE_BYTES, cancellable, progress);
                unpack (data, family, directory, download);
            } else {
                for (uint i = 0; i < family.files.length; i++) {
                    var file = family.files[i];
                    if (file.hash == "") {
                        throw new FontError.DOWNLOAD (_("This download can’t be checked"));
                    }
                    var data = yield get_checked (file, MAX_FONT_BYTES, cancellable);
                    var path = Path.build_filename (directory, FontFile.safe_name (file.name, "font%u".printf (i)));
                    write (path, data);
                    download.fonts.add (path);
                    if (progress != null) {
                        progress (i + 1, family.files.length);
                    }
                }
            }
            if (download.fonts.length == 0) {
                throw new FontError.DOWNLOAD (_("The download holds no fonts"));
            }
            if (family.licence_file != null) {
                var data = yield get_checked (family.licence_file, 1024 * 1024, cancellable);
                var path = Path.build_filename (directory,
                                                FontFile.safe_name (family.licence_file.name, "LICENSE.txt"));
                write (path, data);
                download.licences.add (path);
            }
            return download;
        }

        /* Archives that forges make on demand don't stay byte for byte the same: their members are checked instead */
        private static CatalogFile unchecked_copy (CatalogFile file) {
            return new CatalogFile () { name = file.name, url = file.url };
        }

        /* Only the fonts and licences are taken out, and each lands directly in `directory` */
        public static void unpack (Bytes data, CatalogFamily family, string directory, Download download)
            throws Error {
            var archive = new Archive.Read ();
            archive.support_format_all ();
            archive.support_filter_all ();
            if (archive.open_memory (data.get_data ()) != Archive.Result.OK) {
                throw new FontError.DOWNLOAD (_("The download can’t be unpacked"));
            }
            unowned Archive.Entry entry;
            int64 total = 0;
            while (archive.next_header (out entry) == Archive.Result.OK) {
                var path = entry.pathname ();
                if (Posix.S_ISREG (entry.mode ()) == false || path == null) {
                    continue;
                }
                var lower = path.down ();
                var font = lower.has_suffix (".ttf") || lower.has_suffix (".otf") || lower.has_suffix (".ttc");
                var base_name = Path.get_basename (lower);
                var licence = base_name.has_prefix ("license") || base_name.has_prefix ("licence")
                              || base_name.has_prefix ("ofl") || base_name.has_prefix ("open font license")
                              || base_name.has_prefix ("copying");
                if (!font && !licence) {
                    continue;
                }
                string? expected = null;
                if (font && family.members.size () > 0) {
                    // Forge archives put everything in a folder named for the commit
                    var slash = path.index_of ("/");
                    expected = family.members[path] ?? (slash >= 0 ? family.members[path.substring (slash + 1)] : null);
                    if (expected == null) {
                        continue;
                    }
                }
                var out = new ByteArray ();
                var buffer = new uint8[65536];
                ssize_t read;
                while ((read = (ssize_t) archive.read_data (buffer)) > 0) {
                    total += read;
                    if (out.len + read > MAX_FONT_BYTES || total > MAX_ARCHIVE_BYTES * 4) {
                        throw new FontError.TOO_LARGE (_("The download is too large"));
                    }
                    out.append (buffer[0:read]);
                }
                if (read < 0) {
                    throw new FontError.DOWNLOAD (_("The download can’t be unpacked"));
                }
                var bytes = ByteArray.free_to_bytes ((owned) out);
                if (expected != null && !matches (bytes, expected)) {
                    throw new FontError.DOWNLOAD (_("The downloaded file is not the one expected"));
                }
                var target = Path.build_filename (directory, FontFile.safe_name (Path.get_basename (path), "font"));
                write (target, bytes);
                if (font) {
                    download.fonts.add (target);
                } else {
                    download.licences.add (target);
                }
            }
        }

        private static void write (string path, Bytes data) throws Error {
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            FileUtils.set_data (path, data.get_data ());
        }
    }
}
