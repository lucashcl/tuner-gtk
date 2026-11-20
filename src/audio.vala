namespace Afinador {
    public enum InputState {
        NO_AUDIO, WAITING, UNCERTAIN, CALIBRATING, DETECTED
    }

    public class AudioInput : Object {
        public signal void devices_changed ();
        public signal void pitch (double hz, InputState state, double db);
        public signal void failed (string details);

        public GLib.ListStore devices { get; private set; }
        public Gst.Device? selected { get; private set; }

        Gst.DeviceMonitor monitor = new Gst.DeviceMonitor ();
        Gst.Pipeline? pipeline;
        Gst.App.Sink? sink;
        uint monitor_watch;
        uint pipeline_watch;
        bool monitoring;

        Yin yin = new Yin ();
        public NoiseGate noise { get; private set; default = new NoiseGate (); }
        float[] ring = new float[Yin.FRAME];
        float[] frame = new float[Yin.FRAME];
        int position;
        int filled;
        int64 last_samples;

        public AudioInput () {
            devices = new GLib.ListStore (typeof (Gst.Device));
            monitor.add_filter ("Audio/Source", null);
        }

        public void start_monitor () {
            monitor_watch = monitor.get_bus ().add_watch (Priority.DEFAULT, on_device_message);
            monitoring = monitor.start ();
            if (!monitoring)
                return;

            foreach (var device in monitor.get_devices ())
                devices.append (device);
            devices_changed ();
        }

        bool on_device_message (Gst.Bus bus, Gst.Message message) {
            Gst.Device device;
            uint index;
            switch (message.type) {
                case Gst.MessageType.DEVICE_ADDED:
                    message.parse_device_added (out device);
                    if (!devices.find (device, out index))
                        devices.append (device);
                    break;
                case Gst.MessageType.DEVICE_REMOVED:
                    message.parse_device_removed (out device);
                    if (devices.find (device, out index))
                        devices.remove (index);
                    break;
                case Gst.MessageType.DEVICE_CHANGED:
                    Gst.Device previous;
                    message.parse_device_changed (out device, out previous);
                    if (devices.find (previous, out index)) {
                        if (selected == previous)
                            selected = device;
                        devices.splice (index, 1, { device });
                    } else if (!devices.find (device, out index)) {
                        devices.append (device);
                    }
                    break;
                default:
                    return Source.CONTINUE;
            }
            devices_changed ();
            return Source.CONTINUE;
        }

        public void capture (Gst.Device? device) {
            stop_capture ();
            selected = device;
            try {
                start_capture (device);
            } catch (Error error) {
                stop_capture ();
                failed (error.message);
            }
        }

        void start_capture (Gst.Device? device) throws Error {
            var source = device == null
                ? Gst.ElementFactory.make ("autoaudiosrc", null)
                : device.create_element (null);
            if (source == null)
                throw new IOError.FAILED ("A entrada de áudio não pôde ser aberta.");

            var chain = (Gst.Bin) Gst.parse_bin_from_description (
                "audioconvert ! audioresample ! audio/x-raw,format=%s,channels=1,rate=%d,layout=interleaved ! appsink name=audio sync=false max-buffers=4 drop=true".printf (
                    BYTE_ORDER == ByteOrder.LITTLE_ENDIAN ? "F32LE" : "F32BE", Yin.RATE), true);

            pipeline = new Gst.Pipeline (null);
            pipeline.add_many (source, chain);
            if (!source.link (chain))
                throw new IOError.FAILED ("A entrada não pôde ser conectada ao afinador.");

            sink = (Gst.App.Sink) chain.get_by_name ("audio");
            pipeline_watch = pipeline.get_bus ().add_watch (Priority.DEFAULT, (bus, message) => {
                if (message.type != Gst.MessageType.ERROR && message.type != Gst.MessageType.EOS)
                    return Source.CONTINUE;

                string details = "A entrada de áudio foi encerrada.";
                if (message.type == Gst.MessageType.ERROR) {
                    Error error;
                    string debug;
                    message.parse_error (out error, out debug);
                    details = error.message;
                }
                pipeline_watch = 0;
                stop_capture ();
                failed (details);
                return Source.REMOVE;
            });

            if (pipeline.set_state (Gst.State.PLAYING) == Gst.StateChangeReturn.FAILURE)
                throw new IOError.FAILED ("A captura de áudio não pôde ser iniciada.");
        }

        public bool poll () {
            if (sink == null)
                return Source.CONTINUE;

            bool received = false;
            for (int i = 0; i < 4; i++) {
                var sample = sink.try_pull_sample (0);
                if (sample == null)
                    break;

                var buffer = sample.get_buffer ();
                if (buffer == null)
                    continue;

                Gst.MapInfo map;
                if (!buffer.map (out map, Gst.MapFlags.READ))
                    continue;

                if (Gst.BufferFlags.DISCONT in buffer.get_flags ())
                    position = filled = 0;

                unowned uint8[] data = map.data;
                float* values = (float*) data;
                int count = data.length / (int) sizeof (float);
                for (int offset = 0; offset < count; offset++) {
                    ring[position] = values[offset];
                    position = (position + 1) % ring.length;
                }
                filled = int.min (filled + count, ring.length);
                received = true;
                buffer.unmap (map);
            }

            int64 now = get_monotonic_time ();
            if (received)
                last_samples = now;
            else if (last_samples != 0 && now - last_samples > 300000) {
                last_samples = 0;
                position = filled = 0;
                noise.cancel ();
                pitch (0, InputState.NO_AUDIO, -80);
            }

            if (received && filled == ring.length) {
                for (int i = 0; i < ring.length; i++)
                    frame[i] = ring[(position + i) % ring.length];
                double db = NoiseGate.measure (frame);
                bool above_noise = noise.accepts (db, now);
                double hz = above_noise ? yin.estimate (frame) : 0;
                InputState state = noise.calibrating ? InputState.CALIBRATING :
                    !above_noise ? InputState.WAITING :
                    hz > 0 ? InputState.DETECTED : InputState.UNCERTAIN;
                pitch (hz, state, db);
            }
            return Source.CONTINUE;
        }

        void stop_capture () {
            if (pipeline_watch != 0) {
                Source.remove (pipeline_watch);
                pipeline_watch = 0;
            }
            pipeline?.set_state (Gst.State.NULL);
            sink = null;
            pipeline = null;
            last_samples = 0;
            position = filled = 0;
            noise.reset ();
        }

        public void stop () {
            stop_capture ();
            if (monitor_watch != 0) {
                Source.remove (monitor_watch);
                monitor_watch = 0;
            }
            if (monitoring) {
                monitor.stop ();
                monitoring = false;
            }
        }
    }
}
