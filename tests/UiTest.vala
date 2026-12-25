/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The app's window driven like a person would, with its own folders, its own bus, a stand-in for oculus-fontsd and
 * a stand-in for the network monitor: nothing here reaches the computer's fonts, services or network. */

using Fonts;

private class FakeNetwork : Object, Initable, NetworkMonitor {
    public static FakeNetwork? instance;
    private bool up = false;

    public bool network_available { get { return up; } }
    public bool network_metered { get { return false; } }
    // The default is named: without it valac gives 0, which is no value of this enum
    public NetworkConnectivity connectivity { get; default = NetworkConnectivity.LOCAL; }

    construct {
        instance = this;
    }

    public void set_up (bool value) {
        up = value;
        network_changed (value);
    }

    public bool init (Cancellable? cancellable = null) throws Error {
        return true;
    }

    public bool can_reach (SocketConnectable connectable, Cancellable? cancellable = null) throws Error {
        return false;
    }

    public async bool can_reach_async (SocketConnectable connectable, Cancellable? cancellable = null) throws Error {
        return false;
    }
}

[DBus (name = "com.oculusdesktop.Fonts1")]
public class FakeService : Object {
    internal string[] received = {};
    internal uint64 bytes = 0;
    internal string[] removed = {};
    internal bool deny = false;
    internal bool fail = false;

    public void install (UnixInputStream bundle, string[] names, uint64[] sizes) throws Error {
        if (deny) {
            throw new DBusError.ACCESS_DENIED ("Not allowed");
        }
        if (fail) {
            throw new IOError.FAILED ("The disk is full");
        }
        received = names;
        bytes = 0;
        foreach (var size in sizes) {
            bytes += size;
        }
    }

    public void remove (string id) throws Error {
        if (fail) {
            throw new IOError.FAILED ("The disk is full");
        }
        removed += id;
    }
}

/* Kept until the process ends: letting go of it would wait for connections that are never dropped */
private TestDBus? test_bus = null;
private Fonts.Application app;
private FakeService service;
private string root;
private string data_home;
private string cache_home;
private string sans_regular;
private string sans_bold;
private string mono;

private string find_font (string name) {
    foreach (unowned var folder in new string[] {
        "/usr/share/fonts/liberation-sans-fonts", "/usr/share/fonts/liberation-mono-fonts",
        "/usr/share/fonts/liberation-fonts", "/usr/share/fonts/liberation"
    }) {
        var path = Path.build_filename (folder, name);
        if (FileUtils.test (path, FileTest.EXISTS)) {
            return path;
        }
    }
    error ("No sample font %s", name);
}

private delegate bool Condition ();

private void wait_until (owned Condition condition, string what) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!condition ()) {
        if (get_monotonic_time () > deadline) {
            error ("Timed out: %s", what);
        }
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (2000);
        }
    }
}

private void settle () {
    var deadline = get_monotonic_time () + 200 * TimeSpan.MILLISECOND;
    wait_until (() => get_monotonic_time () > deadline, "settling");
}

private GenericArray<Gtk.Widget> all (Gtk.Widget from, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (from, type, found);
    return found;
}

private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

private Gtk.Widget one (Gtk.Widget from, Type type) {
    var found = all (from, type);
    assert_true (found.length > 0);
    return found[0];
}

/* Whether a label with this text is shown: on a page of a stack that is not up, it is not */
private bool shows (Gtk.Widget from, string text) {
    var widgets = all (from, typeof (Gtk.Label));
    foreach (unowned var widget in widgets.data) {
        if (((Gtk.Label) widget).label.contains (text) && widget.get_mapped ()) {
            return true;
        }
    }
    return false;
}

private Gtk.Button? button (Gtk.Widget from, string label) {
    var widgets = all (from, typeof (Gtk.Button));
    foreach (unowned var widget in widgets.data) {
        var candidate = (Gtk.Button) widget;
        if (candidate.label == label) {
            return candidate;
        }
    }
    return null;
}

