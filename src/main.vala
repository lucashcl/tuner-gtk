namespace Afinador {
    class TunerWindow : Adw.ApplicationWindow {
        AudioInput audio = new AudioInput ();
        Reading reading = new Reading ();
        Adw.ComboRow input = new Adw.ComboRow ();
        Adw.Banner banner = new Adw.Banner ("Não foi possível abrir a entrada de áudio.");
        Gtk.Label note = new Gtk.Label ("—");
        Gtk.Label frequency = new Gtk.Label ("— Hz");
        Gtk.Label cents = new Gtk.Label ("— cents");
        Gtk.Label status = new Gtk.Label ("Aguardando uma nota");
        InputState input_state = InputState.NO_AUDIO;
        Gtk.DrawingArea meter = new Gtk.DrawingArea ();
        Gtk.StringList input_names;
        Gst.Device? active_device;
        bool updating_inputs;
        uint poll_source;
        const double IN_TUNE_CENTS = 2;

        const string[] NOTE_NAMES = { "C", "C♯", "D", "D♯", "E", "F",
                                      "F♯", "G", "G♯", "A", "A♯", "B" };

        public TunerWindow (Adw.Application app) {
            Object (application: app, title: "Afinador", default_width: 480, default_height: 360,
                    icon_name: "io.github.afinador.Afinador");

            var toolbar = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();
            toolbar.add_top_bar (header);

            var menu = new GLib.Menu ();
            menu.append ("_Preferências", "win.preferences");
            menu.append ("_Sobre o Afinador", "win.about");
            var menu_button = new Gtk.MenuButton ();
            menu_button.icon_name = "open-menu-symbolic";
            menu_button.tooltip_text = "Menu principal";
            menu_button.update_property (Gtk.AccessibleProperty.LABEL, "Menu principal", -1);
            menu_button.menu_model = menu;
            header.pack_end (menu_button);

            var preferences = build_preferences ();
            var show_preferences = new SimpleAction ("preferences", null);
            show_preferences.activate.connect (() => preferences.present (this));
            add_action (show_preferences);

            var show_about = new SimpleAction ("about", null);
            show_about.activate.connect (() => {
                var about = new Adw.AboutDialog ();
                about.application_name = "Afinador";
                about.application_icon = "io.github.afinador.Afinador";
                about.present (this);
            });
            add_action (show_about);
            var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            toolbar.content = body;
            content = toolbar;

            banner.button_label = "Tentar novamente";
            banner.button_clicked.connect (() => capture (active_device));
            body.append (banner);

            var scroll = new Gtk.ScrolledWindow ();
            scroll.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            scroll.vexpand = true;
            body.append (scroll);

            var clamp = new Adw.Clamp ();
            clamp.maximum_size = 560;
            scroll.child = clamp;

            var layout = new Gtk.Box (Gtk.Orientation.VERTICAL, 20);
            layout.set_margin_start (16);
            layout.set_margin_end (16);
            layout.set_margin_top (20);
            layout.set_margin_bottom (20);
            clamp.child = layout;

            var display = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            display.add_css_class ("card");
            display.add_css_class ("tuner-display");
            layout.append (display);

            note.add_css_class ("tuner-note");
            display.append (note);

            var values = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 16);
            values.halign = Gtk.Align.CENTER;
            frequency.add_css_class ("tuner-value");
            cents.add_css_class ("tuner-value");
            values.append (frequency);
            values.append (new Gtk.Separator (Gtk.Orientation.VERTICAL));
            values.append (cents);
            display.append (values);

            meter.content_height = 76;
            meter.set_draw_func (draw_meter);
            display.append (meter);

            var scale = new Gtk.CenterBox ();
            scale.start_widget = new Gtk.Label ("−50");
            scale.center_widget = new Gtk.Label ("0");
            scale.end_widget = new Gtk.Label ("+50");
            scale.add_css_class ("dim-label");
            scale.add_css_class ("caption");
            display.append (scale);

            status.add_css_class ("dim-label");
            status.margin_top = 4;
            status.wrap = true;
            display.append (status);

            audio.devices_changed.connect (refresh_inputs);
            audio.pitch.connect ((hz, state) => {
                input_state = state;
                reading.update (hz);
                update_display ();
            });
            audio.failed.connect ((details) => {
                warning ("%s", details);
                input_state = InputState.NO_AUDIO;
                reading.update (0);
                update_display ();
                status.label = "Altere a entrada nas Preferências ou tente novamente";
                banner.revealed = true;
            });

            audio.start_monitor ();
            refresh_inputs ();
            capture (null);
            poll_source = Timeout.add (32, audio.poll);
        }

        Adw.PreferencesDialog build_preferences () {
            var dialog = new Adw.PreferencesDialog ();
            dialog.title = "Preferências";
            dialog.search_enabled = false;
            var page = new Adw.PreferencesPage ();
            dialog.add (page);
            var options = new Adw.PreferencesGroup ();
            page.add (options);

            input.title = "Entrada de áudio";
            options.add (input);
            input.notify["selected"].connect (() => {
                if (updating_inputs || input.selected >= input_names.get_n_items ())
                    return;
                var device = input.selected == 0 ? null :
                    (Gst.Device?) audio.devices.get_item (input.selected - 1);
                capture (device);
            });

            var tuning = new Adw.ComboRow ();
            tuning.title = "Afinação";
            tuning.model = new Gtk.StringList ({ "Cromática", "Violão padrão", "Violão Drop D",
                                                 "Baixo de 4 cordas", "Ukulele", "Violino" });
            tuning.notify["selected"].connect (() => {
                reading.tuning = (Tuning) tuning.selected;
                reset_reading ();
            });
            options.add (tuning);

            var reference = new Adw.SpinRow.with_range (400, 480, 0.1);
            reference.title = "Referência A4 (Hz)";
            reference.digits = 1;
            reference.value = reading.reference_hz;
            reference.notify["value"].connect (() => {
                reading.reference_hz = reference.value;
                reset_reading ();
            });
            options.add (reference);

            return dialog;
        }

        void refresh_inputs () {
            var names = new Gtk.StringList ({ "Padrão do sistema" });
            uint selection = 0;
            for (uint i = 0; i < audio.devices.get_n_items (); i++) {
                var device = (Gst.Device) audio.devices.get_item (i);
                names.append (device.get_display_name ());
                if (device == audio.selected)
                    selection = i + 1;
            }

            updating_inputs = true;
            input_names = names;
            input.model = names;
            input.selected = selection;
            updating_inputs = false;

            var device_to_use = selection > 0 ? audio.selected : null;
            if (device_to_use != active_device)
                capture (device_to_use);
        }

        void capture (Gst.Device? device) {
            active_device = device;
            banner.revealed = false;
            input_state = InputState.NO_AUDIO;
            reset_reading ();
            audio.capture (device);
        }

        protected override bool close_request () {
            Source.remove (poll_source);
            audio.stop ();
            return base.close_request ();
        }

        void reset_reading () {
            reading.reset ();
            update_display ();
        }

        void update_display () {
            if (reading.note < 0) {
                note.label = "—";
                frequency.label = "— Hz";
                cents.label = "— cents";
            } else {
                note.label = "%s%d".printf (NOTE_NAMES[reading.note % 12], reading.note / 12 - 1);
                frequency.label = "%.1f Hz".printf (reading.frequency);
                cents.label = "%+.1f cents".printf (reading.cents);
            }
            if (reading.live) {
                status.label = Math.fabs (reading.cents) <= IN_TUNE_CENTS ? "Afinado" :
                    reading.cents < 0 ? "Abaixo da nota" : "Acima da nota";
            } else {
                string message = input_state == InputState.UNCERTAIN ? "Sinal incerto" :
                    input_state == InputState.DETECTED ? "Confirmando a nota" : "Aguardando uma nota";
                status.label = reading.note >= 0 ? "%s · Última leitura".printf (message) : message;
            }
            meter.queue_draw ();
        }

        void draw_meter (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
            const double radius = 12;
            const double inset = radius + 2;
            const double yellow_cents = 15;
            const double red_cents = 35;
            if (width <= 2 * inset || height <= 2 * inset)
                return;

            var ink = area.get_color ();
            double center = width / 2.0;
            double half_span = center - inset;
            double rise = double.min (height - 2 * inset, half_span * 0.25);
            double arc_radius = (half_span * half_span + rise * rise) / (2 * rise);
            double arc_center_y = inset + arc_radius;
            double half_angle = Math.atan2 (half_span, arc_radius - rise);

            double deviation = reading.cents.clamp (-50, 50);
            double distance = Math.fabs (deviation);
            double to_yellow = ((distance - IN_TUNE_CENTS) / (yellow_cents - IN_TUNE_CENTS)).clamp (0, 1);
            double to_red = ((distance - yellow_cents) / (red_cents - yellow_cents)).clamp (0, 1);
            double red = 0.16 + (0.94 - 0.16) * to_yellow + (0.90 - 0.94) * to_red;
            double green = 0.72 + (0.71 - 0.72) * to_yellow + (0.22 - 0.71) * to_red;
            double blue = 0.34 + (0.12 - 0.34) * to_yellow + (0.22 - 0.12) * to_red;

            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_width (2);
            if (reading.live)
                cr.set_source_rgb (red, green, blue);
            else
                cr.set_source_rgba (ink.red, ink.green, ink.blue, 0.25);
            cr.arc (center, arc_center_y, arc_radius,
                -Math.PI / 2 - half_angle, -Math.PI / 2 + half_angle);
            cr.stroke ();

            for (int tick = -2; tick <= 2; tick++) {
                double angle = half_angle * tick / 2;
                double x = center + arc_radius * Math.sin (angle);
                double y = arc_center_y - arc_radius * Math.cos (angle);
                double length = tick == 0 ? 13 : 5;
                cr.set_source_rgba (ink.red, ink.green, ink.blue, tick == 0 ? 0.65 : 0.35);
                cr.move_to (x, y);
                cr.line_to (x - length * Math.sin (angle), y + length * Math.cos (angle));
                cr.stroke ();
            }

            if (!reading.live)
                return;

            double angle = half_angle * deviation / 50;
            cr.arc (center + arc_radius * Math.sin (angle),
                arc_center_y - arc_radius * Math.cos (angle), radius, 0, 2 * Math.PI);
            cr.set_source_rgb (red, green, blue);
            cr.fill_preserve ();
            cr.set_line_width (1);
            cr.set_source_rgba (0, 0, 0, 0.55);
            cr.stroke ();
        }
    }
}

int main (string[] args) {
    Gst.init (ref args);
    var app = new Adw.Application ("io.github.afinador.Afinador", ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        if (app.active_window == null) {
            var css = new Gtk.CssProvider ();
            css.load_from_string ("""
                .tuner-display { padding: 16px; }
                .tuner-note { font-size: 3.6em; font-weight: 800; }
                .tuner-value { font-variant-numeric: tabular-nums; }
                """);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            new Afinador.TunerWindow (app).present ();
        } else {
            app.active_window.present ();
        }
    });
    return app.run (args);
}
