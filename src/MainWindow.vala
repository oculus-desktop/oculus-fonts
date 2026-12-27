/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

private class Fonts.Place : Gtk.ListBoxRow {
    /* "all", "mine", "everyone", "built-in", "popular" or a catalog source */
    public string id { get; construct; }
    public string label_text { get; construct; }
    public bool online { get; construct; }

    public Place (string id, string label_text, string icon, bool online = false) {
        Object (id: id, label_text: label_text, online: online);
        var box = new Gtk.Box (HORIZONTAL, 6);
        box.append (new Gtk.Image.from_icon_name (icon));
        box.append (new Gtk.Label (label_text) { xalign = 0, ellipsize = END });
        child = box;
    }
}

public class Fonts.MainWindow : Gtk.ApplicationWindow {
    private Library library;

    private Gtk.ListBox sidebar;
    private Gtk.SearchEntry search;
    private Gtk.DropDown category;
    private Gtk.Stack header_stack;
    private Granite.BackButton back_button;
    private Gtk.Stack stack;
    private FontList list;
    private DetailPage detail;
    private Gtk.Entry sample_entry;
    private Granite.Placeholder placeholder;
    private Gtk.Button placeholder_install;
    private Granite.Toast toast;
    private bool filling = false;
    private string shown_place = "all";
    private Removal? last_removal;

    public MainWindow (Gtk.Application application, Library library) {
        Object (application: application, title: _("Fonts"), default_width: 960, default_height: 640);
        this.library = library;
        build ();
        library.changed.connect (on_changed);
        library.catalog_changed.connect (() => {
            fill_sidebar ();
            show_place ();
        });
        library.service.notify["available"].connect (() => detail.refresh ());
        NetworkMonitor.get_default ().network_changed.connect (() => show_place ());
        fill_sidebar ();
    }