/* The placeholder's button, whose words are labels inside it */
private Gtk.Button offered_button () {
    var buttons = all (pages ().get_child_by_name ("empty"), typeof (Gtk.Button));
    assert_cmpuint (buttons.length, CompareOperator.EQ, 1);
    return (Gtk.Button) buttons[0];
}

private MainWindow window () {
    return (MainWindow) app.active_window;
}

private Granite.Toast toast () {
    return (Granite.Toast) one (window (), typeof (Granite.Toast));
}

private Granite.MessageDialog? dialog () {
    foreach (unowned var toplevel in Gtk.Window.list_toplevels ()) {
        if (toplevel is Granite.MessageDialog && toplevel.visible) {
            return (Granite.MessageDialog) toplevel;
        }
    }
    return null;
}

private void go_to (string place) {
    Gtk.ListBox? sidebar = null;
    var widgets = all (window (), typeof (Gtk.ListBox));
    foreach (unowned var widget in widgets.data) {
        if (widget.has_css_class ("navigation-sidebar")) {
            sidebar = (Gtk.ListBox) widget;
        }
    }
    for (int i = 0; sidebar.get_row_at_index (i) != null; i++) {
        var row = sidebar.get_row_at_index (i);
        var labels = all (row.child, typeof (Gtk.Label));
        if (((Gtk.Label) labels[0]).label == place) {
            sidebar.select_row (row);
            row.activate ();
            settle ();
            return;
        }
    }
    error ("No place %s", place);
}

private Gtk.Stack pages () {
    var widgets = all (window (), typeof (Gtk.Stack));
    foreach (unowned var widget in widgets.data) {
        var stack = (Gtk.Stack) widget;
        if (stack.get_child_by_name ("detail") != null && stack.get_child_by_name ("empty") != null) {
            return stack;
        }
    }
    error ("No pages");
}

private Gtk.Widget detail () {
    return pages ().get_child_by_name ("detail");
}

/* The names in the list, in the order shown */
private string[] listed () {
    var view = (Gtk.ListView) one (pages ().get_child_by_name ("list"), typeof (Gtk.ListView));
    var model = view.model;
    string[] names = {};
    for (uint i = 0; i < model.get_n_items (); i++) {
        names += ((FontItem) model.get_item (i)).name;
    }
    return names;
}

private void open_listed (string name) {
    var view = (Gtk.ListView) one (pages ().get_child_by_name ("list"), typeof (Gtk.ListView));
    var names = listed ();
    for (int i = 0; i < names.length; i++) {
        if (names[i] == name) {
            view.activate (i);
            settle ();
            return;
        }
    }
    error ("%s is not listed", name);
}

private void search (string text) {
    var entry = (Gtk.SearchEntry) one (window (), typeof (Gtk.SearchEntry));
    entry.text = text;
    settle ();
}

private bool installed (string family, string file) {
    return FileUtils.test (Path.build_filename (data_home, "fonts", family, file), FileTest.EXISTS);
}

private void test_empty_library () {
    go_to ("Mine");
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "empty");
    assert_true (shows (pages (), "No Fonts of Your Own Yet"));
    assert_true (offered_button ().visible);
    assert_true (shows (offered_button (), "Install From File"));

    go_to ("Everyone");
    assert_true (shows (pages (), "No Fonts for Everyone"));
    assert_false (offered_button ().visible);

    search ("nothing like this");
    assert_true (shows (pages (), "No Fonts Found"));
    // Another place starts without the search
    go_to ("Built In");
    assert_cmpstr (((Gtk.SearchEntry) one (window (), typeof (Gtk.SearchEntry))).text, CompareOperator.EQ, "");
}

