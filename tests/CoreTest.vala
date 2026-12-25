/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

using Fonts;

/* Any TrueType font of the SDK will do as a fixture */
private string sample_font () {
    foreach (unowned var path in new string[] {
        "/usr/share/fonts/liberation-fonts/LiberationSans-Regular.ttf",
        "/usr/share/fonts/liberation/LiberationSans-Regular.ttf",
        "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Regular.ttf",
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf"
    }) {
        if (FileUtils.test (path, FileTest.EXISTS)) {
            return path;
        }
    }
    Test.message ("No sample font");
    assert_not_reached ();
}

/* Each case's own folder, removed afterwards */
private string scratch;

private void set_up (void* fixture) {
    try {
        scratch = DirUtils.make_tmp ("fonts-test-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

private void tear_down (void* fixture) {
    try {
        new Subprocess (SubprocessFlags.NONE, "rm", "-rf", scratch).wait_check ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void test_install_and_remove (void* fixture) {
    try {
        var root = scratch;
        var folder = Path.build_filename (root, "fonts");
        var store = new UserStore (folder, Path.build_filename (root, "trash"));
        var installed = store.install ({ sample_font () });
        assert_cmpint (installed.length, CompareOperator.EQ, 1);

        var inventory = new Inventory ({ new FontRoot (folder, Origin.MINE, folder) });
        inventory.load ();
        var families = inventory.list (Origin.MINE);
        assert_cmpint (families.length, CompareOperator.EQ, 1);
        assert_true (inventory.has_character (families[0].regular (), 'A'));
        assert_false (families[0].also_built_in);

        var removal = store.remove (installed);
        inventory.load ();
        assert_cmpint (inventory.list ().length, CompareOperator.EQ, 0);
        // fontconfig knows a changed folder by its time, which moves in clock ticks: without a wait it can read the
        // folder as it was a moment ago
        Thread.usleep (1100000);
        store.undo (removal);
        inventory.load ();
        assert_cmpint (inventory.list ().length, CompareOperator.EQ, 1);
        store.empty_trash ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void test_refusals (void* fixture) {
    var root = scratch;
    var store = new UserStore (Path.build_filename (root, "fonts"), Path.build_filename (root, "trash"));
    var bad = Path.build_filename (root, "bad.ttf");
    try {
        FileUtils.set_contents (bad, "not a font at all");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    try {
        store.install ({ sample_font (), bad });
        assert_not_reached ();
    } catch (Error e) {
        assert_true (e is FontError.NOT_A_FONT);
    }
    // Nothing is copied when one file is refused
    assert_false (FileUtils.test (store.folder, FileTest.EXISTS));
    foreach (unowned var path in new string[] { bad, store.folder + "/../bad.ttf" }) {
        try {
            store.remove ({ path });
            assert_not_reached ();
        } catch (Error e) {
            assert_true (e is FontError.NOT_OURS);
        }
    }
    assert_true (FileUtils.test (bad, FileTest.EXISTS));
    assert_cmpstr (FontFile.safe_name ("../../etc/passwd", "x"), CompareOperator.EQ, "_.._etc_passwd");
}

private void test_catalog (void* fixture) {
    try {
        var catalog = Catalog.parse ("""{"version": 1, "sources": [{"id": "g", "name": "G"}],
            "popular": ["g:a", "g:gone"],
            "families": [
              {"id": "g:a", "source": "g", "name": "A",
               "files": [{"name": "a.ttf", "url": "https://github.com/a.ttf", "hash": "git:0"}]},
              {"id": "g:b", "source": "g", "name": "B",
               "files": [{"name": "b.ttf", "url": "https://example.com/b.ttf", "hash": "git:0"}]}
            ]}""");
        assert_cmpint (catalog.families.length, CompareOperator.EQ, 1);
        assert_cmpint (catalog.popular.length, CompareOperator.EQ, 1);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_false (Catalog.allowed ("http://github.com/a"));
    assert_false (Catalog.allowed ("https://github.com.example.com/a"));
    assert_false (Catalog.allowed ("https://user@github.com/a"));
    // git hash-object of "hello\n"
    assert_true (Fetcher.matches (new Bytes ("hello\n".data), "git:ce013625030ba8dba906f756967f9e9ca394464a"));
}

private void test_unpack (void* fixture) {
    try {
        var root = scratch;
        uint8[] font;
        FileUtils.get_data (sample_font (), out font);
        var zip = Path.build_filename (root, "font.zip");
        var writer = new Archive.Write ();
        writer.set_format_zip ();
        writer.open_filename (zip);
        foreach (unowned var name in new string[] { "repo-abc/fonts/A.ttf", "repo-abc/OFL.txt",
                                                    "repo-abc/build.sh", "repo-abc/../../B.ttf" }) {
            var entry = new Archive.Entry ();
            entry.set_pathname (name);
            entry.set_size (font.length);
            entry.set_filetype (Posix.S_IFREG);
            entry.set_perm (0644);
            writer.write_header (entry);
            writer.write_data (font);
            writer.finish_entry ();
        }
        writer.close ();
        uint8[] packed;
        FileUtils.get_data (zip, out packed);

        var family = new CatalogFamily ();
        family.members["fonts/A.ttf"] = "sha256:" + Checksum.compute_for_data (ChecksumType.SHA256, font);
        var download = new Download ();
        var out_dir = Path.build_filename (root, "out");
        Fetcher.unpack (new Bytes (packed), family, out_dir, download);
        assert_cmpint (download.fonts.length, CompareOperator.EQ, 1);
        assert_cmpstr (download.fonts[0], CompareOperator.EQ, Path.build_filename (out_dir, "A.ttf"));
        assert_cmpint (download.licences.length, CompareOperator.EQ, 1);
        assert_false (FileUtils.test (Path.build_filename (root, "B.ttf"), FileTest.EXISTS));
    } catch (Error e) {
        error ("%s", e.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    var suite = new TestSuite ("fonts");
    suite.add (new TestCase ("install-and-remove", set_up, test_install_and_remove, tear_down));
    suite.add (new TestCase ("refusals", set_up, test_refusals, tear_down));
    suite.add (new TestCase ("catalog", set_up, test_catalog, tear_down));
    suite.add (new TestCase ("unpack", set_up, test_unpack, tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