    private void build () {
        sidebar = new Gtk.ListBox ();
        sidebar.add_css_class ("navigation-sidebar");
        sidebar.set_header_func ((row, before) => {
            var place = (Place) row;
            if (place.online && (before == null || !((Place) before).online)) {
                row.set_header (new Granite.HeaderLabel (_("Get More")));
            } else {
                row.set_header (null);
            }
        });
        sidebar.row_selected.connect (() => {
            // Rebuilding the sidebar (a newer catalog arrived) must not turn the page
            var place = sidebar.get_selected_row () as Place;
            // GTK also reports the row already shown, as the window first appears
            if (filling || place == null || place.id == shown_place) {
                return;
            }
            stack.visible_child_name = "list";
            search.text = "";
            category.selected = 0;
            show_place ();
        });
        // Clicking the place you are in goes back to its list
        sidebar.row_activated.connect (() => {
            stack.visible_child_name = "list";
            show_place ();
        });

        var sidebar_header = new Gtk.HeaderBar () {
            title_widget = new Gtk.Label ("") { visible = false }
        };
        follow_window_controls (sidebar_header, START);
        var sidebar_box = new Gtk.Box (VERTICAL, 0);
        sidebar_box.add_css_class ("sidebar");
        sidebar_box.append (sidebar_header);
        sidebar_box.append (new Gtk.ScrolledWindow () { child = sidebar, vexpand = true, hscrollbar_policy = NEVER });

        search = new Gtk.SearchEntry () { placeholder_text = _("Search fonts"), hexpand = true };
        search.search_changed.connect (show_place);
        search.set_key_capture_widget (this);

        string[] categories = {
            _("All Categories"), _("Sans serif"), _("Serif"), _("Display"), _("Handwriting"), _("Monospace")
        };
        category = new Gtk.DropDown.from_strings (categories) { tooltip_text = _("Category") };
        category.notify["selected"].connect (show_place);

        var install_button = new Gtk.Button.from_icon_name ("document-import") {
            tooltip_markup = Granite.markup_accel_tooltip ({ "<Control>o" }, _("Install From File…")),
            action_name = "win.install-from-file"
        };
        ((Gtk.Image) install_button.child).icon_size = LARGE;

        var search_box = new Gtk.Box (HORIZONTAL, 6) { hexpand = true };
        search_box.append (install_button);
        search_box.append (search);
        search_box.append (category);

        back_button = new Granite.BackButton (_("All Fonts")) { action_name = "win.back", halign = START };

        header_stack = new Gtk.Stack () { hexpand = true, hhomogeneous = false };
        header_stack.add_named (search_box, "list");
        header_stack.add_named (back_button, "detail");

        var header = new Gtk.HeaderBar () {
            title_widget = header_stack
        };
        follow_window_controls (header, END);

        list = new FontList (library);
        list.sample = _("The quick brown fox jumps over the lazy dog");
        list.chosen.connect (open_item);

        sample_entry = new Gtk.Entry () {
            text = list.sample, hexpand = true, tooltip_text = _("Preview text"),
            secondary_icon_name = "edit-clear-symbolic"
        };
        sample_entry.icon_press.connect (() => sample_entry.text = _("The quick brown fox jumps over the lazy dog"));
        sample_entry.changed.connect (() => list.sample = sample_entry.text);

        var size = new Gtk.Scale.with_range (HORIZONTAL, 12, 72, 1) {
            tooltip_text = _("Preview size"), width_request = 140
        };
        size.set_value (list.sample_size);
        size.value_changed.connect (() => list.sample_size = (int) size.get_value ());

        var sample_bar = new Gtk.Box (HORIZONTAL, 12) {
            margin_top = 9, margin_bottom = 9, margin_start = 12, margin_end = 12
        };
        sample_bar.append (sample_entry);
        sample_bar.append (size);

        var list_page = new Gtk.Box (VERTICAL, 0);
        list_page.append (sample_bar);
        list_page.append (new Gtk.Separator (HORIZONTAL));
        list_page.append (list);

        detail = new DetailPage (library);
        detail.failed.connect (show_error);
        detail.removed.connect (offer_undo);
        detail.installed.connect ((name) => show_toast (_("“%s” installed").printf (name), null));

        placeholder = new Granite.Placeholder ("");
        placeholder_install = placeholder.append_button (
            new ThemedIcon ("document-import"), _("Install From File"), _("Or drop font files onto this window."));
        placeholder_install.clicked.connect (choose_files);

        stack = new Gtk.Stack () { vexpand = true };
        stack.add_named (list_page, "list");
        stack.add_named (detail, "detail");
        stack.add_named (placeholder, "empty");
        stack.notify["visible-child-name"].connect (() => {
            var in_detail = stack.visible_child_name == "detail";
            header_stack.visible_child_name = in_detail ? "detail" : "list";
            ((SimpleAction) lookup_action ("back")).set_enabled (in_detail);
        });

        toast = new Granite.Toast ("");
        toast.default_action.connect (() => {
            if (last_removal == null) {
                return;
            }
            try {
                library.undo (last_removal);
                last_removal = null;
                detail.refresh ();
            } catch (Error e) {
                show_error (_("The font could not be brought back"), e.message);
            }
        });
        var overlay = new Gtk.Overlay () { child = stack };
        overlay.add_overlay (toast);

        var content = new Gtk.Box (VERTICAL, 0);
        content.add_css_class ("view");
        content.append (header);
        content.append (overlay);
        // A flat window, which Stained Glass turns to glass
        Marble.Flat.sidebar (sidebar_box);
        Marble.Flat.page (content);
        overlay.add_css_class (Granite.STYLE_CLASS_BACKGROUND);

        var paned = new Gtk.Paned (HORIZONTAL) {
            start_child = sidebar_box, end_child = content,
            resize_start_child = false, shrink_start_child = false, shrink_end_child = false,
            position = 200
        };
        child = paned;
        // The two header bars are the title bar
        titlebar = new Gtk.Grid () { visible = false };

        var back = new SimpleAction ("back", null);
        back.activate.connect (() => {
            stack.visible_child_name = "list";
            show_place ();
        });
        back.set_enabled (false);
        add_action (back);

        var find = new SimpleAction ("search", null);
        find.activate.connect (() => search.grab_focus ());
        add_action (find);

        var from_file = new SimpleAction ("install-from-file", null);
        from_file.activate.connect (choose_files);
        add_action (from_file);

        var drop = new Gtk.DropTarget (typeof (Gdk.FileList), COPY);
        drop.drop.connect ((value) => {
            File[] files = {};
            foreach (unowned var file in ((Gdk.FileList) value.get_boxed ()).get_files ()) {
                files += file;
            }
            show_files (files);
            return true;
        });
        ((Gtk.Widget) this).add_controller (drop);
    }

    private void fill_sidebar () {
        filling = true;
        var selected = sidebar.get_selected_row () as Place;
        var keep = selected == null ? "all" : selected.id;
        Gtk.Widget? row;
        while ((row = sidebar.get_row_at_index (0)) != null) {
            sidebar.remove (row);
        }

        Place[] places = {
            new Place ("all", _("All Fonts"), "font-x-generic-symbolic"),
            new Place ("mine", _("Mine"), "avatar-default-symbolic"),
            new Place ("everyone", _("Everyone"), "system-users-symbolic"),
            new Place ("built-in", _("Built In"), "computer-symbolic")
        };
        if (library.catalog.families.length > 0) {
            places += new Place ("popular", _("Popular"), "starred-symbolic", true);
            foreach (unowned var source in library.catalog.sources.data) {
                places += new Place (source.id, source.name, "folder-download-symbolic", true);
            }
        }
        foreach (unowned var place in places) {
            sidebar.append (place);
            if (place.id == keep) {
                sidebar.select_row (place);
            }
        }
        filling = false;
        show_place ();
    }

