/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* One family, or the files a person opened: specimen, characters and what can be done with it */
public class Fonts.DetailPage : Gtk.Box {
    private const string CHARACTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 "
        + "!?&@#%*()[]{}.,:;'\"“”‘’«»-–—_/\\|+−×÷=<>~^ $€£¥¢§¶©®™°µ "
        + "ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÑÒÓÔÕÖØÙÚÛÜÝÞß àáâãäåæçèéêëìíîïñòóôõöøùúûüýþÿ ĄĆĘŁŃŚŹŻČĎĚŇŘŠŤŮŽ "
        + "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ αβγδεζηθικλμνξοπρστυφχψω АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ";

    public signal void failed (string title, string details);
    public signal void removed (string name, Removal removal);
    public signal void installed (string name);

    public FontItem? item { get; private set; }
    public string title { get; private set; default = ""; }

    private Library library;
    private string[] files = {};
    private string sample = "";
    private Cancellable cancellable = new Cancellable ();

    private Gtk.Label heading;
    private Gtk.Label details;
    private Gtk.Label notice;
    private Gtk.Box actions;
    private Gtk.DropDown style_dropdown;
    private Gtk.Box specimen;
    private Gtk.Label characters;
    private Gtk.ProgressBar progress;

    public DetailPage (Library library) {
        this.library = library;
    }

    construct {
        orientation = VERTICAL;

        heading = new Gtk.Label (null) { xalign = 0, wrap = true, selectable = false };
        details = new Gtk.Label (null) { xalign = 0, wrap = true };
        details.add_css_class (Granite.CssClass.DIM);
        notice = new Gtk.Label (null) { xalign = 0, wrap = true };

        var titles = new Gtk.Box (VERTICAL, 3) { hexpand = true };
        titles.append (heading);
        titles.append (details);

        actions = new Gtk.Box (HORIZONTAL, 6) { valign = START };

        var top = new Gtk.Box (HORIZONTAL, 12);
        top.append (titles);
        top.append (actions);

        progress = new Gtk.ProgressBar () { visible = false };

        style_dropdown = new Gtk.DropDown (null, null) { halign = START, tooltip_text = _("Style") };
        style_dropdown.notify["selected"].connect (draw);

        specimen = new Gtk.Box (VERTICAL, 9);
        characters = new Gtk.Label (null) { xalign = 0, wrap = true, wrap_mode = CHAR, selectable = true };

        var content = new Gtk.Box (VERTICAL, 18) {
            margin_top = 18, margin_bottom = 18,
            margin_start = 18, margin_end = 18
        };
        content.append (top);
        content.append (progress);
        content.append (notice);
        content.append (style_dropdown);
        content.append (specimen);
        content.append (new Granite.HeaderLabel (_("Characters")));
        content.append (characters);

        append (new Gtk.ScrolledWindow () { child = content, vexpand = true, hscrollbar_policy = NEVER });
    }

    /* Opened from the library, and no longer installed: nothing is left to show */
    public bool gone {
        get {
            return item != null && item.offer == null && files.length == 0
                   && library.inventory.lookup (item.name) == null;
        }
    }

    public void show_item (FontItem new_item, string sample_text) {
        item = new_item;
        files = {};
        sample = sample_text;
        refresh ();
    }

    public void show_files (string[] paths, string sample_text) throws Error {
        var info = FontFile.inspect (paths[0]);
        item = new FontItem (info.family, null, null);
        files = paths;
        sample = sample_text;
        refresh ();
    }

