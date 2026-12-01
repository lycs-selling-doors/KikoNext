package com.kikonext.asr;

import java.util.ArrayList;
import java.util.List;

/**
 * Exact Java port of asmr_segmenter.segmenter (V2/V3 calibrated preset: t_on=0.65, t_off=0.45, min_speech=380ms).
 */
final class AsmrSegmenter {
    static final double HOP_MS = 20.0;
    static final double T_ON = 0.65;
    static final double T_OFF = 0.45;
    static final double NONVERBAL_SUPPRESS = 0.25;
    static final double MIN_SPEECH_MS = 380.0;
    static final double MIN_SILENCE_MS = 650.0;
    static final double PAD_LEFT_MS = 200.0;
    static final double PAD_RIGHT_MS = 200.0;
    static final double SOFT_MAX_MS = 7500.0;
    static final double HARD_MAX_MS = 8000.0;
    static final double VALLEY_WINDOW_MS = 2500.0;
    static final double MERGE_GAP_MS = 1000.0;
    static final double MERGE_MAX_MS = 7800.0;
    static final double MERGE_SHORT_MS = 1500.0;
    static final double CHANNEL_THRESHOLD = 0.65;

    record SpeechSegment(double startMs, double endMs, float meanSpeech, float maxSpeech,
                         float meanNonverbal, float leftRatio, String channel) {}

    private record FrameSpan(int start, int stop, boolean merged) {}

    interface Frames {
        float speech(int i);
        float nonverbal(int i);
        float ratio(int i);

        default double score(int i) {
            return speech(i) * (1.0 - NONVERBAL_SUPPRESS * nonverbal(i));
        }
    }

    static List<SpeechSegment> segment(float[] speech, float[] nonverbal, float[] ratios) {
        return segment(speech.length, new Frames() {
            @Override public float speech(int i) { return speech[i]; }
            @Override public float nonverbal(int i) { return nonverbal[i]; }
            @Override public float ratio(int i) { return ratios[i]; }
        });
    }

    static List<SpeechSegment> segment(int n, Frames frames) {
        List<FrameSpan> spans = splitLongSpans(speechSpans(n, frames), frames);
        spans = mergeShortSpans(spans);

        double duration = n * HOP_MS;
        double[] starts = new double[spans.size()];
        double[] ends = new double[spans.size()];
        for (int i = 0; i < spans.size(); i++) {
            FrameSpan sp = spans.get(i);
            starts[i] = Math.max(0.0, sp.start * HOP_MS - PAD_LEFT_MS);
            ends[i] = Math.min(duration, sp.stop * HOP_MS + PAD_RIGHT_MS);
        }
        for (int i = 1; i < spans.size(); i++) {
            if (ends[i - 1] > starts[i]) {
                double midpoint = (spans.get(i - 1).stop + spans.get(i).start) * HOP_MS / 2.0;
                ends[i - 1] = Math.min(ends[i - 1], midpoint);
                starts[i] = Math.max(starts[i], midpoint);
            }
        }

        List<SpeechSegment> segments = new ArrayList<>(spans.size());
        for (int i = 0; i < spans.size(); i++) {
            FrameSpan sp = spans.get(i);
            double startMs = sp.start * HOP_MS;
            double endMs = sp.stop * HOP_MS;
            double limit = sp.merged ? Math.min(HARD_MAX_MS, MERGE_MAX_MS) : HARD_MAX_MS;
            double budget = Math.max(0.0, limit - (endMs - startMs));
            double leftPad = Math.min(startMs - starts[i], Math.max(budget / 2.0, budget - (ends[i] - endMs)));
            double rightPad = Math.min(ends[i] - endMs, budget - leftPad);

            double wSum = 0.0, rWeighted = 0.0, rPlain = 0.0;
            double spSum = 0.0, nvSum = 0.0;
            float spMax = 0.0f;
            int len = sp.stop - sp.start;
            for (int f = sp.start; f < sp.stop; f++) {
                double w = frames.score(f);
                wSum += w;
                rWeighted += w * frames.ratio(f);
                rPlain += frames.ratio(f);
                float speech = frames.speech(f);
                spSum += speech;
                nvSum += frames.nonverbal(f);
                if (speech > spMax) spMax = speech;
            }
            float ratio = (float) (wSum > 0.0 ? (rWeighted / wSum) : (rPlain / len));
            String channel = "mid";
            if (ratio >= CHANNEL_THRESHOLD) channel = "left";
            else if (ratio <= 1.0 - CHANNEL_THRESHOLD) channel = "right";

            segments.add(new SpeechSegment(
                    startMs - leftPad, endMs + rightPad,
                    (float) (spSum / len), spMax, (float) (nvSum / len),
                    ratio, channel
            ));
        }
        return segments;
    }

