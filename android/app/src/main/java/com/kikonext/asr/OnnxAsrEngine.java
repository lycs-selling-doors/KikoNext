package com.kikonext.asr;

import ai.onnxruntime.NodeInfo;
import ai.onnxruntime.OnnxJavaType;
import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;
import ai.onnxruntime.TensorInfo;
import okhttp3.Call;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.nio.IntBuffer;
import java.nio.LongBuffer;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.TreeMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import java.util.regex.Pattern;

final class OnnxAsrEngine implements AsrInferenceBackend {
    private static final String BACKEND = "ONNX";
    private static final int RATE = 16000, WINDOW = 400, HOP = 160, FFT = 512, BINS = 80;
    private static final Pattern TOKEN_ID = Pattern.compile("(.+?)\\s+(\\d+)");
    private static final Pattern TAG = Pattern.compile("<\\|[^<>]*\\|>");
    private static final Pattern KALDI_SHIFT = Pattern.compile("<AddShift>[^\\[]*\\[([^\\]]+)\\]", Pattern.DOTALL);
    private static final Pattern KALDI_SCALE = Pattern.compile("<Rescale>[^\\[]*\\[([^\\]]+)\\]", Pattern.DOTALL);
    private static final double[][] MEL_FILTERS = melFilters();
    private static final double[] HANN = hann();

    private record Layout(String speech, TensorInfo features, int dimension, boolean transposed,
                          Map<String, TensorInfo> controls, String logits, String outputLength, TensorInfo output,
                          int languageId, int textNormId, double sampleScale) {}

    private record Loaded(AsrModelManager.ModelFiles files, int threads, OrtSession session, Layout layout,
                          List<String> tokens, Cmvn cmvn, long loadMs, NanoTranscriber nano) {}

    record Cmvn(float[] shift, float[] scale) {
        int dimension() { return shift.length; }

        void apply(float[][] features) {
            for (var frame : features) {
                for (int i = 0; i < frame.length; i++) frame[i] = (frame[i] + shift[i]) * scale[i];
            }
        }
    }

    private final AsrModelManager models;
    private final AsrSettingsStore settings;
    private final AsrRuntimeLog log;
    private final Consumer<Map<String, Object>> emit;
    private final java.util.concurrent.ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor();
    private volatile Loaded loaded;
    private final Object idleLock = new Object();
    private ScheduledFuture<?> idleTask;
    private long idleGeneration;

    OnnxAsrEngine(AsrModelManager models, AsrSettingsStore settings, AsrRuntimeLog log,
                  Consumer<Map<String, Object>> emit) {
        this.models = models;
        this.settings = settings;
        this.log = log;
        this.emit = emit;
    }

    @Override public Map<String, Object> runtimeInfo() {
        var current = loaded;
        var result = new LinkedHashMap<String, Object>();
        result.put("activeModelId", current == null ? settings.get().activeModelId() : current.files().entry().id());
        result.put("activeBackend", current == null ? null : BACKEND);
        result.put("supportedBackends", List.of(BACKEND));
        result.put("modelLoaded", current != null);
        result.put("activeAffinityMask", null);
        return result;
    }

    @Override public synchronized String ensureLoaded(AsrSettingsStore.Settings configuration, Runnable checkpoint)
            throws IOException, OrtException {
        stopIdle();
        try {
            load(configuration, checkpoint);
            return BACKEND;
        } finally {
            scheduleIdle();
        }
    }

