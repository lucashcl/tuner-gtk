namespace Afinador {
    public enum InputState {
        NO_AUDIO, QUIET, UNCERTAIN, DETECTED
    }

    public class AudioInput : Object {
        // Every signal is emitted on the main thread.
        public signal void devices_changed ();
        public signal void pitch (double hz, InputState state);
        public signal void failed (string details);

        public GLib.ListStore devices { get; private set; }
        public Gst.Device? selected { get; private set; }

        Gst.DeviceMonitor monitor = new Gst.DeviceMonitor ();
        Gst.Pipeline? pipeline;
        uint monitor_watch;
        uint pipeline_watch;
        uint silence_watch;
        bool monitoring;
        // Identifies the current pipeline so results queued by an older one are dropped.
        // Only written while no streaming thread is running.
        uint generation;

        // Estimate about 30 times per second.
        const int HOP = Yin.RATE / 30;
        // A longer gap between buffers counts as lost input.
        const int64 GAP_USEC = 300000;

        // Analysis state, owned by the GStreamer streaming thread while capturing.
        Yin yin = new Yin ();
        NoiseGate gate = new NoiseGate ();
        float[] ring = new float[Yin.FRAME];
        float[] frame = new float[Yin.FRAME];
        int position;
        int filled;
        int fresh;
        int64 last_buffer;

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
                throw new IOError.FAILED ("The audio input could not be opened.");

            var chain = (Gst.Bin) Gst.parse_bin_from_description (
                "audioconvert ! audioresample ! audio/x-raw,format=%s,channels=1,rate=%d,layout=interleaved ! appsink name=audio sync=false max-buffers=4 drop=true emit-signals=true".printf (
                    BYTE_ORDER == ByteOrder.LITTLE_ENDIAN ? "F32LE" : "F32BE", Yin.RATE), true);

            pipeline = new Gst.Pipeline (null);
            pipeline.add_many (source, chain);
            if (!source.link (chain))
                throw new IOError.FAILED ("The input could not be connected to the tuner.");

            var sink = (Gst.App.Sink) chain.get_by_name ("audio");
            sink.new_sample.connect (on_new_sample);
            pipeline_watch = pipeline.get_bus ().add_watch (Priority.DEFAULT, (bus, message) => {
                if (message.type != Gst.MessageType.ERROR && message.type != Gst.MessageType.EOS)
                    return Source.CONTINUE;

                string details = "The audio input was closed.";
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

            generation++;
            reset_analysis ();
            if (pipeline.set_state (Gst.State.PLAYING) == Gst.StateChangeReturn.FAILURE)
                throw new IOError.FAILED ("Audio capture could not be started.");
        }

        // Runs on the streaming thread.
        Gst.FlowReturn on_new_sample (Gst.App.Sink sink) {
            var sample = sink.pull_sample ();
            if (sample == null)
                return Gst.FlowReturn.EOS;

            var buffer = sample.get_buffer ();
            if (buffer == null)
                return Gst.FlowReturn.OK;
            Gst.MapInfo map;
            if (!buffer.map (out map, Gst.MapFlags.READ))
                return Gst.FlowReturn.OK;

            int64 now = get_monotonic_time ();
            if (Gst.BufferFlags.DISCONT in buffer.get_flags () ||
                (last_buffer != 0 && now - last_buffer > GAP_USEC))
                reset_analysis ();
            last_buffer = now;

            unowned uint8[] data = map.data;
            float* values = (float*) data;
            int count = data.length / (int) sizeof (float);
            for (int offset = 0; offset < count; offset++) {
                ring[position] = values[offset];
                position = (position + 1) % ring.length;
            }
            buffer.unmap (map);
            filled = int.min (filled + count, ring.length);
            fresh += count;
            if (filled < ring.length || fresh < HOP)
                return Gst.FlowReturn.OK;
            fresh = 0;

            for (int i = 0; i < ring.length; i++)
                frame[i] = ring[(position + i) % ring.length];
            double hz = 0;
            var state = InputState.QUIET;
            if (gate.admits (frame)) {
                hz = yin.estimate_with_noise_reduction (frame);
                state = hz > 0 ? InputState.DETECTED : InputState.UNCERTAIN;
            }
            deliver (hz, state, generation);
            return Gst.FlowReturn.OK;
        }

        // Called from the streaming thread; hands the result to the main thread.
        void deliver (double hz, InputState state, uint id) {
            Idle.add (() => {
                if (id == generation && pipeline != null) {
                    watch_for_silence ();
                    pitch (hz, state);
                }
                return Source.REMOVE;
            });
        }

        void watch_for_silence () {
            if (silence_watch != 0)
                Source.remove (silence_watch);
            silence_watch = Timeout.add ((uint) (GAP_USEC / 1000), () => {
                silence_watch = 0;
                pitch (0, InputState.NO_AUDIO);
                return Source.REMOVE;
            });
        }

        void reset_analysis () {
            position = filled = fresh = 0;
            last_buffer = 0;
            gate.reset ();
        }

        void stop_capture () {
            if (pipeline_watch != 0) {
                Source.remove (pipeline_watch);
                pipeline_watch = 0;
            }
            if (silence_watch != 0) {
                Source.remove (silence_watch);
                silence_watch = 0;
            }
            // Setting the state to NULL waits for the streaming thread to stop.
            pipeline?.set_state (Gst.State.NULL);
            pipeline = null;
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