    private void show_place () {
        var place = sidebar.get_selected_row () as Place;
        if (place == null) {
            return;
        }
        shown_place = place.id;
        category.visible = place.id == "google";
        back_button.label = place.label_text;

        var needle = search.text.casefold ();
        var items = new GenericArray<FontItem> ();
        if (place.online) {
            string[] values = { "", "Sans serif", "Serif", "Display", "Handwriting", "Monospace" };
            var wanted = category.visible ? values[category.selected] : "";
            unowned var offers = place.id == "popular" ? library.catalog.popular : library.catalog.families;
            foreach (unowned var offer in offers.data) {
                if ((place.id == "popular" || offer.source == place.id)
                    && (wanted == "" || offer.category == wanted)
                    && (needle == "" || needle in offer.name.casefold ())) {
                    items.add (new FontItem (offer.name, null, offer));
                }
            }
        } else {
            Origin? origin = null;
            if (place.id == "mine") {
                origin = Origin.MINE;
            } else if (place.id == "everyone") {
                origin = Origin.EVERYONE;
            } else if (place.id == "built-in") {
                origin = Origin.BUILT_IN;
            }
            var families = library.inventory.list (origin);
            foreach (unowned var family in families.data) {
                if (needle == "" || needle in family.name.casefold ()) {
                    items.add (new FontItem (family.name, family, null));
                }
            }
        }
        list.show_items (items);
        if (stack.visible_child_name == "detail") {
            return;
        }

        var offline = place.online && !NetworkMonitor.get_default ().network_available;
        placeholder_install.visible = place.id == "mine" && needle == "";
        if (offline) {
            placeholder.title = _("You’re Offline");
            placeholder.description = _("Connect to the internet to get more fonts.");
            placeholder.icon = new ThemedIcon ("network-offline");
        } else if (needle != "") {
            placeholder.title = _("No Fonts Found");
            placeholder.description = _("Try another name.");
            placeholder.icon = new ThemedIcon ("edit-find");
        } else if (place.id == "everyone") {
            placeholder.title = _("No Fonts for Everyone");
            placeholder.description = _("Fonts installed for everyone on this computer appear here.");
            placeholder.icon = new ThemedIcon ("system-users");
        } else {
            placeholder.title = _("No Fonts of Your Own Yet");
            placeholder.description = _("Install a font file, or choose one under Get More.");
            placeholder.icon = new ThemedIcon ("font-x-generic");
        }
        stack.visible_child_name = offline || items.length == 0 ? "empty" : "list";
    }

    private void open_item (FontItem item) {
        detail.show_item (item, sample_entry.text);
        stack.visible_child_name = "detail";
    }

    private void on_changed () {
        if (stack.visible_child_name == "detail" && !detail.gone) {
            detail.refresh ();
        } else {
            stack.visible_child_name = "list";
            show_place ();
        }
    }

    public void show_files (File[] files) {
        string[] paths = {};
        foreach (unowned var file in files) {
            var path = file.get_path ();
            if (path != null) {
                paths += path;
            }
        }
        if (paths.length == 0) {
            return;
        }
        try {
            detail.show_files (paths, sample_entry.text);
            stack.visible_child_name = "detail";
        } catch (Error e) {
            show_error (_("“%s” can’t be installed").printf (Path.get_basename (paths[0])), e.message);
        }
    }

    private void choose_files () {
        var filter = new Gtk.FileFilter () { name = _("Fonts") };
        filter.add_mime_type ("font/ttf");
        filter.add_mime_type ("font/otf");
        filter.add_mime_type ("font/collection");
        var filters = new ListStore (typeof (Gtk.FileFilter));
        filters.append (filter);

        var dialog = new Gtk.FileDialog () { title = _("Install From File"), filters = filters, modal = true };
        dialog.open_multiple.begin (this, null, (object, result) => {
            try {
                var chosen = dialog.open_multiple.end (result);
                File[] files = {};
                for (uint i = 0; i < chosen.get_n_items (); i++) {
                    files += (File) chosen.get_item (i);
                }
                show_files (files);
            } catch (Error e) {
                if (!(e is Gtk.DialogError.DISMISSED)) {
                    show_error (_("The files could not be opened"), e.message);
                }
            }
        });
    }

    private void offer_undo (string name, Removal removal) {
        last_removal = removal;
        show_toast (_("“%s” uninstalled").printf (name), _("Undo"));
        detail.refresh ();
    }

    private void show_toast (string text, string? action) {
        toast.title = text;
        toast.set_default_action (action);
        toast.send_notification ();
    }

    private void show_error (string title, string details) {
        var dialog = new Granite.MessageDialog (title, details, new ThemedIcon ("dialog-error")) {
            transient_for = this, modal = true
        };
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
    }

    // Each header holds its own side of the person's window control layout
    private static void follow_window_controls (Gtk.HeaderBar header, Gtk.PackType side) {
        Gtk.Settings.get_default ().bind_property (
            "gtk-decoration-layout", header, "decoration-layout", BindingFlags.SYNC_CREATE,
            (binding, source, ref target) => {
                var sides = (source.get_string () ?? "").split (":", 2);
                var left = sides.length > 0 ? sides[0] : "";
                var right = sides.length > 1 ? sides[1] : "";
                target.set_string (side == Gtk.PackType.START ? left + ":" : ":" + right);
                return true;
            }
        );
    }
}
