namespace Afinador {
    public class NoiseGate : Object {
        const double MIN_LEVEL = -48;
        const double MARGIN = 9;
        const int64 CALIBRATION_TIME = 2000000;

        int[] levels = new int[81];
        int frames;
        int64 first_frame;

        public bool calibrating { get; private set; }
        public bool calibrated { get; private set; }
        public double threshold { get; private set; default = MIN_LEVEL; }

        public static double measure (float[] samples) {
            double sum = 0;
            double energy = 0;
            foreach (float sample in samples) {
                sum += sample;
                energy += sample * sample;
            }
            double mean = sum / samples.length;
            double variance = energy / samples.length - mean * mean;
            return 10 * Math.log10 (double.max (variance, 1e-8));
        }

        public void start () {
            for (int i = 0; i < levels.length; i++)
                levels[i] = 0;
            frames = 0;
            calibrating = true;
        }

        public void cancel () {
            calibrating = false;
        }

        public void reset () {
            cancel ();
            calibrated = false;
            threshold = MIN_LEVEL;
        }

        public bool accepts (double db, int64 now) {
            if (!calibrating)
                return db >= threshold;

            if (frames == 0)
                first_frame = now;
            levels[(int) Math.ceil (db.clamp (-80, 0)) + 80]++;
            frames++;
            if (now - first_frame >= CALIBRATION_TIME && frames >= 8) {
                // Ignore brief peaks by using the 90th percentile.
                int remaining = (int) Math.ceil (0.9 * frames);
                for (int i = 0; i < levels.length; i++) {
                    remaining -= levels[i];
                    if (remaining <= 0) {
                        threshold = double.max (MIN_LEVEL, i - 80 + MARGIN);
                        break;
                    }
                }
                calibrated = true;
                calibrating = false;
            }
            return false;
        }
    }

    public class Yin : Object {
        public const int RATE = 12000;
        internal const int WINDOW = 640;
        internal const int MAX_LAG = RATE / 30;
        const int MIN_LAG = RATE / 1600;
        internal const int FRAME = WINDOW + MAX_LAG + 1;

        double[] difference = new double[MAX_LAG + 2];
        double[] raw = new double[MAX_LAG + 2];

        double[] taper = new double[FRAME];

        public Yin () {
            for (int i = 0; i < taper.length; i++)
                taper[i] = 0.5 - 0.5 * Math.cos (2 * Math.PI * i / (taper.length - 1));
        }

        double tone_power (float[] samples, double period) {
            double angle_step = 2 * Math.PI / period;
            double real = 0;
            double imaginary = 0;
            for (int i = 0; i < samples.length; i++) {
                double sample = samples[i] * taper[i];
                double angle = i * angle_step;
                real += sample * Math.cos (angle);
                imaginary += sample * Math.sin (angle);
            }
            return real * real + imaginary * imaginary;
        }

        public double estimate (float[] samples) {
            double total = 0;
            double first_period = 0;
            double first_error = 0;
            difference[0] = 1;
            for (int lag = 1; lag <= MAX_LAG + 1; lag++) {
                double distance = 0;
                for (int i = 0; i < WINDOW; i++) {
                    double delta = samples[i] - samples[i + lag];
                    distance += delta * delta;
                }
                raw[lag] = distance;
                total += distance;
                difference[lag] = total > 0 ? distance * lag / total : 1;

                // One extra point confirms a local minimum and allows interpolation.
                int center = lag - 1;
                if (center < MIN_LAG || difference[center] >= 0.15 ||
                    difference[center] > difference[center - 1] ||
                    difference[center] > difference[lag])
                    continue;

                // Interpolate the raw distances to avoid bias from normalization.
                double left = raw[center - 1];
                double middle = raw[center];
                double right = raw[lag];
                double curvature = left - 2 * middle + right;
                double offset = curvature > 0 ? (0.5 * (left - right) / curvature).clamp (-0.5, 0.5) : 0;
                double period = center + offset;
                double hz = RATE / period;
                if (hz < 30 || hz > 1600)
                    continue;

                // Score at the fractional lag so rounding does not favor longer periods.
                double before = difference[center - 1];
                double at = difference[center];
                double after = difference[lag];
                double error = at + 0.5 * offset * (after - before +
                    offset * (before - 2 * at + after));
                if (first_period == 0) {
                    if (error <= 0.02)
                        return hz;
                    first_period = period;
                    first_error = error;
                    continue;
                }

                // A better match at a longer lag is ambiguous. Check that the
                // lower tone is present before treating the first pitch as a harmonic.
                double multiple = period / first_period;
                if (multiple > 3.06)
                    break;
                if ((Math.fabs (multiple - 2) < 0.06 || Math.fabs (multiple - 3) < 0.06) &&
                    first_error - error >= 0.02 && error < first_error * 0.5 &&
                    tone_power (samples, period) >= 0.01 * tone_power (samples, first_period))
                    return hz;
            }
            return first_period > 0 ? RATE / first_period : 0;
        }
    }

    public enum Tuning {
        CHROMATIC, GUITAR, DROP_D, BASS, UKULELE, VIOLIN;

        public int target (double pitch) {
            int[] notes;
            switch (this) {
                case GUITAR: notes = { 40, 45, 50, 55, 59, 64 }; break;
                case DROP_D: notes = { 38, 45, 50, 55, 59, 64 }; break;
                case BASS: notes = { 28, 33, 38, 43 }; break;
                case UKULELE: notes = { 60, 64, 67, 69 }; break;
                case VIOLIN: notes = { 55, 62, 69, 76 }; break;
                default: return (int) Math.round (pitch);
            }

            int closest = notes[0];
            foreach (int note in notes) {
                if (Math.fabs (pitch - note) < Math.fabs (pitch - closest))
                    closest = note;
            }
            return closest;
        }
    }

    public class Reading : Object {
        const double HYSTERESIS = 0.12;
        const int CONFIRM_FRAMES = 3;
        const int NO_NOTE = -1;

        public double reference_hz { get; set; default = 440; }
        public Tuning tuning { get; set; default = Tuning.CHROMATIC; }
        public double frequency { get; private set; }
        public double cents { get; private set; }
        public int note { get; private set; default = NO_NOTE; }
        public bool live { get; private set; }

        int pending = NO_NOTE;
        int frames;
        double pending_pitch;

        public void reset () {
            frequency = cents = 0;
            note = pending = NO_NOTE;
            frames = 0;
            live = false;
        }

        public void update (double hz) {
            if (hz <= 0) {
                live = false;
                pending = NO_NOTE;
                frames = 0;
                return;
            }

            double pitch = 69 + 12 * Math.log2 (hz / reference_hz);
            int target = tuning.target (pitch);
            if (note != NO_NOTE &&
                Math.fabs (pitch - note) < Math.fabs (pitch - target) + HYSTERESIS)
                target = note;

            bool changed = !live || target != note || Math.fabs (Math.log2 (hz / frequency)) > 0.05;
            if (changed) {
                live = false;
                if (pending != target || Math.fabs (pitch - pending_pitch) > 0.35) {
                    pending = target;
                    pending_pitch = pitch;
                    frames = 0;
                }
                if (++frames < CONFIRM_FRAMES)
                    return;
                note = target;
                frequency = hz;
                pending = NO_NOTE;
                frames = 0;
            } else {
                pending = NO_NOTE;
                frames = 0;
                // Smooth in pitch space, where equal intervals have equal size.
                frequency *= Math.pow (hz / frequency, 0.35);
            }
            live = true;
            cents = 100 * (69 + 12 * Math.log2 (frequency / reference_hz) - note);
        }
    }
}
