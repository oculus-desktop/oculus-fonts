/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class Fonts.Application : Gtk.Application {
    public const string ID = "com.oculusdesktop.fonts";

    private Library? library;

    public Application () {
        Object (application_id: ID, flags: ApplicationFlags.HANDLES_OPEN);
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();
        // The stylesheet leaves a toast's button white with white text on it: Undo must be readable
        var style = new Gtk.CssProvider ();
        style.load_from_string ("toast .osd button.text-button label { color: #333; text-shadow: none; }");
        Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), style,
                                                   Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        Gtk.Window.set_default_icon_name (ID);
        library = new Library ();

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (quit);
        add_action (quit_action);
        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("window.close", { "<Control>w" });
        set_accels_for_action ("win.install-from-file", { "<Control>o" });
        set_accels_for_action ("win.search", { "<Control>f" });
        set_accels_for_action ("win.back", { "<Alt>Left" });
    }

    protected override void activate () {
        window ().present ();
    }

    protected override void open (File[] files, string hint) {
        var main_window = window ();
        main_window.present ();
        main_window.show_files (files);
    }

    protected override void shutdown () {
        if (library != null) {
            library.close ();
        }
        base.shutdown ();
    }

    private MainWindow window () {
        return (MainWindow) (active_window ?? new MainWindow (this, library));
    }
}