private void test_catalog_offline_and_online () {
    go_to ("Popular");
    assert_true (shows (pages (), "You’re Offline"));

    FakeNetwork.instance.set_up (true);
    settle ();
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "list");
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Offered Mono");
    // Its preview is drawn from the cache
    wait_until (() => shows (pages (), "Offered Mono · Monospace · OFL"), "the offer's row");
    assert_true (shows (pages (), "The quick brown fox"));

    go_to ("Test Source");
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Broken Preview,No Preview,Offered Mono");
    assert_true (shows (pages (), "Preview after installing"));

    search ("mono");
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Offered Mono");
    search ("");

    // Only the Google source sorts by category
    go_to ("Google Fonts");
    assert_cmpint (listed ().length, CompareOperator.EQ, 2);
    var category = (Gtk.DropDown) one (window (), typeof (Gtk.DropDown));
    assert_true (category.visible);
    category.selected = 2; // Serif
    settle ();
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Google Serif");
}

private void test_offer_detail () {
    go_to ("Test Source");
    open_listed ("Offered Mono");
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "detail");
    assert_true (shows (detail (), "A Designer · Monospace · OFL"));
    wait_until (() => shows (detail (), "The quick brown fox"), "the specimen");

    window ().activate_action ("back", null);
    open_listed ("No Preview");
    assert_true (shows (detail (), "Preview after installing"));
    // Its files have no hash, so they are refused before anything is asked of the network
    button (detail (), "For Me").clicked ();
    wait_until (() => dialog () != null, "the refusal");
    assert_true (dialog ().primary_text.contains ("No Preview"));
    assert_cmpstr (dialog ().secondary_text, CompareOperator.EQ, "This download can’t be checked");
    dialog ().response (Gtk.ResponseType.CANCEL);
    assert_true (dialog () == null);
    window ().activate_action ("back", null);
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "list");
}

private void test_files_that_are_not_fonts () {
    var bad = Path.build_filename (root, "bad.ttf");
    try {
        FileUtils.set_contents (bad, "not a font");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    app.open ({ File.new_for_path (bad) }, "");
    wait_until (() => dialog () != null, "the refusal");
    assert_true (dialog ().primary_text.contains ("bad.ttf"));
    assert_cmpstr (dialog ().secondary_text, CompareOperator.EQ, "This is not a TrueType or OpenType font");
    dialog ().response (Gtk.ResponseType.CANCEL);
    assert_cmpstr (pages ().visible_child_name, CompareOperator.NE, "detail");
}

private void test_install_uninstall_and_undo () {
    go_to ("Mine");
    app.open ({ File.new_for_path (sans_regular), File.new_for_path (sans_bold) }, "");
    settle ();
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "detail");
    assert_true (shows (detail (), "Liberation Sans"));
    assert_true (shows (detail (), "2 files"));
    assert_true (shows (detail (), "The quick brown fox"));
    assert_true (shows (detail (), "ABCDEFGHIJ"));

    button (detail (), "For Me").clicked ();
    wait_until (() => toast ().title != "", "the install");
    assert_true (button (detail (), "Uninstall") != null);
    assert_true (installed ("Liberation Sans", "LiberationSans-Regular.ttf"));
    assert_true (installed ("Liberation Sans", "LiberationSans-Bold.ttf"));
    assert_cmpstr (toast ().title, CompareOperator.EQ, "“Liberation Sans” installed");
    assert_true (shows (detail (), "2 styles"));

    var styles = (Gtk.DropDown) one (detail (), typeof (Gtk.DropDown));
    assert_true (styles.visible);
    assert_cmpstr (((Gtk.StringObject) styles.selected_item).string, CompareOperator.EQ, "Regular");
    styles.selected = 1 - styles.selected;
    settle ();
    assert_true (shows (detail (), "The quick brown fox"));

    window ().activate_action ("back", null);
    settle ();
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Liberation Sans");
    assert_true (shows (pages (), "Liberation Sans · 2 styles"));
    assert_true (shows (pages (), "Mine"));

    open_listed ("Liberation Sans");
    button (detail (), "Uninstall").clicked ();
    settle ();
    assert_false (installed ("Liberation Sans", "LiberationSans-Regular.ttf"));
    assert_cmpstr (toast ().title, CompareOperator.EQ, "“Liberation Sans” uninstalled");

    // fontconfig knows a changed folder by its time, which moves in clock ticks: wait as a person would
    Thread.usleep (1100000);
    toast ().default_action ();
    settle ();
    assert_true (installed ("Liberation Sans", "LiberationSans-Regular.ttf"));
    // Back in the library, not only on disk: the list it went back to holds it again
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "list");
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Liberation Sans");
    // A second click has nothing left to bring back
    toast ().default_action ();
    assert_true (dialog () == null);
}

