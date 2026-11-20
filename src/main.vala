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
        Adw.ActionRow noise_row = new Adw.ActionRow ();
        Gtk.LevelBar input_level = new Gtk.LevelBar.for_interval (0, 60);
        Gtk.Button calibrate = new Gtk.Button.with_label ("Calibrar");
        InputState input_state = InputState.WAITING;
        Gtk.DrawingArea meter = new Gtk.DrawingArea ();
        Gtk.StringList input_names;
        Gst.Device? active_device;
        bool updating_inputs;
        uint poll_source;
        int64 last_frame;
        double phase;

        const string[] NOTE_NAMES = { "C", "C♯", "D", "D♯", "E", "F",
                                      "F♯", "G", "G♯", "A", "A♯", "B" };

        public TunerWindow (Adw.Application app) {
            Object (application: app, title: "Afinador", default_width: 480, default_height: 555,
                    icon_name: "io.github.afinador.Afinador");

            var toolbar = new Adw.ToolbarView ();
            toolbar.add_top_bar (new Adw.HeaderBar ());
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

            meter.content_height = 50;
            meter.add_css_class ("tuner-meter");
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

            var options = new Adw.PreferencesGroup ();
            layout.append (options);

            input.title = "Entrada de áudio";
            options.add (input);
            input.notify["selected"].connect (() => {
                if (updating_inputs || input.selected >= input_names.get_n_items ())
                    return;
                var device = input.selected == 0 ? null :
                    (Gst.Device?) audio.devices.get_item (input.selected - 1);
                capture (device);
            });

            noise_row.title = "Nível da entrada";
            input_level.set_size_request (54, -1);
            input_level.valign = Gtk.Align.CENTER;
            noise_row.add_suffix (input_level);
            calibrate.valign = Gtk.Align.CENTER;
            calibrate.tooltip_text = "Medir o ruído do ambiente com as cordas abafadas";
            calibrate.clicked.connect (() => {
                audio.noise.start ();
                input_state = InputState.CALIBRATING;
                reading.update (0);
                calibrate.sensitive = false;
                noise_row.subtitle = "Mantenha as cordas abafadas";
                update_display ();
            });
            noise_row.add_suffix (calibrate);
            options.add (noise_row);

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

            audio.devices_changed.connect (refresh_inputs);
            audio.pitch.connect ((hz, state, db) => {
                input_state = state;
                update_input_level (db, state != InputState.NO_AUDIO);
                reading.update (hz);
                update_display ();
            });
            audio.failed.connect ((details) => {
                warning ("%s", details);
                input_state = InputState.WAITING;
                update_input_level (-80, false);
                reading.update (0);
                update_display ();
                status.label = "Selecione outra entrada ou tente novamente";
                banner.revealed = true;
            });

            audio.start_monitor ();
            refresh_inputs ();
            capture (null);
            poll_source = Timeout.add (32, audio.poll);
            meter.add_tick_callback ((widget, clock) => {
                int64 now = clock.get_frame_time ();
                var settings = Gtk.Settings.get_default ();
                if (reading.live && reading.note >= 0 && last_frame != 0 &&
                    (settings == null || settings.gtk_enable_animations)) {
                    double seconds = double.min ((now - last_frame) / 1000000.0, 0.05);
                    double speed = Math.fabs (reading.cents) <= 1 ? 0 :
                        reading.cents.clamp (-50, 50) * 0.045;
                    if (speed != 0) {
                        phase += speed * seconds;
                        phase -= Math.floor (phase);
                        meter.queue_draw ();
                    }
                }
                last_frame = now;
                return Source.CONTINUE;
            });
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
            input_state = InputState.WAITING;
            reset_reading ();
            audio.capture (device);
            update_input_level (-80, false);
        }

        protected override bool close_request () {
            Source.remove (poll_source);
            audio.stop ();
            return base.close_request ();
        }

        void update_input_level (double db, bool available = true) {
            input_level.value = (db + 60).clamp (0, 60);
            calibrate.sensitive = available && input_state != InputState.CALIBRATING;
            if (input_state == InputState.CALIBRATING)
                return;

            string level = db <= -80 ? "Abaixo de −80 dBFS" : "%.0f dBFS".printf (db);
            noise_row.subtitle = !available ? "Aguardando áudio" :
                audio.noise.calibrated ? "%s · Limiar %.0f dBFS".printf (level, audio.noise.threshold) : level;
        }

        void reset_reading () {
            reading.reset ();
            phase = 0;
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
                status.label = Math.fabs (reading.cents) <= 2 ? "Afinado" :
                    reading.cents < 0 ? "Abaixo da nota" : "Acima da nota";
            } else {
                string message = input_state == InputState.CALIBRATING ? "Medindo o ruído do ambiente" :
                    input_state == InputState.UNCERTAIN ? "Sinal incerto" :
                    input_state == InputState.DETECTED ? "Confirmando a nota" : "Aguardando uma nota";
                status.label = reading.note >= 0 ? "%s · Última leitura".printf (message) : message;
            }
            meter.queue_draw ();
        }

        void draw_meter (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
            if (width <= 12)
                return;

            var ink = get_color ();
            var accent = area.get_color ();
            double center = width / 2.0;
            double span = width - 12;
            double deviation = reading.cents.clamp (-50, 50);
            bool has_note = reading.note >= 0;
            double opacity = reading.live ? 1 : 0.45;

            // The middle line spans both the strobe and the cents ruler.
            cr.set_source_rgba (ink.red, ink.green, ink.blue, 0.12);
            cr.rectangle (0, 0, width, 19);
            cr.fill ();

            if (has_note) {
                cr.save ();
                cr.rectangle (0, 0, width, 19);
                cr.clip ();
                cr.set_source_rgba (accent.red, accent.green, accent.blue, 0.72 * opacity);
                for (double x = (phase - 1) * 24; x < width; x += 24) {
                    cr.move_to (x + 8, 0);
                    cr.line_to (x + 16, 0);
                    cr.line_to (x + 8, 19);
                    cr.line_to (x, 19);
                    cr.close_path ();
                    cr.fill ();
                }
                cr.restore ();
            }

            cr.set_line_width (1);
            for (int tick = -10; tick <= 10; tick++) {
                double x = center + span * tick / 20.0;
                double top = tick == 0 ? 0 : tick % 5 == 0 ? 33 : 40;
                cr.set_source_rgba (ink.red, ink.green, ink.blue, tick % 5 == 0 ? 0.7 : 0.35);
                cr.move_to (x, top);
                cr.line_to (x, height);
                cr.stroke ();
            }

            if (has_note) {
                double x = center + span * deviation / 100.0;
                cr.set_source_rgba (accent.red, accent.green, accent.blue, opacity);
                cr.move_to (x - 6, 24);
                cr.line_to (x + 6, 24);
                cr.line_to (x, 33);
                cr.close_path ();
                cr.fill ();
            }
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
                .tuner-meter { color: var(--accent-color); }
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
