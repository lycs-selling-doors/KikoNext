package com.kikonext.asr;

import java.io.IOException;

/**
 * Streaming-capable 50 Hz Stereo PCEN extractor matching asmr_segmenter.features.StereoPcenExtractor.
 * Input: 16 kHz stereo float PCM (2 channels).
 * Output per frame: 3 x 64 features [max(PCEN_L, PCEN_R), |PCEN_L - PCEN_R|, norm_mean_log_mel] + left_ratio.
 */
final class StereoPcenExtractor {
    static final int SAMPLE_RATE = 16_000;
    static final int N_FFT = 512;
    static final int HOP_LENGTH = 320;
    static final int N_MELS = 64;
    static final int N_BINS = N_FFT / 2 + 1; // 257
    static final float F_MIN = 50.0f;
    static final float F_MAX = 7800.0f;
    private static final double SMOOTH = -Math.expm1(-((double) HOP_LENGTH) / (SAMPLE_RATE * 0.5));
    private static final double EPS = 1e-8;
    private static final double LOG_FLOOR = 1e-10;
    private static final double PCEN_GAIN = 0.98;
    private static final double PCEN_BIAS = 2.0;
    private static final double SQRT_BIAS = Math.sqrt(PCEN_BIAS);

    private final float[] window = new float[N_FFT];
    private final float windowSum;
    private final float[][] melBank = new float[N_MELS][N_BINS];

    // Precomputed radix-2 FFT tables for N_FFT = 512
    private final int[] bitRev = new int[N_FFT];
    private final double[] cosTable = new double[N_FFT / 2];
    private final double[] sinTable = new double[N_FFT / 2];

    // Streaming IIR state for smoothed mel across chunks
    private final double[][] smoothed = new double[2][N_MELS];
    private boolean hasState = false;

    StereoPcenExtractor() {
        double wSum = 0.0;
        for (int n = 0; n < N_FFT; n++) {
            window[n] = (float) (0.5 * (1.0 - Math.cos(2.0 * Math.PI * n / N_FFT)));
            wSum += window[n];
        }
        windowSum = (float) wSum;

        double low = 2595.0 * Math.log10(1.0 + F_MIN / 700.0);
        double high = 2595.0 * Math.log10(1.0 + F_MAX / 700.0);
        double[] edges = new double[N_MELS + 2];
        for (int i = 0; i < N_MELS + 2; i++) {
            double mel = low + (high - low) * i / (N_MELS + 1);
            edges[i] = 700.0 * (Math.pow(10.0, mel / 2595.0) - 1.0);
        }
        for (int m = 0; m < N_MELS; m++) {
            double left = edges[m];
            double center = edges[m + 1];
            double right = edges[m + 2];
            double dRise = center - left;
            double dFall = right - center;
            for (int k = 0; k < N_BINS; k++) {
                double freq = k * ((double) SAMPLE_RATE / N_FFT);
                double rise = (freq - left) / dRise;
                double fall = (right - freq) / dFall;
                melBank[m][k] = (float) Math.max(0.0, Math.min(rise, fall));
            }
        }

        int logN = 9; // 2^9 = 512
        for (int i = 0; i < N_FFT; i++) {
            int rev = 0;
            for (int b = 0; b < logN; b++) {
                rev = (rev << 1) | ((i >> b) & 1);
            }
            bitRev[i] = rev;
        }
        for (int k = 0; k < N_FFT / 2; k++) {
            double angle = -2.0 * Math.PI * k / N_FFT;
            cosTable[k] = Math.cos(angle);
            sinTable[k] = Math.sin(angle);
        }
    }

    void reset() {
        hasState = false;
        for (int c = 0; c < 2; c++) {
            java.util.Arrays.fill(smoothed[c], 0.0);
        }
    }

    record ChunkFeatures(float[] tensorNCHW, float[] leftRatio, int frames) {}

    /**
     * Extract features for frame indices [frameStart, frameEnd) given full stereo PCM.
     * tensorNCHW layout: (1, 3, 64, T) row-major flat float array.
     */
    ChunkFeatures extractFrameRange(float[] leftPcm, float[] rightPcm, int totalSamples,
                                    int frameStart, int frameEnd, boolean isMonoTrack) {
        long rawStart = (long) frameStart * HOP_LENGTH - N_FFT / 2;
        return extract(leftPcm, rightPcm, totalSamples, rawStart, frameEnd - frameStart, isMonoTrack);
    }