/* Whether a sample in the list is drawn at this size */
private bool samples_sized (int points) {
    var view = one (pages ().get_child_by_name ("list"), typeof (Gtk.ListView));
    var labels = all (view, typeof (Gtk.Label));
    foreach (unowned var widget in labels.data) {
        var label = (Gtk.Label) widget;
        if (label.attributes != null && label.get_mapped ()
            && "size %d".printf (points * Pango.SCALE) in label.attributes.to_string ()) {
            return true;
        }
    }
    return false;
}

private void test_preview_controls () {
    go_to ("Mine");
    var entry = (Gtk.Entry) one (pages ().get_child_by_name ("list"), typeof (Gtk.Entry));
    var list = (FontList) one (window (), typeof (FontList));
    assert_cmpstr (pages ().visible_child_name, CompareOperator.EQ, "list");
    assert_cmpstr (string.joinv (",", listed ()), CompareOperator.EQ, "Liberation Sans");
    entry.text = "Sphinx of black quartz";
    wait_until (() => shows (pages (), "Sphinx of black quartz"), "the rows in the new words");
    entry.icon_press (Gtk.EntryIconPosition.SECONDARY);
    assert_cmpstr (list.sample, CompareOperator.EQ, "The quick brown fox jumps over the lazy dog");

    var scale = (Gtk.Scale) one (pages ().get_child_by_name ("list"), typeof (Gtk.Scale));
    scale.set_value (40);
    assert_cmpint (list.sample_size, CompareOperator.EQ, 40);
    wait_until (() => samples_sized (40), "the rows in the new size");
}

private void test_for_everyone () {
    app.open ({ File.new_for_path (mono) }, "");
    settle ();
    var for_everyone = button (detail (), "For Everyone…");
    assert_true (for_everyone != null);

    service.deny = true;
    for_everyone.clicked ();
    settle ();
    // Saying no to the password prompt is not an error
    assert_true (dialog () == null);

    service.deny = false;
    service.fail = true;
    button (detail (), "For Everyone…").clicked ();
    wait_until (() => dialog () != null, "the failure");
    assert_cmpstr (dialog ().secondary_text, CompareOperator.EQ, "The disk is full");
    dialog ().response (Gtk.ResponseType.CANCEL);

    service.fail = false;
    button (detail (), "For Everyone…").clicked ();
    wait_until (() => service.received.length == 1, "the service");
    assert_cmpstr (service.received[0], CompareOperator.EQ, "LiberationMono-Regular.ttf");
    try {
        var size = File.new_for_path (mono).query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE)
                       .get_size ();
        assert_cmpuint ((uint) service.bytes, CompareOperator.EQ, (uint) size);
    } catch (Error e) {
        error ("%s", e.message);
    }
    settle ();
    // Not installed for this person
    assert_false (installed ("Liberation Mono", "LiberationMono-Regular.ttf"));
}

