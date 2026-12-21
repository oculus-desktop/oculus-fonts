/* Draws with a fontconfig configuration of our own */
[CCode (cheader_filename = "pango/pangofc-fontmap.h,pango/pangocairo.h,cairo-ft.h")]
namespace PangoFc {
    [CCode (cname = "pango_cairo_font_map_new_for_font_type")]
    public Pango.FontMap? new_map (Cairo.FontType type);

    [CCode (cname = "pango_fc_font_map_set_config")]
    public void set_config (Pango.FontMap map, Fc.Config config);

    [CCode (cname = "pango_fc_font_map_config_changed")]
    public void config_changed (Pango.FontMap map);
}
