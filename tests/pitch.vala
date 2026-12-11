using Afinador;

void main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/pitch/yin", () => {
        var yin = new Yin ();
        var samples = new float[Yin.FRAME];
        foreach (double hz in new double[] { 30.87, 41.20, 82.41, 440, 1000, 1377, 1500 }) {
            for (int i = 0; i < samples.length; i++) {
                double phase = 2 * Math.PI * hz * i / Yin.RATE;
                samples[i] = (float) (0.2 * Math.sin (phase) + 0.08 * Math.sin (2 * phase));
            }
            double measured = yin.estimate (samples);
            Test.message ("%.2f Hz → %.2f Hz", hz, measured);
            assert (Math.fabs (1200 * Math.log2 (measured / hz)) < 8);
            assert (yin.estimate_with_noise_reduction (samples) == measured);
        }
    });
    Test.add_func ("/pitch/noise-reduction", () => {
        var yin = new Yin ();
        var samples = new float[Yin.FRAME];
        double hz = 110;
        var random = new Rand.with_seed (2026);
        for (int i = 0; i < samples.length; i++)
            samples[i] = (float) random.double_range (-0.10, 0.10);
        assert (yin.estimate_with_noise_reduction (samples) == 0);

        for (int i = 0; i < samples.length; i++)
            samples[i] += (float) (0.12 * Math.sin (2 * Math.PI * hz * i / Yin.RATE));
        assert (yin.estimate (samples) == 0);
        double measured = yin.estimate_with_noise_reduction (samples);
        Test.message ("Com ruído: %.2f Hz → %.2f Hz", hz, measured);
        assert (Math.fabs (1200 * Math.log2 (measured / hz)) < 12);
    });
    Test.add_func ("/pitch/dominant-harmonic", () => {
        var yin = new Yin ();
        var samples = new float[Yin.FRAME];
        foreach (int harmonic in new int[] { 2, 3 }) {
            double fundamental = 110;
            var noise = new Rand.with_seed (2026);
            for (int i = 0; i < samples.length; i++) {
                double phase = 2 * Math.PI * fundamental * i / Yin.RATE;
                samples[i] = (float) (0.035 * Math.sin (phase) +
                    0.2 * Math.sin (harmonic * phase) + noise.double_range (-0.012, 0.012));
            }
            double measured = yin.estimate (samples);
            Test.message ("Harmônico %d: %.2f Hz → %.2f Hz", harmonic, fundamental, measured);
            assert (Math.fabs (1200 * Math.log2 (measured / fundamental)) < 5);
        }
    });
    Test.add_func ("/pitch/guitar-subharmonics", () => {
        var yin = new Yin ();
        var samples = new float[Yin.FRAME];
        foreach (double hz in new double[] { 82.41, 196.00, 329.63 }) {
            for (int i = 0; i < samples.length; i++) {
                double phase = 2 * Math.PI * hz * i / Yin.RATE;
                double envelope = 1 + 0.4 * Math.cos (phase / 3);
                samples[i] = (float) (0.2 * envelope * Math.sin (phase));
            }
            double measured = yin.estimate (samples);
            Test.message ("Corda: %.2f Hz → %.2f Hz", hz, measured);
            assert (Math.fabs (1200 * Math.log2 (measured / hz)) < 8);
        }
    });
    Test.add_func ("/pitch/frequency-stability", () => {
        var reading = new Reading ();
        reading.tuning = Tuning.presets ()[1];
        reading.update (390);
        reading.update (440);
        reading.update (390);
        assert (!reading.live && reading.note < 0);
        reading.update (391);
        reading.update (390);
        assert (reading.live && reading.frequency == 390);
        reading.update (440);
        assert (!reading.live && reading.frequency == 390);
    });
    Test.add_func ("/pitch/reading", () => {
        var reading = new Reading ();
        reading.reference_hz = 442;
        reading.update (442);
        reading.update (442);
        assert (reading.note < 0);
        reading.update (442);
        assert (reading.note == 69);
        assert (Math.fabs (reading.cents) < 0.01);
        reading.update (0);
        assert (!reading.live && reading.frequency == 442);
        reading.update (466);
        reading.update (466);
        assert (reading.note == 69 && !reading.live);
        reading.update (466);
        assert (reading.note == 70);
    });
    Test.add_func ("/pitch/tunings", () => {
        var presets = Tuning.presets ();
        assert (presets[0].chromatic);
        assert (presets[0].target (60.4) == 60);
        assert (presets[1].name == "Guitar (standard)");
        assert (presets[1].target (41) == 40);
        assert (presets[2].target (38) == 38);
        var custom = new Tuning ("Open G", { 38, 43, 50, 55, 59, 62 });
        assert (!custom.chromatic);
        assert (custom.target (44) == 43);
    });
    Test.add_func ("/pitch/tolerance", () => {
        var reading = new Reading ();
        double hz = 440 * Math.pow (2, 3.0 / 1200);
        for (int i = 0; i < 3; i++)
            reading.update (hz);
        assert (reading.live && Math.fabs (reading.cents - 3) < 0.01);
        assert (!reading.in_tune);
        reading.tolerance = 5;
        assert (reading.in_tune);
        reading.update (0);
        assert (!reading.in_tune);
    });
    Test.add_func ("/pitch/noise-gate", () => {
        var gate = new NoiseGate ();
        var samples = new float[Yin.FRAME];
        assert (!gate.admits (samples));

        // Sine RMS is amplitude / √2.
        for (int i = 0; i < samples.length; i++)
            samples[i] = (float) (0.004 * Math.sin (2 * Math.PI * 110 * i / Yin.RATE));
        assert (!gate.admits (samples));
        for (int i = 0; i < samples.length; i++)
            samples[i] *= 2;
        assert (gate.admits (samples));
        // Once open, the gate stays open while the note decays above the closing level.
        for (int i = 0; i < samples.length; i++)
            samples[i] *= 0.5f;
        assert (gate.admits (samples));
        for (int i = 0; i < samples.length; i++)
            samples[i] *= 0.5f;
        assert (!gate.admits (samples));
    });
    Test.run ();
}