    /* After an install or removal the same family may be somewhere else */
    public void refresh () {
        if (item == null) {
            return;
        }
        cancellable.cancel ();
        cancellable = new Cancellable ();
        progress.visible = false;

        title = item.name;
        heading.label = item.name;
        var family = library.inventory.lookup (item.name);
        var offer = item.offer;

        string[] facts = {};
        if (offer != null) {
            foreach (unowned var fact in new string[] { offer.designer, offer.category, offer.licence }) {
                if (fact != "") {
                    facts += fact;
                }
            }
        }
        if (family != null) {
            var count = family.style_names ().length;
            facts += ngettext ("%d style", "%d styles", count).printf (count);
        }
        if (files.length > 1) {
            facts += ngettext ("%d file", "%d files", files.length).printf (files.length);
        }
        details.label = string.joinv (" · ", facts);

        string[] styles = {};
        if (family != null) {
            styles = family.style_names ();
        }
        style_dropdown.model = new Gtk.StringList (styles);
        style_dropdown.visible = styles.length > 1;
        if (family != null) {
            var regular = family.regular ().style;
            for (int i = 0; i < styles.length; i++) {
                if (styles[i] == regular) {
                    style_dropdown.selected = i;
                }
            }
        }

        build_actions (family);

        if (family != null && family.also_built_in) {
            notice.label = _("Your computer also comes with this font. The copy you installed can be removed, but documents made with it may then look different.");
        } else {
            notice.label = "";
        }
        notice.visible = notice.label != "";
        draw ();
    }

    private void build_actions (Family? family) {
        Gtk.Widget? child;
        while ((child = actions.get_first_child ()) != null) {
            actions.remove (child);
        }

        if (family != null && family.has (Origin.MINE)) {
            var button = new Gtk.Button.with_label (_("Uninstall"));
            button.clicked.connect (() => {
                try {
                    var name = family.name;
                    removed (name, library.uninstall_mine (family));
                } catch (Error e) {
                    failed (_("The font could not be uninstalled"), e.message);
                }
            });
            actions.append (button);
        }

        if (family != null && library.service.available && library.everyone_ids (family).length > 0) {
            var button = new Gtk.Button.with_label (_("Uninstall for Everyone…"));
            button.clicked.connect (() => confirm_remove_everyone (family));
            actions.append (button);
        }

        if (family == null && (item.offer != null || files.length > 0)) {
            actions.append (install_button ());
        }
    }

    private Gtk.Widget install_button () {
        if (!library.service.available) {
            var button = new Gtk.Button.with_label (_("Install"));
            button.add_css_class (Granite.CssClass.SUGGESTED);
            button.clicked.connect (() => install.begin (false));
            return button;
        }

        var menu = new Gtk.Box (VERTICAL, 0);
        var popover = new Gtk.Popover () { child = menu, has_arrow = false, halign = END };
        popover.add_css_class ("menu");
        foreach (var everyone in new bool[] { false, true }) {
            var choice = new Gtk.Button.with_label (everyone ? _("For Everyone…") : _("For Me"));
            choice.add_css_class ("flat");
            ((Gtk.Label) choice.child).xalign = 0;
            var for_everyone = everyone;
            choice.clicked.connect (() => {
                popover.popdown ();
                install.begin (for_everyone);
            });
            menu.append (choice);
        }

        var button = new Gtk.MenuButton () { label = _("Install"), popover = popover, always_show_arrow = true };
        button.add_css_class (Granite.CssClass.SUGGESTED);
        return button;
    }

    private async void install (bool everyone) {
        var name = item.name;
        var cancel = cancellable;
        actions.sensitive = false;
        progress.visible = true;
        progress.fraction = 0;
        try {
            if (item.offer != null) {
                yield library.install_from_catalog (item.offer, everyone, cancel, (done, total) => {
                    if (total > 0) {
                        progress.fraction = (double) done / total;
                    } else {
                        progress.pulse ();
                    }
                });
            } else {
                yield library.install (files, {}, everyone);
            }
            installed (name);
        } catch (Error e) {
            // Saying no to the password prompt is not a failure
            if (!(e is IOError.CANCELLED) && !(e is DBusError.ACCESS_DENIED)) {
                failed (_("“%s” could not be installed").printf (name), e.message);
            }
        }
        actions.sensitive = true;
        refresh ();
    }

    private void confirm_remove_everyone (Family family) {
        var dialog = new Granite.MessageDialog (
            _("Uninstall “%s” for everyone?").printf (family.name),
            _("Documents that use it will look different for every person on this computer."),
            new ThemedIcon ("dialog-warning"), Gtk.ButtonsType.CANCEL
        ) { transient_for = (Gtk.Window) get_root (), modal = true };
        var confirm = dialog.add_button (_("Uninstall"), Gtk.ResponseType.ACCEPT);
        confirm.add_css_class (Granite.CssClass.DESTRUCTIVE);
        dialog.response.connect ((response) => {
            dialog.destroy ();
            if (response != Gtk.ResponseType.ACCEPT) {
                return;
            }
            library.uninstall_everyone.begin (family, (object, result) => {
                try {
                    library.uninstall_everyone.end (result);
                } catch (Error e) {
                    if (!(e is DBusError.ACCESS_DENIED)) {
                        failed (_("The font could not be uninstalled"), e.message);
                    }
                }
                refresh ();
            });
        });
        dialog.present ();
    }