    ChunkFeatures extractWindow(StereoAudioDecoder.Reader pcm, int frameStart, int frameEnd, boolean isMonoTrack)
            throws IOException {
        int frames = frameEnd - frameStart;
        int frameSamples = Math.multiplyExact(frames - 1, HOP_LENGTH);
        var window = pcm.readWindow((long) frameStart * HOP_LENGTH, frameSamples, N_FFT / 2, N_FFT / 2);
        return extract(window.left(), window.right(), window.left().length, 0, frames, isMonoTrack);
    }

    private ChunkFeatures extract(float[] leftPcm, float[] rightPcm, int samples,
                                  long firstRawSample, int frames, boolean isMonoTrack) {
        float[] features = new float[3 * N_MELS * frames];
        float[] leftRatio = new float[frames];

        double[] re = new double[N_FFT];
        double[] im = new double[N_FFT];
        double[] power = new double[N_BINS];
        double[][] mel = new double[2][N_MELS];
        double[] energy = new double[2];
        double[][] pcen = new double[2][N_MELS];

        float invNorm = 1.0f / windowSum;
        float invNormSq = invNorm * invNorm;

        for (int fi = 0; fi < frames; fi++) {
            long rawStart = firstRawSample + (long) fi * HOP_LENGTH;

            for (int c = 0; c < 2; c++) {
                float[] src = (c == 0) ? leftPcm : rightPcm;
                double eSum = 0.0;
                for (int n = 0; n < N_FFT; n++) {
                    long idx = rawStart + n;
                    double s = (idx >= 0 && idx < samples) ? (src[(int) idx] * window[n]) : 0.0;
                    eSum += s * s;
                    int rev = bitRev[n];
                    re[rev] = s;
                    im[rev] = 0.0;
                }
                energy[c] = eSum;
                fftInPlace(re, im);

                for (int k = 0; k < N_BINS; k++) {
                    power[k] = (re[k] * re[k] + im[k] * im[k]) * invNormSq;
                }
                for (int m = 0; m < N_MELS; m++) {
                    float[] bankRow = melBank[m];
                    double acc = 0.0;
                    for (int k = 0; k < N_BINS; k++) {
                        acc += power[k] * bankRow[k];
                    }
                    mel[c][m] = acc;
                }
            }

            double totalE = energy[0] + energy[1];
            leftRatio[fi] = (!isMonoTrack && totalE > 0.0) ? (float) (energy[0] / totalE) : 0.5f;

            for (int m = 0; m < N_MELS; m++) {
                for (int c = 0; c < 2; c++) {
                    double mv = mel[c][m];
                    double sm = (!hasState && fi == 0)
                            ? mv
                            : (1.0 - SMOOTH) * smoothed[c][m] + SMOOTH * mv;
                    smoothed[c][m] = sm;
                    pcen[c][m] = Math.sqrt(mv / Math.pow(sm + EPS, PCEN_GAIN) + PCEN_BIAS) - SQRT_BIAS;
                }
                double pL = pcen[0][m];
                double pR = pcen[1][m];
                double maxP = Math.max(pL, pR);
                double asym = isMonoTrack ? 0.0 : Math.abs(pL - pR);
                double lmL = Math.log10(Math.max(mel[0][m], LOG_FLOOR));
                double lmR = Math.log10(Math.max(mel[1][m], LOG_FLOOR));
                double logMel = Math.max(0.0, Math.min(1.0, (0.5 * (lmL + lmR) + 10.0) / 10.0));

                features[0 * N_MELS * frames + m * frames + fi] = (float) maxP;
                features[1 * N_MELS * frames + m * frames + fi] = (float) asym;
                features[2 * N_MELS * frames + m * frames + fi] = (float) logMel;
            }
            hasState = true;
        }
        return new ChunkFeatures(features, leftRatio, frames);
    }

    private void fftInPlace(double[] re, double[] im) {
        for (int size = 2; size <= N_FFT; size <<= 1) {
            int half = size >> 1;
            int step = N_FFT / size;
            for (int i = 0; i < N_FFT; i += size) {
                for (int j = 0; j < half; j++) {
                    int tw = j * step;
                    double wr = cosTable[tw];
                    double wi = sinTable[tw];
                    int even = i + j;
                    int odd = even + half;
                    double tr = wr * re[odd] - wi * im[odd];
                    double ti = wr * im[odd] + wi * re[odd];
                    re[odd] = re[even] - tr;
                    im[odd] = im[even] - ti;
                    re[even] += tr;
                    im[even] += ti;
                }
            }
        }
    }
}