/* Fonts for everyone live in a system folder that a test can't write, so the family is described rather than found */
private void test_remove_for_everyone () {
    // A new library asks the project for a newer catalog when there is a network
    FakeNetwork.instance.set_up (false);
    var library = new Library ();
    var family = new Family ("Shared");
    foreach (unowned var file in new string[] {
        "/run/host/local-fonts/oculus-fonts/Shared/a.ttf", "/run/host/local-fonts/oculus-fonts/Shared/b.ttf",
        "/run/host/local-fonts/by-hand/c.ttf"
    }) {
        family.faces.add (new Face () { family = "Shared", style = "Regular", file = file, origin = Origin.EVERYONE });
    }
    assert_cmpstr (string.joinv (",", library.everyone_ids (family)), CompareOperator.EQ, "Shared");

    wait_until (() => library.service.available, "the service");
    var done = false;
    library.uninstall_everyone.begin (family, (object, result) => {
        try {
            library.uninstall_everyone.end (result);
        } catch (Error e) {
            error ("%s", e.message);
        }
        done = true;
    });
    wait_until (() => done, "the removal");
    assert_cmpstr (string.joinv (",", service.removed), CompareOperator.EQ, "Shared");
}

/* Before the service has answered, or without one, there is only the person's own install */
private void test_without_service () {
    FakeNetwork.instance.set_up (false);
    var library = new Library ();
    var page = new DetailPage (library);
    string? name = null;
    page.installed.connect ((installed_name) => name = installed_name);
    try {
        page.show_files ({ mono }, "Sample");
    } catch (Error e) {
        error ("%s", e.message);
    }
    var install = button (page, "Install");
    assert_true (install != null);
    assert_true (button (page, "For Everyone…") == null);
    install.clicked ();
    wait_until (() => name != null, "the install");
    assert_cmpstr (name, CompareOperator.EQ, "Liberation Mono");
    assert_true (installed ("Liberation Mono", "LiberationMono-Regular.ttf"));
    assert_false (page.gone);
}

private void write_fixtures () throws Error {
    uint8[] font;
    FileUtils.get_data (mono, out font);
    var hash = "sha256:" + Checksum.compute_for_data (ChecksumType.SHA256, font);
    var broken = "sha256:" + Checksum.compute_for_string (ChecksumType.SHA256, "broken");

    var cache = Path.build_filename (cache_home, "fonts");
    var previews = Path.build_filename (cache, "previews");
    DirUtils.create_with_parents (previews, 0755);
    FileUtils.set_data (Path.build_filename (previews, FontFile.safe_name (hash, "preview")), font);
    FileUtils.set_contents (Path.build_filename (previews, FontFile.safe_name (broken, "preview")), "broken");

    FileUtils.set_contents (Path.build_filename (cache, "catalog.json"), """{
      "version": 1, "generated": "2026-01-01",
      "sources": [{"id": "test", "name": "Test Source"}, {"id": "google", "name": "Google Fonts"}],
      "popular": ["test:mono"],
      "families": [
        {"id": "test:mono", "source": "test", "name": "Offered Mono", "category": "Monospace", "licence": "OFL",
         "designer": "A Designer",
         "files": [{"name": "m.ttf", "url": "https://github.com/m.ttf", "hash": "%s"}],
         "preview": {"name": "m.ttf", "url": "https://github.com/m.ttf", "hash": "%s"}},
        {"id": "test:none", "source": "test", "name": "No Preview",
         "files": [{"name": "n.ttf", "url": "https://github.com/n.ttf"}]},
        {"id": "test:broken", "source": "test", "name": "Broken Preview",
         "files": [{"name": "b.ttf", "url": "https://github.com/b.ttf"}],
         "preview": {"name": "b.ttf", "url": "https://github.com/b.ttf", "hash": "%s"}},
        {"id": "google:serif", "source": "google", "name": "Google Serif", "category": "Serif",
         "files": [{"name": "s.ttf", "url": "https://github.com/s.ttf"}]},
        {"id": "google:sans", "source": "google", "name": "Google Sans", "category": "Sans serif",
         "files": [{"name": "s.ttf", "url": "https://github.com/s.ttf"}]}
      ]}""".printf (hash, hash, broken));
}