    private Loaded load(AsrSettingsStore.Settings configuration, Runnable checkpoint) throws IOException, OrtException {
        checkpoint.run();
        var files = models.files(configuration.activeModelId());
        if (!"onnx".equals(files.entry().format())) throw new IOException("Select an ONNX ASR model");
        int threads = configuration.resolveEffectiveConfig(new CpuTopology.Snapshot(List.of(), false)).threads();
        if (loaded != null && loaded.files().equals(files) && loaded.threads() == threads) return loaded;
        closeSession();
        long start = System.nanoTime();
        if (AsrModelManager.NANO_ID.equals(files.entry().id())) {
            var nano = new NanoTranscriber(files, threads);
            loaded = new Loaded(files, threads, null, null, List.of(), null,
                    TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start), nano);
            log.add("INFO", "模型", "已加载 · ONNX · " + TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start) + " ms");
            publish();
            return loaded;
        }
        var tokens = readTokens(files.tokens());
        OrtSession session = open(files.main(), threads);
        boolean success = false;
        try {
            var layout = layout(session);
            var cmvn = files.cmvn() == null ? embeddedCmvn(session.getMetadata().getCustomMetadata()) : readCmvn(files.cmvn());
            long vocabulary = layout.output().getShape()[layout.output().getShape().length - 1];
            if (vocabulary > 0 && vocabulary != tokens.size()) throw new IOException("Token count differs from model vocabulary");
            if (cmvn != null && cmvn.dimension() != layout.dimension() && cmvn.dimension() != BINS) {
                throw new IOException("CMVN dimension differs from model features");
            }
            checkpoint.run();
            loaded = new Loaded(files, threads, session, layout, tokens, cmvn,
                    TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start), null);
            success = true;
            log.add("INFO", "模型", "已加载 · ONNX · " + TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start) + " ms");
            publish();
            return loaded;
        } finally {
            if (!success) session.close();
        }
    }

    static Map<String, Object> inspectModel(File onnxFile) throws IOException, OrtException {
        try (var session = open(onnxFile, 1)) {
            var layout = layout(session);
            return Map.of("featureDimension", layout.dimension(), "featureInput", layout.speech(), "logitsOutput",
                    layout.logits(), "inputs", tensorMetadata(session.getInputInfo()),
                    "outputs", tensorMetadata(session.getOutputInfo()));
        }
    }

    private static OrtSession open(File file, int threads) throws OrtException {
        try (var options = new OrtSession.SessionOptions()) {
            options.setIntraOpNumThreads(threads);
            options.setInterOpNumThreads(1);
            return OrtEnvironment.getEnvironment().createSession(file.getAbsolutePath(), options);
        }
    }

    private static List<Map<String, Object>> tensorMetadata(Map<String, NodeInfo> nodes) {
        var metadata = new ArrayList<Map<String, Object>>();
        nodes.forEach((name, node) -> {
            if (node.getInfo() instanceof TensorInfo info) {
                metadata.add(Map.of("name", name, "type", info.type.name(), "shape",
                        Arrays.stream(info.getShape()).boxed().collect(Collectors.toList())));
            }
        });
        return metadata;
    }

    private static Layout layout(OrtSession session) throws IOException, OrtException {
        var inputs = session.getInputInfo();
        String speech = null;
        TensorInfo features = null;
        var controls = new LinkedHashMap<String, TensorInfo>();
        var controlKinds = new java.util.HashSet<String>();
        for (var entry : inputs.entrySet()) {
            String name = entry.getKey();
            if (!(entry.getValue().getInfo() instanceof TensorInfo info)) throw new IOException("Expected ONNX tensor inputs");
            var shape = info.getShape();
            if (info.type == OnnxJavaType.FLOAT && (shape.length == 2 || shape.length == 3)) {
                if (features != null) throw new IOException("Expected one ONNX feature input");
                speech = name;
                features = info;
            } else {
                String kind = controlKind(name);
                if (kind == null || !controlKinds.add(kind) || !isInteger(info) || shape.length > 2
                        || Arrays.stream(shape).anyMatch(dim -> dim > 1 || dim == 0)) {
                    throw new IOException("Unsupported ONNX input " + name);
                }
                controls.put(name, info);
            }
        }
        if (features == null) throw new IOException("Expected float log-Mel features as an ONNX input");
        var shape = features.getShape();
        if (shape.length == 3 && (shape[0] > 1 || shape[0] == 0)) throw new IOException("Expected ONNX batch size one");
        long last = shape[shape.length - 1], previous = shape[shape.length - 2];
        boolean transposed = last != 80 && last != 560 && (previous == 80 || previous == 560);
        long dimension = transposed ? previous : last;
        if (dimension < 0) dimension = 80;
        if (dimension != 80 && dimension != 560) throw new IOException("Expected 80- or 560-bin ONNX features");
        long time = transposed ? last : previous;
        if (time == 0 || time > Integer.MAX_VALUE / dimension) throw new IOException("Unsupported ONNX time dimension");

        String logits = null, outputLength = null;
        TensorInfo output = null;
        int score = -1;
        for (var entry : session.getOutputInfo().entrySet()) {
            if (!(entry.getValue().getInfo() instanceof TensorInfo info)) continue;
            String name = entry.getKey().toLowerCase(Locale.ROOT);
            var dims = info.getShape();
            if (isInteger(info) && dims.length <= 2 && (name.contains("len") || name.equals("token_num"))) {
                outputLength = entry.getKey();
            }
            if (info.type != OnnxJavaType.FLOAT) continue;
            if ((dims.length != 2 && dims.length != 3) || (dims.length == 3 && (dims[0] > 1 || dims[0] == 0))
                    || dims[dims.length - 1] == 0 || dims[dims.length - 1] == 1) continue;
            int candidate = name.contains("logit") || name.contains("ctc") || name.contains("am_scores") ? 2
                    : name.contains("log_prob") || name.contains("output") ? 1 : 0;
            if (candidate > score) {
                score = candidate;
                logits = entry.getKey();
                output = info;
            }
        }
        if (output == null) throw new IOException("Expected [T,V] or [1,T,V] FLOAT (32-bit) logits from the ONNX model");
        var metadata = session.getMetadata().getCustomMetadata();
        double sampleScale = "0".equals(metadata.get("normalize_samples")) ? 32768 : 1;
        return new Layout(speech, features, (int) dimension, transposed, controls, logits, outputLength, output,
                metadataInt(metadata, "lang_auto", 0), metadataInt(metadata, "without_itn", 15), sampleScale);
    }

    private static int metadataInt(Map<String, String> metadata, String key, int fallback) throws IOException {
        try { return Integer.parseInt(metadata.getOrDefault(key, Integer.toString(fallback)).strip()); }
        catch (NumberFormatException invalid) { throw new IOException("Invalid ONNX metadata " + key, invalid); }
    }

    private static Cmvn embeddedCmvn(Map<String, String> metadata) throws IOException {
        String shift = metadata.get("neg_mean"), scale = metadata.get("inv_stddev");
        if (shift == null && scale == null) return null;
        if (shift == null || scale == null) throw new IOException("Incomplete ONNX CMVN metadata");
        try { return checkedCmvn(vector(shift), vector(scale)); }
        catch (NumberFormatException invalid) { throw new IOException("Invalid ONNX CMVN metadata", invalid); }
    }

    private static boolean isInteger(TensorInfo info) {
        return info.type == OnnxJavaType.INT32 || info.type == OnnxJavaType.INT64;
    }

    private static String controlKind(String inputName) {
        String name = inputName.toLowerCase(Locale.ROOT).replace("_", "");
        return switch (name) {
            case "language", "languageid", "lang", "langid" -> "language";
            case "textnorm", "textnormid", "useitn" -> "textnorm";
            case "len", "length", "lengths", "speechlength", "speechlengths", "xlength", "xlengths",
                    "inputlength", "inputlengths", "featurelength", "featurelengths", "featslength",
                    "featslengths", "speechlens", "xlens" -> "length";
            default -> null;
        };
    }

    @Override public synchronized Recognition transcribe(byte[] pcm, AsrSettingsStore.Settings configuration,
            Runnable checkpoint, AtomicReference<Call> callRef, Consumer<String> backendConsumer) throws IOException, OrtException {
        stopIdle();
        try {
            var current = load(configuration, checkpoint);
            backendConsumer.accept(BACKEND);
            return recognize(current, pcm, checkpoint);
        } finally {
            scheduleIdle();
        }
    }

    private static Recognition recognize(Loaded model, byte[] pcm, Runnable checkpoint) throws IOException, OrtException {
        long start = System.nanoTime();
        if (model.nano() != null) {
            String text = model.nano().recognize(pcm, checkpoint);
            return new Recognition(text, (System.nanoTime() - start) / 1e9, true);
        }
        var layout = model.layout();
        var cmvn = model.cmvn();
        float[][] features = fbank(pcm, layout.sampleScale(), checkpoint);
        if (cmvn != null && cmvn.dimension() == BINS) cmvn.apply(features);
        if (layout.dimension() == 560) features = stackFeatures(features);
        if (cmvn != null && cmvn.dimension() == 560) cmvn.apply(features);
        var env = OrtEnvironment.getEnvironment();
        var tensors = new LinkedHashMap<String, OnnxTensor>();
        try {
            long[] shape = layout.features().getShape();
            int timeAxis = shape.length - (layout.transposed() ? 1 : 2);
            int featureAxis = shape.length - (layout.transposed() ? 2 : 1);
            int frames = shape[timeAxis] < 0 ? features.length : Math.toIntExact(shape[timeAxis]);
            if (frames < features.length) throw new IOException("Audio exceeds the ONNX model's fixed frame count");
            if (shape.length == 3) shape[0] = 1;
            shape[timeAxis] = frames;
            shape[featureAxis] = layout.dimension();
            var data = new float[Math.multiplyExact(frames, layout.dimension())];
            for (int frame = 0; frame < features.length; frame++) {
                if (layout.transposed()) {
                    for (int bin = 0; bin < layout.dimension(); bin++) data[bin * frames + frame] = features[frame][bin];
                } else {
                    System.arraycopy(features[frame], 0, data, frame * layout.dimension(), layout.dimension());
                }
            }
            tensors.put(layout.speech(), OnnxTensor.createTensor(env, FloatBuffer.wrap(data), shape));
            for (var control : layout.controls().entrySet()) {
                String name = control.getKey();
                int value = switch (controlKind(name)) {
                    case "length" -> features.length;
                    case "language" -> layout.languageId();
                    case "textnorm" -> "useitn".equals(name.toLowerCase(Locale.ROOT).replace("_", "")) ? 0 : layout.textNormId();
                    default -> throw new AssertionError(name);
                };
                var info = control.getValue();
                var dims = info.getShape();
                Arrays.fill(dims, 1);
                var tensor = info.type == OnnxJavaType.INT64
                        ? OnnxTensor.createTensor(env, LongBuffer.wrap(new long[]{value}), dims)
                        : OnnxTensor.createTensor(env, IntBuffer.wrap(new int[]{value}), dims);
                tensors.put(name, tensor);
            }
            checkpoint.run();
            var outputs = layout.outputLength() == null ? java.util.Set.of(layout.logits())
                    : java.util.Set.of(layout.logits(), layout.outputLength());
            try (var result = model.session().run(tensors, outputs)) {
                checkpoint.run();
                var tensor = (OnnxTensor) result.get(layout.logits()).orElseThrow();
                long[] dims = tensor.getInfo().getShape();
                int vocabulary = Math.toIntExact(dims[dims.length - 1]);
                int outputFrames = Math.toIntExact(dims[dims.length - 2]);
                if (vocabulary != model.tokens().size()) throw new IOException("Token count differs from model vocabulary");
                if (layout.outputLength() != null) {
                    var length = (OnnxTensor) result.get(layout.outputLength()).orElseThrow();
                    long actual = length.getInfo().type == OnnxJavaType.INT64
                            ? length.getLongBuffer().get() : length.getIntBuffer().get();
                    outputFrames = (int) Math.max(0, Math.min(outputFrames, actual));
                }
                String text = decode(tensor.getFloatBuffer(), outputFrames, model.tokens(), checkpoint);
                return new Recognition(text, (System.nanoTime() - start) / 1_000_000_000.0, true);
            }
        } finally {
            tensors.values().forEach(OnnxTensor::close);
        }
    }

    static String decode(FloatBuffer logits, int frames, List<String> tokens, Runnable checkpoint) {
        var text = new StringBuilder();
        int previous = -1;
        for (int frame = 0; frame < frames; frame++) {
            if ((frame & 31) == 0) checkpoint.run();
            int best = 0;
            float score = logits.get();
            for (int id = 1; id < tokens.size(); id++) {
                float value = logits.get();
                if (value > score) {
                    best = id;
                    score = value;
                }
            }
            if (best != 0 && best != previous) text.append(tokens.get(best));
            previous = best;
        }
        return TAG.matcher(text).replaceAll("").replace('▁', ' ').replace("<space>", " ").strip();
    }

    static List<String> readTokens(File file) throws IOException {
        var lines = Files.readAllLines(file.toPath());
        var indexed = new TreeMap<Integer, String>();
        var plain = new ArrayList<String>();
        try {
            for (int i = 0; i < lines.size(); i++) {
                String line = lines.get(i).strip();
                if (i == 0) line = line.replaceFirst("^\uFEFF", "").strip();
                if (line.isEmpty()) continue;
                var match = TOKEN_ID.matcher(line);
                if (match.matches()) {
                    if (indexed.putIfAbsent(Integer.parseInt(match.group(2)), match.group(1)) != null) {
                        throw new IOException("Duplicate token ID");
                    }
                } else {
                    plain.add(line);
                }
            }
        } catch (NumberFormatException invalid) {
            throw new IOException("Invalid token ID", invalid);
        }
        if (indexed.isEmpty() && !plain.isEmpty()) return List.copyOf(plain);
        if (indexed.isEmpty() || !plain.isEmpty() || indexed.firstKey() != 0 || indexed.lastKey() != indexed.size() - 1) {
            throw new IOException("Expected UTF-8 tokens in order or with contiguous IDs starting at zero");
        }
        return List.copyOf(indexed.values());
    }

    static Cmvn readCmvn(File file) throws IOException {
        String contents = String.join("\n", Files.readAllLines(file.toPath())).strip().replaceFirst("^\uFEFF", "");
        try {
            if (contents.startsWith("{")) {
                var json = new JSONObject(contents);
                if (json.has("mean")) {
                    var mean = vector(json.getJSONArray("mean"));
                    var std = vector(json.getJSONArray("std"));
                    for (int i = 0; i < mean.length; i++) mean[i] = -mean[i];
                    for (int i = 0; i < std.length; i++) {
                        if (!(std[i] > 0)) throw new IOException("CMVN standard deviations must be positive");
                        std[i] = 1f / std[i];
                    }
                    return checkedCmvn(mean, std);
                }
                if (json.has("neg_mean")) {
                    return checkedCmvn(vector(json.getJSONArray("neg_mean")), vector(json.getJSONArray("inv_stddev")));
                }
                return checkedCmvn(vector(json.getJSONArray("shift")), vector(json.getJSONArray("scale")));
            }
            var shift = KALDI_SHIFT.matcher(contents);
            var scale = KALDI_SCALE.matcher(contents);
            if (shift.find() && scale.find()) return checkedCmvn(vector(shift.group(1)), vector(scale.group(1)));
            String[] lines = contents.split("\\R");
            if (lines.length == 2) return checkedCmvn(vector(lines[0]), vector(lines[1]));
            throw new IOException("Expected CMVN shift/scale or mean/std statistics");
        } catch (JSONException | NumberFormatException invalid) {
            throw new IOException("Invalid CMVN statistics", invalid);
        }
    }

    private static float[] vector(JSONArray array) throws JSONException {
        var values = new float[array.length()];
        for (int i = 0; i < values.length; i++) values[i] = (float) array.getDouble(i);
        return values;
    }

    private static float[] vector(String text) {
        String[] fields = text.strip().split("[\\s,]+");
        var values = new float[fields.length];
        for (int i = 0; i < values.length; i++) values[i] = Float.parseFloat(fields[i]);
        return values;
    }

    private static Cmvn checkedCmvn(float[] shift, float[] scale) throws IOException {
        if ((shift.length != BINS && shift.length != 7 * BINS) || shift.length != scale.length) {
            throw new IOException("Expected 80 or 560 CMVN coefficients per vector");
        }
        for (int i = 0; i < shift.length; i++) {
            if (!Float.isFinite(shift[i]) || !Float.isFinite(scale[i]) || scale[i] <= 0) {
                throw new IOException("Invalid CMVN coefficient");
            }
        }
        return new Cmvn(shift, scale);
    }

    static float[][] fbank(byte[] pcm, Runnable checkpoint) { return fbank(pcm, 1, checkpoint); }

    private static float[][] fbank(byte[] pcm, double sampleScale, Runnable checkpoint) {
        int samples = pcm.length / 2;
        var audio = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer();
        int frames = Math.max(1, 1 + (samples - WINDOW) / HOP);
        var features = new float[frames][BINS];
        var real = new double[FFT];
        var imag = new double[FFT];
        var power = new double[FFT / 2 + 1];
        double pcmScale = sampleScale / 32768.0;
        for (int frame = 0; frame < frames; frame++) {
            if ((frame & 15) == 0) checkpoint.run();
            int start = frame * HOP;
            Arrays.fill(real, 0);
            Arrays.fill(imag, 0);
            for (int i = 0; i < WINDOW && start + i < samples; i++) {
                real[i] = audio.get(start + i) * pcmScale * HANN[i];
            }
            fft(real, imag);
            for (int i = 0; i < power.length; i++) power[i] = real[i] * real[i] + imag[i] * imag[i];
            for (int bin = 0; bin < BINS; bin++) {
                double energy = 0;
                for (int i = 0; i < power.length; i++) energy += power[i] * MEL_FILTERS[bin][i];
                features[frame][bin] = (float) Math.log(Math.max(1e-10, energy));
            }
        }
        return features;
    }

    static float[][] stackFeatures(float[][] features) {
        var stacked = new float[(features.length + 5) / 6][7 * BINS];
        for (int frame = 0; frame < stacked.length; frame++) {
            for (int offset = 0; offset < 7; offset++) {
                int source = Math.min(features.length - 1, Math.max(0, frame * 6 + offset - 3));
                System.arraycopy(features[source], 0, stacked[frame], offset * BINS, BINS);
            }
        }
        return stacked;
    }

    private static double[] hann() {
        var window = new double[WINDOW];
        for (int i = 0; i < WINDOW; i++) window[i] = .5 - .5 * Math.cos(2 * Math.PI * i / (WINDOW - 1));
        return window;
    }

    private static double mel(double hz) { return 1127 * Math.log1p(hz / 700); }

    private static double[][] melFilters() {
        var filters = new double[BINS][FFT / 2 + 1];
        double low = mel(20);
        double step = (mel(RATE / 2.0) - low) / (BINS + 1);
        for (int bin = 0; bin < BINS; bin++) {
            double center = low + (bin + 1) * step;
            for (int i = 0; i < filters[bin].length; i++) {
                filters[bin][i] = Math.max(0, 1 - Math.abs(mel((double) i * RATE / FFT) - center) / step);
            }
        }
        return filters;
    }

    private static void fft(double[] real, double[] imag) {
        for (int i = 0; i < FFT; i++) {
            int reversed = Integer.reverse(i) >>> (32 - Integer.numberOfTrailingZeros(FFT));
            if (i < reversed) {
                double value = real[i];
                real[i] = real[reversed];
                real[reversed] = value;
            }
        }
        for (int size = 2; size <= FFT; size *= 2) {
            int half = size / 2;
            for (int k = 0; k < half; k++) {
                double angle = -2 * Math.PI * k / size;
                double cos = Math.cos(angle), sin = Math.sin(angle);
                for (int i = k; i < FFT; i += size) {
                    int j = i + half;
                    double re = cos * real[j] - sin * imag[j], im = sin * real[j] + cos * imag[j];
                    real[j] = real[i] - re;
                    imag[j] = imag[i] - im;
                    real[i] += re;
                    imag[i] += im;
                }
            }
        }
    }

    @Override public synchronized Map<String, Object> selfTest(AsrSettingsStore.Settings configuration, Runnable checkpoint) {
        stopIdle();
        try {
            var current = load(configuration, checkpoint);
            recognize(current, new byte[RATE * 4], checkpoint);
            return selfTestResult(true, current.loadMs(), "ONNX inference verified");
        } catch (Exception failure) {
            closeSession();
            String message = failure instanceof IOException ? failure.getMessage() : "ONNX inference self-test failed";
            log.add("ERROR", "self-test", message);
            return selfTestResult(false, 0, message);
        } finally {
            scheduleIdle();
        }
    }

    private static Map<String, Object> selfTestResult(boolean ok, long loadMs, String message) {
        return Map.of("ok", ok, "backend", BACKEND, "offloadedLayers", 0, "totalLayers", 0,
                "loadMs", loadMs, "message", message);
    }

    @Override public synchronized void unload() {
        stopIdle();
        closeSession();
    }

    private void closeSession() {
        var previous = loaded;
        if (previous == null) return;
        loaded = null;
        log.add("INFO", "模型", "关闭会话 · ONNX");
        try { if (previous.nano() != null) previous.nano().close(); else previous.session().close(); }
        catch (OrtException failure) { log.add("WARN", BACKEND, "Could not close the ONNX session"); }
        publish();
    }

    void refreshIdleTimer() { scheduleIdle(); }

    private void stopIdle() {
        synchronized (idleLock) {
            idleGeneration++;
            if (idleTask != null) idleTask.cancel(false);
            idleTask = null;
        }
    }

    private void scheduleIdle() {
        synchronized (idleLock) {
            stopIdle();
            int minutes = settings.get().idleUnloadMinutes();
            if (loaded == null || minutes == 0) return;
            long generation = idleGeneration;
            idleTask = timer.schedule(() -> {
                synchronized (this) {
                    synchronized (idleLock) {
                        if (generation != idleGeneration) return;
                    }
                    log.add("INFO", "模型", "空闲超时 · " + minutes + " 分钟");
                    unload();
                }
            }, minutes, TimeUnit.MINUTES);
        }
    }

    private void publish() { emit.accept(Map.of("type", "runtime_update", "runtime", runtimeInfo())); }
}
