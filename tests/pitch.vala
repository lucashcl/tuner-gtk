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
        }
        for (int i = 0; i < samples.length; i++)
            samples[i] = (float) (0.001 * Math.sin (i));
        assert (!new NoiseGate ().accepts (NoiseGate.measure (samples), 0));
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
    Test.add_func ("/pitch/noise-calibration", () => {
        var gate = new NoiseGate ();
        var samples = new float[Yin.FRAME];
        for (int i = 0; i < samples.length; i++)
            samples[i] = (float) (0.02 * Math.sin (2 * Math.PI * 120 * i / Yin.RATE));

        double hum = NoiseGate.measure (samples);
        assert (gate.accepts (hum, 0));
        gate.start ();
        for (int i = 0; i <= 20; i++)
            assert (!gate.accepts (i == 4 ? -12 : hum, i * 100000));
        assert (gate.calibrated && !gate.calibrating);
        assert (!gate.accepts (hum, 2100000));
        assert (gate.accepts (hum + 12, 2200000));
        gate.reset ();
        assert (gate.accepts (hum, 2300000));
    });
    Test.add_func ("/pitch/frequency-stability", () => {
        var reading = new Reading ();
        reading.tuning = Tuning.GUITAR;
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
        assert (Tuning.GUITAR.target (41) == 40);
        assert (Tuning.DROP_D.target (38) == 38);
    });
    Test.run ();
}