public int main (string[] args) {
    Test.init (ref args);
    if (Environment.get_variable ("DISPLAY") == null && Environment.get_variable ("WAYLAND_DISPLAY") == null) {
        return 77;
    }

    // Everything the app reads or writes is in here; set before GLib looks any of it up
    try {
        root = DirUtils.make_tmp ("fonts-ui-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    data_home = Path.build_filename (root, "data");
    cache_home = Path.build_filename (root, "cache");
    Environment.set_variable ("HOME", Path.build_filename (root, "home"), true);
    Environment.set_variable ("HOST_XDG_DATA_HOME", data_home, true);
    Environment.set_variable ("XDG_DATA_HOME", data_home, true);
    Environment.set_variable ("XDG_CACHE_HOME", cache_home, true);
    Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (root, "config"), true);
    Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    Environment.set_variable ("GIO_USE_NETWORK_MONITOR", "fake", true);
    Environment.set_variable ("GDK_DEBUG", "no-portals", true);
    Environment.set_variable ("LANGUAGE", "en", true);

    // Granite warns that the private bus has no settings portal; a critical is still a failure
    Log.set_always_fatal (LogLevelFlags.LEVEL_CRITICAL);

    IOExtensionPoint.register ("gio-network-monitor");
    IOExtensionPoint.implement ("gio-network-monitor", typeof (FakeNetwork), "fake", 1000);

    // One private bus stands for both the session's and the system's
    var services = Path.build_filename (root, "services");
    DirUtils.create_with_parents (services, 0755);
    try {
        FileUtils.set_contents (Path.build_filename (services, "com.oculusdesktop.Fonts1.service"),
                                "[D-BUS Service]\nName=com.oculusdesktop.Fonts1\nExec=/bin/false\n");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    test_bus = new TestDBus (TestDBusFlags.NONE);
    test_bus.add_service_dir (services);
    // Starting a test bus forgets the display
    var x11 = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    test_bus.up ();
    if (x11 != null) {
        Environment.set_variable ("DISPLAY", x11, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);

    sans_regular = find_font ("LiberationSans-Regular.ttf");
    sans_bold = find_font ("LiberationSans-Bold.ttf");
    mono = find_font ("LiberationMono-Regular.ttf");

    int status = 1;
    try {
        write_fixtures ();

        var connection = GLib.Bus.get_sync (BusType.SYSTEM);
        connection.exit_on_close = false;
        service = new FakeService ();
        connection.register_object ("/com/oculusdesktop/Fonts1", service);
        connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                              new Variant ("(su)", "com.oculusdesktop.Fonts1", 0), null, DBusCallFlags.NONE, -1);

        Test.add_func ("/ui/empty-library", test_empty_library);
        Test.add_func ("/ui/catalog", test_catalog_offline_and_online);
        Test.add_func ("/ui/offer", test_offer_detail);
        Test.add_func ("/ui/not-a-font", test_files_that_are_not_fonts);
        Test.add_func ("/ui/install-uninstall-undo", test_install_uninstall_and_undo);
        Test.add_func ("/ui/preview-controls", test_preview_controls);
        Test.add_func ("/ui/for-everyone", test_for_everyone);
        Test.add_func ("/ui/remove-for-everyone", test_remove_for_everyone);
        Test.add_func ("/ui/without-service", test_without_service);

        app = new Fonts.Application ();
        app.activate.connect_after (() => {
            if (app.get_data<bool> ("tested")) {
                return;
            }
            app.set_data<bool> ("tested", true);
            Idle.add (() => {
                // The window has been up and the catalog read before anything is asked of it
                wait_until (() => shows (window (), "Test Source"), "the catalog");
                status = Test.run ();
                app.quit ();
                return Source.REMOVE;
            });
        });
        app.run ({ "fonts-ui-test" });
        // Closing Fonts forgets what was removed
        assert_false (FileUtils.test (Path.build_filename (cache_home, "fonts", "removed"), FileTest.EXISTS));
    } catch (Error e) {
        error ("%s", e.message);
    }

    test_bus.stop ();
    delete_tree (File.new_for_path (root));
    return status;
}