    private void draw () {
        Gtk.Widget? child;
        while ((child = specimen.get_first_child ()) != null) {
            specimen.remove (child);
        }

        Pango.FontMap? map = null;
        var description = new Pango.FontDescription ();
        Face? face = null;
        var family = library.inventory.lookup (item.name);
        if (family != null) {
            map = library.installed_map;
            var styles = (Gtk.StringList) style_dropdown.model;
            var wanted = styles.get_string (style_dropdown.selected);
            foreach (unowned var candidate in family.faces.data) {
                if (candidate.style == wanted) {
                    face = candidate;
                }
            }
            description = Pango.FontDescription.from_string (
                "%s, %s".printf (family.name, wanted == null ? "" : wanted));
            description.set_family (family.name);
        } else if (files.length > 0) {
            string name;
            map = library.preview_file (files[0], out name);
            description.set_family (name);
        } else if (item.offer != null && item.offer.preview != null) {
            load_offer.begin (item.offer, cancellable);
            return;
        } else {
            var label = new Gtk.Label (_("Preview after installing")) { xalign = 0 };
            label.add_css_class (Granite.CssClass.DIM);
            specimen.append (label);
            characters.label = "";
            return;
        }
        write (map, description, face);
        if (family == null) {
            only_held (files[0]);
        }
    }

    /* For a file that isn't installed: only what it holds, since the rest would be drawn by some other font */
    private void only_held (string path) {
        int count;
        var pattern = Fc.query_file (path, 0, null, out count);
        unowned Fc.CharSet? held = null;
        if (pattern != null && pattern.get_charset ("charset", 0, out held) == Fc.Result.Match) {
            characters.label = shown_characters ((c) => held.has_char ((uint32) c));
        }
    }

    private async void load_offer (CatalogFamily offer, Cancellable cancel) {
        try {
            var path = yield library.fetcher.preview (offer, cancel);
            if (cancel.is_cancelled () || path == null) {
                return;
            }
            string name;
            var map = library.preview_file (path, out name);
            var description = new Pango.FontDescription ();
            description.set_family (name);
            write (map, description, null);
            only_held (path);
        } catch (Error e) {
            if (!cancel.is_cancelled ()) {
                specimen.append (new Gtk.Label (_("Preview not available")) { xalign = 0 });
            }
        }
    }

    private void write (Pango.FontMap? map, Pango.FontDescription description, Face? face) {
        Gtk.Widget? child;
        while ((child = specimen.get_first_child ()) != null) {
            specimen.remove (child);
        }
        heading.set_font_map (map);
        heading.attributes = attributes (description, 32);
        var text = face != null && face.own_sample != "" ? face.own_sample : sample;
        foreach (var size in new int[] { 32, 22, 16, 11 }) {
            var label = new Gtk.Label (text) { xalign = 0, wrap = true };
            label.set_font_map (map);
            label.attributes = attributes (description, size);
            specimen.append (label);
        }

        characters.set_font_map (map);
        characters.attributes = attributes (description, 18);
        characters.label = shown_characters ((c) => face == null || library.inventory.has_character (face, c));
    }

    private delegate bool Holds (unichar character);

    private static string shown_characters (Holds holds) {
        var shown = new StringBuilder ();
        unichar c;
        for (int i = 0; CHARACTERS.get_next_char (ref i, out c);) {
            if (c == ' ' || holds (c)) {
                shown.append_unichar (c);
            }
        }
        return shown.str;
    }

    private static Pango.AttrList attributes (Pango.FontDescription description, int size) {
        var list = new Pango.AttrList ();
        list.insert (new Pango.AttrFontDesc (description));
        list.insert (new Pango.AttrSize (size * Pango.SCALE));
        list.insert (Pango.attr_insert_hyphens_new (false));
        return list;
    }
}
