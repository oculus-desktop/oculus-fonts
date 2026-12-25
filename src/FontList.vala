/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* One row: an installed family, or one the catalog offers */
public class Fonts.FontItem : Object {
    public string name { get; construct; }
    public Family? family { get; construct; }
    public CatalogFamily? offer { get; construct; }

    public FontItem (string name, Family? family, CatalogFamily? offer) {
        Object (name: name, family: family, offer: offer);
    }
}

/* The list of families, each written in its own face. Rows are recycled, and a preview is downloaded only for a row
 * that is on screen. */
public class Fonts.FontList : Gtk.Box {
    public signal void chosen (FontItem item);

    public string sample { get; set; default = ""; }
    public int sample_size { get; set; default = 24; }

    private Library library;
    private ListStore store = new ListStore (typeof (FontItem));
    private Gtk.ListView view;

    public FontList (Library library) {
        this.library = library;
    }

    construct {
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((object) => {
            ((Gtk.ListItem) object).child = new FontRow ();
        });
        factory.bind.connect ((object) => {
            var list_item = (Gtk.ListItem) object;
            var row = (FontRow) list_item.child;
            row.bind (library, (FontItem) list_item.item, sample, sample_size);
        });
        factory.unbind.connect ((object) => {
            ((FontRow) ((Gtk.ListItem) object).child).unbind ();
        });

        view = new Gtk.ListView (new Gtk.NoSelection (store), factory) {
            single_click_activate = true,
            show_separators = true
        };
        view.activate.connect ((position) => chosen ((FontItem) store.get_item (position)));

        append (new Gtk.ScrolledWindow () {
            child = view, hexpand = true, vexpand = true, hscrollbar_policy = NEVER
        });

        notify["sample"].connect (redraw);
        notify["sample-size"].connect (redraw);
    }

    public void show_items (GenericArray<FontItem> items) {
        var objects = new Object[items.length];
        for (int i = 0; i < items.length; i++) {
            objects[i] = items[i];
        }
        store.splice (0, store.n_items, objects);
        if (store.n_items > 0) {
            view.scroll_to (0, NONE, null);
        }
    }

    /* Every row on screen is bound again. Reporting the items as changed would not do it: GTK keeps the row it has
     * for an item that comes back. */
    public void redraw () {
        var factory = view.factory;
        view.factory = null;
        view.factory = factory;
    }
}

private class Fonts.FontRow : Gtk.Box {
    private Gtk.Label name_label;
    private Gtk.Label sample_label;
    private Gtk.Label tag_label;
    private Cancellable? cancellable;

    construct {
        name_label = new Gtk.Label (null) { xalign = 0, ellipsize = END };
        name_label.add_css_class (Granite.CssClass.DIM);
        sample_label = new Gtk.Label (null) { xalign = 0, ellipsize = END, single_line_mode = true };
        tag_label = new Gtk.Label (null) { valign = CENTER };
        tag_label.add_css_class (Granite.CssClass.DIM);

        var text = new Gtk.Box (VERTICAL, 3) { hexpand = true };
        text.append (name_label);
        text.append (sample_label);

        margin_top = margin_bottom = 9;
        margin_start = margin_end = 12;
        spacing = 12;
        append (text);
        append (tag_label);
    }

    public void bind (Library library, FontItem item, string sample, int size) {
        sample_label.label = sample;
        var attributes = new Pango.AttrList ();
        attributes.insert (new Pango.AttrSize (size * Pango.SCALE));
        sample_label.attributes = attributes;
        sample_label.set_font_map (null);

        if (item.family != null) {
            var family = item.family;
            var styles = family.style_names ().length;
            name_label.label = "%s · %s".printf (item.name, ngettext ("%d style", "%d styles", styles).printf (styles));
            tag_label.label = family.also_built_in ? _("Also Built In")
                              : family.has (Origin.MINE) ? _("Mine")
                              : family.has (Origin.EVERYONE) ? _("Everyone") : _("Built In");
            use_font (library.installed_map, item.name, size);
            var own = family.regular ().own_sample;
            if (own != "") {
                sample_label.label = own;
            }
            return;
        }

        var offer = item.offer;
        var installed = library.inventory.lookup (offer.name);
        string[] details = { offer.name };
        if (offer.category != "") {
            details += _(offer.category);
        }
        if (offer.licence != "") {
            details += offer.licence;
        }
        name_label.label = string.joinv (" · ", details);
        tag_label.label = installed == null ? "" : installed.has (Origin.BUILT_IN) ? _("Built In") : _("Installed");

        if (installed != null) {
            use_font (library.installed_map, offer.name, size);
        } else if (offer.preview == null) {
            sample_label.label = _("Preview after installing");
            sample_label.attributes = null;
        } else {
            cancellable = new Cancellable ();
            load_preview.begin (library, offer, size, cancellable);
            // Nothing is shown until the face is there, so that it never stands for another font
            sample_label.opacity = 0;
        }
    }

    public void unbind () {
        if (cancellable != null) {
            cancellable.cancel ();
            cancellable = null;
        }
        sample_label.opacity = 1;
    }

    private void use_font (Pango.FontMap map, string family, int size) {
        sample_label.set_font_map (map);
        var description = new Pango.FontDescription ();
        description.set_family (family);
        var attributes = new Pango.AttrList ();
        attributes.insert (new Pango.AttrFontDesc (description));
        attributes.insert (new Pango.AttrSize (size * Pango.SCALE));
        sample_label.attributes = attributes;
    }

    private async void load_preview (Library library, CatalogFamily offer, int size, Cancellable cancel) {
        try {
            var path = yield library.fetcher.preview (offer, cancel);
            if (cancel.is_cancelled () || path == null) {
                return;
            }
            string family;
            var map = library.preview_file (path, out family);
            if (map != null) {
                use_font (map, family, size);
                sample_label.opacity = 1;
            }
        } catch (Error e) {
            if (!cancel.is_cancelled ()) {
                sample_label.label = _("Preview not available");
                sample_label.attributes = null;
                sample_label.opacity = 1;
            }
        }
    }
}