    private static List<FrameSpan> speechSpans(int n, Frames frames) {
        int minSpeech = (int) Math.ceil(MIN_SPEECH_MS / HOP_MS);
        int minSilence = Math.max(1, (int) Math.ceil(MIN_SILENCE_MS / HOP_MS));
        List<FrameSpan> spans = new ArrayList<>();
        int start = -1;
        int silenceStart = -1;
        for (int f = 0; f < n; f++) {
            double p = frames.score(f);
            if (start < 0) {
                if (p >= T_ON) start = f;
            } else if (p >= T_OFF) {
                silenceStart = -1;
            } else {
                if (silenceStart < 0) silenceStart = f;
                if (f - silenceStart + 1 >= minSilence) {
                    if (silenceStart - start >= minSpeech) {
                        spans.add(new FrameSpan(start, silenceStart, false));
                    }
                    start = -1;
                    silenceStart = -1;
                }
            }
        }
        if (start >= 0) {
            int stop = silenceStart < 0 ? n : silenceStart;
            if (stop - start >= minSpeech) {
                spans.add(new FrameSpan(start, stop, false));
            }
        }
        return spans;
    }

    private static List<FrameSpan> mergeShortSpans(List<FrameSpan> spans) {
        List<FrameSpan> merged = new ArrayList<>();
        for (FrameSpan sp : spans) {
            if (!merged.isEmpty()) {
                FrameSpan prev = merged.get(merged.size() - 1);
                double gapMs = (sp.start - prev.stop) * HOP_MS;
                double shorterMs = Math.min(prev.stop - prev.start, sp.stop - sp.start) * HOP_MS;
                if (gapMs > 0 && gapMs <= MERGE_GAP_MS
                        && (sp.stop - prev.start) * HOP_MS <= Math.min(MERGE_MAX_MS, HARD_MAX_MS)
                        && shorterMs <= MERGE_SHORT_MS) {
                    merged.set(merged.size() - 1, new FrameSpan(prev.start, sp.stop, true));
                    continue;
                }
            }
            merged.add(sp);
        }
        return merged;
    }

    private static List<FrameSpan> splitLongSpans(List<FrameSpan> spans, Frames frames) {
        int hardFrames = (int) Math.floor(HARD_MAX_MS / HOP_MS);
        int minFrames = (int) Math.ceil(MIN_SPEECH_MS / HOP_MS);
        int valleyStart = (int) Math.ceil((SOFT_MAX_MS - VALLEY_WINDOW_MS) / HOP_MS);
        List<FrameSpan> split = new ArrayList<>();
        for (FrameSpan sp : spans) {
            int start = sp.start;
            int stop = sp.stop;
            while ((stop - start) * HOP_MS > SOFT_MAX_MS && stop - start > 1) {
                int earliest = start + Math.max(1, Math.max(minFrames, valleyStart));
                int latest = Math.min(start + hardFrames, stop - minFrames);
                if (latest < earliest) {
                    if (stop - start <= hardFrames && stop - start < 2 * minFrames) break;
                    latest = Math.min(start + hardFrames, stop - 1);
                    earliest = Math.min(earliest, latest);
                }
                int cut = latest;
                float minVal = frames.speech(latest);
                for (int idx = latest; idx >= earliest; idx--) {
                    float speech = frames.speech(idx);
                    if (speech < minVal) {
                        minVal = speech;
                        cut = idx;
                    }
                }
                if (stop - start <= hardFrames) {
                    float leftMax = 0f, rightMax = 0f;
                    for (int idx = start; idx < cut; idx++) {
                        float speech = frames.speech(idx);
                        if (speech > leftMax) leftMax = speech;
                    }
                    for (int idx = cut; idx < stop; idx++) {
                        float speech = frames.speech(idx);
                        if (speech > rightMax) rightMax = speech;
                    }
                    if (frames.speech(cut) >= Math.min(leftMax, rightMax)) break;
                }
                split.add(new FrameSpan(start, cut, false));
                start = cut;
            }
            split.add(new FrameSpan(start, stop, false));
        }
        return split;
    }

    static short[] downmixSegment(float[] leftPcm, float[] rightPcm, int totalSamples, SpeechSegment seg) {
        int start = Math.max(0, Math.min(totalSamples, (int) Math.round(seg.startMs * StereoPcenExtractor.SAMPLE_RATE / 1000.0)));
        int stop = Math.max(start, Math.min(totalSamples, (int) Math.round(seg.endMs * StereoPcenExtractor.SAMPLE_RATE / 1000.0)));
        float leftGain = switch (seg.channel) {
            case "left" -> 0.85f;
            case "right" -> 0.15f;
            default -> 0.5f;
        };
        float rightGain = 1.0f - leftGain;
        short[] out = new short[stop - start];
        for (int i = 0; i < out.length; i++) {
            float m = leftGain * leftPcm[start + i] + rightGain * rightPcm[start + i];
            int s = Math.round(m * 32768.0f);
            if (s < -32768) s = -32768;
            else if (s > 32767) s = 32767;
            out[i] = (short) s;
        }
        return out;
    }
}
