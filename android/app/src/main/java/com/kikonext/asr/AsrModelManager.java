package com.kikonext.asr;

import android.content.Context;
import android.net.Uri;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;

final class AsrModelManager {
    static final String MODEL_ID = "qwen3-asr-0.6b-ja-anime-galgame-q8_0";
    static final String DISPLAY_NAME = "Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)";
    private static final String REPO_PATH = "/mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF/resolve/"
            + "2efed6929be6178c8420452ee94ffaf8c139d334/";
    record ModelFile(String name, long size, String sha256) {}
    static final ModelFile MAIN = new ModelFile("Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf", 639444224,
            "ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd");
    static final ModelFile MMPROJ = new ModelFile("Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf", 214393344,
            "5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74");
    static final long TOTAL = MAIN.size() + MMPROJ.size();
    static final String QWEN_17B_ID = "qwen3-asr-1.7b-q4_k_m";

    record ModelEntry(String id, String displayName, String format, boolean builtin,
                      String mainFileName, long mainSize, String mainSha256, String mmprojFileName,
                      long mmprojSize, String mmprojSha256, String tokensFileName, String cmvnFileName,
                      String customPrompt, String downloadBaseUrl, String repoPath,
                      Map<String, Object> tensorMetadata) {
        ModelFile main() { return new ModelFile(mainFileName, mainSize, mainSha256); }
        ModelFile mmproj() { return mmprojFileName == null ? null : new ModelFile(mmprojFileName, mmprojSize, mmprojSha256); }

        Map<String, Object> toMap() {
            var map = new LinkedHashMap<String, Object>();
            map.put("id", id);
            map.put("displayName", displayName);
            map.put("format", format);
            map.put("builtin", builtin);
            map.put("mainFileName", mainFileName);
            map.put("mainSize", mainSize);
            map.put("mainSha256", mainSha256);
            map.put("mmprojFileName", mmprojFileName);
            map.put("mmprojSize", mmprojSize);
            map.put("mmprojSha256", mmprojSha256);
            map.put("tokensFileName", tokensFileName);
            map.put("cmvnFileName", cmvnFileName);
            map.put("customPrompt", customPrompt);
            map.put("downloadBaseUrl", downloadBaseUrl);
            map.put("repoPath", repoPath);
            map.put("tensorMetadata", tensorMetadata);
            return map;
        }

        ModelEntry withMetadata(Map<String, Object> metadata) {
            return new ModelEntry(id, displayName, format, builtin, mainFileName, mainSize, mainSha256,
                    mmprojFileName, mmprojSize, mmprojSha256, tokensFileName, cmvnFileName, customPrompt,
                    downloadBaseUrl, repoPath, metadata);
        }
    }

    static final String NANO_ID = "transcribe2-nano-galgame";
    static final String NANO_W8 = NANO_ID + "-w8";
    static final String NANO_W4 = NANO_ID + "-w4";
    private static final String NANO_REPO = "/lycs-selling-doors/cohere-transcribe-2.0-nano-ja-galgame-asmr"
            + "/resolve/319bfd199b43726e9ee36b690869cef62d98fb19/onnx/";
    static final ModelFile NANO_TOKENS = new ModelFile("tokens.txt", 118276,
            "658f83146a74e2735e671067333ec33ae7c1134486f5b3586ca7079954dd5fd3");
    static final ModelFile NANO_MEL = new ModelFile("nemo128.onnx", 138824,
            "5b4a84c52eeaa615dc46d781cc7e4598f9b432184831d57493c48adcd01371a9");

    static boolean downloadableNano(String id) {
        return NANO_W8.equals(id) || NANO_W4.equals(id);
    }

    static boolean isNano(String id) {
        return NANO_ID.equals(id) || downloadableNano(id);
    }

    private static ModelEntry nano(boolean compact) {
        return new ModelEntry(compact ? NANO_W4 : NANO_W8,
                "Transcribe 2 Nano · 日语 Galgame / ASMR 微调版 · " + (compact ? "W4" : "W8"), "onnx", true,
                "encoder.onnx", compact ? 345679062L : 507553234L,
                compact ? "5319df7fdd050aa5da02f1faaf0c0c6655ee3d2630e71c76aac4bd20ab9a19f0"
                        : "0635ccf6462bfb34e2c765a25ee92054d099a9cc93e1c70adb4ab3c58a42430b",
                "decoder.onnx", compact ? 107475924L : 145224721L,
                compact ? "03d4316640219e9d18e9dfb1c4f4316d712ba5252b5c1775e657e94c1f8b98b9"
                        : "17169e0b960aa08d824e470aeece4fda1221302079fa8d7dc6d98a121b7c3c05",
                NANO_TOKENS.name(), NANO_MEL.name(), null, null,
                NANO_REPO + (compact ? "w4/" : "w8/"), Map.of());
    }

    static List<ModelEntry> builtinModels() {
        return List.of(new ModelEntry(MODEL_ID, DISPLAY_NAME, "gguf", true, MAIN.name(), MAIN.size(), MAIN.sha256(),
                        MMPROJ.name(), MMPROJ.size(), MMPROJ.sha256(), null, null, null, null, REPO_PATH, Map.of()),
                new ModelEntry(QWEN_17B_ID, "Qwen3-ASR-1.7B (Q4_K_M / 自定义导入)", "gguf", true,
                        "Qwen3-ASR-1.7B-Q4_K_M.gguf", -1, null, "mmproj-Qwen3-ASR-1.7B-Q8_0.gguf", -1, null,
                        null, null, null, null, "/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/main/", Map.of()),
                new ModelEntry(NANO_ID, "Transcribe 2 Nano · 本地导入", "onnx", true,
                        "encoder.onnx", -1, null, "decoder.onnx", -1, null, "tokens.txt", "nemo128.onnx",
                        null, null, null, Map.of()), nano(false), nano(true));
    }

    record ModelFiles(ModelEntry entry, File main, File mmproj, File tokens, File cmvn, long revision) {}


    static final class ImportError extends IOException {
        final String code;
        ImportError(String code, String message) { super(message); this.code = code; }
    }

    private final Context context;
    private final File directory;
    private final File registryFile, customVad;
    private final Map<String, ModelEntry> entries = new LinkedHashMap<>();
    private final Map<String, Long> revisions = new LinkedHashMap<>();
    private long revision;
    private String downloadingModelId;
    private ModelEntry importedRelease;

    synchronized String displayName(ModelEntry model) {
        if (NANO_ID.equals(model.id()) && importedRelease != null) {
            return importedRelease.displayName() + "（本地导入）";
        }
        return model.displayName();
    }

    // Only label an offline ZIP as the published fine-tune if all four files match.
    static ModelEntry identifyNano(Path directory) throws IOException {
        for (var release : List.of(nano(false), nano(true))) {
            if (Files.size(directory.resolve(release.mainFileName())) != release.mainSize()) continue;
            for (var file : List.of(release.main(), release.mmproj(), NANO_TOKENS, NANO_MEL)) {
                Path path = directory.resolve(file.name());
                if (Files.size(path) != file.size()) return null;
                try (InputStream input = Files.newInputStream(path)) {
                    if (!file.sha256().equals(sha256(input, () -> {}))) return null;
                }
            }
            return release;
        }
        return null;
    }

    // Existing imports have no release label. Cache by file identity in private storage.
    private void identifyExistingNano() {
        ModelEntry local;
        long version;
        synchronized (this) {
            local = entries.get(NANO_ID);
            if (!installed(local)) return;
            version = revisions.getOrDefault(NANO_ID, 0L);
        }
        var prefs = context.getSharedPreferences("nano_identity", Context.MODE_PRIVATE);
        StringBuilder key = new StringBuilder(NANO_REPO);
        for (String name : List.of(local.mainFileName(), local.mmprojFileName(),
                local.tokensFileName(), local.cmvnFileName())) {
            File file = path(local, name);
            key.append('/').append(file.length()).append('/').append(file.lastModified());
        }
        String cached = prefs.getString("files", "").equals(key.toString())
                ? prefs.getString("variant", null) : null;
        try {
            ModelEntry match = cached == null ? identifyNano(folder(local).toPath())
                    : downloadableNano(cached) ? nano(NANO_W4.equals(cached)) : null;
            synchronized (this) {
                if (version != revisions.getOrDefault(NANO_ID, 0L)) return;
                if (cached == null) prefs.edit().putString("files", key.toString())
                        .putString("variant", match == null ? "" : match.id()).apply();
                importedRelease = match;
                if (match != null) publish();
            }
        } catch (IOException ignored) {
            // Keep the generic local label if a file was removed during verification.
        }
    }
    private long currentTotal;
    private final OkHttpClient http;
    private final AsrSettingsStore settings;
    private final AsrRuntimeLog log;
    private final Consumer<Map<String, Object>> emit;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final AtomicReference<Call> active = new AtomicReference<>();
    private volatile boolean cancelled;
    private boolean downloading, importing, deleting;
    private String currentFile, error, errorModelId;
    private long lastUpdate;

    AsrModelManager(Context context, OkHttpClient http, AsrSettingsStore settings,
                    AsrRuntimeLog log, Consumer<Map<String, Object>> emit) {
        this.context = context;
        directory = new File(context.getFilesDir(), "asr-models");
        registryFile = new File(directory, "asr_models_registry.json");
        customVad = new File(directory, "custom_vad.onnx");
        this.http = http;
        this.settings = settings;
        this.log = log;
        this.emit = emit;
        builtinModels().forEach(entry -> entries.put(entry.id(), entry));
        restoreRegistry();
    }

    static ModelFile kind(String kind) {
        if ("main".equals(kind)) return MAIN;
        if ("mmproj".equals(kind)) return MMPROJ;
        throw new IllegalArgumentException("kind must be main or mmproj");
    }

    static String normalizeBase(String base) {
        if (base == null || base.isBlank()) return null;
        HttpUrl url = HttpUrl.parse(base.strip());
        if (url == null || url.query() != null || url.fragment() != null
                || !url.username().isEmpty() || !url.password().isEmpty()) {
            throw new IllegalArgumentException("customBaseUrl must be an HTTP(S) directory URL");
        }
        String normalized = url.toString();
        return normalized.endsWith("/") ? normalized : normalized + "/";
    }

    static String resolveUrl(String mode, String customBase, ModelFile file) {
        return resolveUrl(mode, customBase, builtinModels().get(0), file);
    }

    static String resolveUrl(String mode, String customBase, ModelEntry model, ModelFile file) {
        String base = switch (mode) {
            case "huggingface" -> model.repoPath() == null ? model.downloadBaseUrl() : "https://huggingface.co" + model.repoPath();
            case "hf_mirror" -> model.repoPath() == null ? model.downloadBaseUrl() : "https://hf-mirror.com" + model.repoPath();
            case "custom" -> normalizeBase(customBase);
            default -> throw new IllegalArgumentException("Invalid mirrorMode");
        };
        if (base == null) throw new IllegalArgumentException("Set customBaseUrl and select the custom mirror for this model");
        return base + file.name();
    }

    private File folder(ModelEntry model) {
        return MODEL_ID.equals(model.id()) ? directory : new File(directory, model.id());
    }

    private File path(ModelEntry model, String name) {
        return name == null ? null : new File(folder(model), name);
    }

    private File part(ModelEntry model, ModelFile file) { return path(model, file.name() + ".part"); }

    synchronized ModelEntry activeModel(String id) {
        return entries.getOrDefault(id, entries.get(MODEL_ID));
    }

    private ModelEntry requireModel(String id) {
        var entry = entries.get(id);
        if (entry == null) throw new IllegalArgumentException("Unknown model ID");
        return entry;
    }

    synchronized ModelFiles files(String id) throws IOException {
        var model = activeModel(id);
        if (deleting || !installed(model)) throw new IOException("Install the selected ASR model files first");
        File cmvn = path(model, model.cmvnFileName());
        return new ModelFiles(model, path(model, model.mainFileName()), path(model, model.mmprojFileName()),
                path(model, model.tokensFileName()), cmvn != null && cmvn.isFile() ? cmvn : null,
                revisions.getOrDefault(model.id(), 0L));
    }

    private boolean installed(ModelEntry model, ModelFile file) {
        File target = path(model, file.name());
        if (!target.isFile()) return false;
        if (file.size() >= 0) return target.length() == file.size();
        if (!"gguf".equals(model.format())) return target.length() > 0;
        try { return hasGgufHeader(target); }
        catch (IOException ignored) { return false; }
    }

    private boolean installed(ModelEntry model) {
        if (!installed(model, model.main())) return false;
        if ("gguf".equals(model.format())) return installed(model, model.mmproj());
        if (downloadableNano(model.id())) return installed(model, model.mmproj())
                && installed(model, NANO_TOKENS) && installed(model, NANO_MEL);
        if (NANO_ID.equals(model.id()) && (!installed(model, model.mmproj())
                || !installed(model, new ModelFile(model.cmvnFileName(), -1, null)))) return false;
        return installed(model, new ModelFile(model.tokensFileName(), -1, null));
    }

    synchronized boolean installed() { return !deleting && installed(activeModel(settings.get().activeModelId())); }

    synchronized Map<String, Object> status() {
        var prefs = settings.get();
        var model = activeModel(prefs.activeModelId());
        var main = model.main();
        var mmproj = model.mmproj();
        long bytes = downloadedBytes(model, main) + downloadedBytes(model, mmproj);
        boolean busy = downloading && !cancelled && model.id().equals(downloadingModelId);
        boolean ready = !deleting && installed(model);
        long total = main.size() >= 0 ? main.size() + (mmproj == null ? 0 : mmproj.size()) : ready ? bytes : -1;
        if (total < 0 && busy && currentTotal > 0) {
            total = currentTotal;
            if (mmproj != null) {
                var other = mmproj.name().equals(currentFile) ? main : mmproj;
                if (installed(model, other)) total += downloadedBytes(model, other);
            }
        }
        Map<String, Object> status = new LinkedHashMap<>();
        status.put("modelId", model.id());
        status.put("activeModelId", model.id());
        status.put("displayName", displayName(model));
        status.put("format", model.format());
        status.put("installed", ready);
        status.put("downloading", busy);
        status.put("downloadProgress", ready ? 1.0 : total > 0 ? Math.min(1.0, (double) bytes / total) : 0.0);
        status.put("downloadedBytes", bytes);
        status.put("totalBytes", total);
        status.put("currentFile", busy ? currentFile : null);
        status.put("error", errorModelId == null || errorModelId.equals(model.id()) ? error : null);
        status.put("mainFile", fileStatus(model, main));
        status.put("mmprojFile", fileStatus(model, mmproj));
        status.put("tokensFile", auxiliaryStatus(model, model.tokensFileName()));
        status.put("cmvnFile", auxiliaryStatus(model, model.cmvnFileName()));
        status.put("mirrorMode", prefs.mirrorMode());
        status.put("customBaseUrl", prefs.customBaseUrl());
        status.put("models", entries.values().stream()
                .filter(entry -> importedRelease == null || !entry.id().equals(importedRelease.id())
                        || entry.id().equals(model.id()) || installed(entry))
                .map(this::entryStatus).collect(Collectors.toList()));
        status.put("vadCustomInstalled", prefs.customVadPath() != null && new File(prefs.customVadPath()).isFile());
        return status;
    }

    private Map<String, Object> entryStatus(ModelEntry model) {
        var map = model.toMap();
        map.put("displayName", displayName(model));
        map.put("installed", installed(model));
        map.put("mainFile", fileStatus(model, model.main()));
        map.put("mmprojFile", fileStatus(model, model.mmproj()));
        map.put("tokensFile", auxiliaryStatus(model, model.tokensFileName()));
        map.put("cmvnFile", auxiliaryStatus(model, model.cmvnFileName()));
        return map;
    }

    private long downloadedBytes(ModelEntry model, ModelFile file) {
        if (file == null) return 0;
        if (installed(model, file)) return path(model, file.name()).length();
        long bytes = part(model, file).length();
        return file.size() < 0 ? bytes : Math.min(bytes, file.size());
    }

    private Map<String, Object> auxiliaryStatus(ModelEntry model, String name) {
        return name == null ? null : fileStatus(model, new ModelFile(name, -1, null));
    }

    private Map<String, Object> fileStatus(ModelEntry model, ModelFile file) {
        if (file == null) return null;
        var status = new LinkedHashMap<String, Object>();
        status.put("name", file.name());
        status.put("size", file.size());
        status.put("sha256", file.sha256());
        status.put("installed", installed(model, file));
        return status;
    }

    synchronized Map<String, Object> start(Map<?, ?> arguments) {
        if (downloading && !cancelled) return status();
        if (downloading || importing || deleting) throw new IllegalStateException("A model operation is finishing");
        var prefs = settings.get();
        var model = requireModel(arguments.get("modelId") instanceof String id ? id : activeModel(prefs.activeModelId()).id());
        if (!"gguf".equals(model.format()) && !downloadableNano(model.id())) throw new IllegalArgumentException("Import ONNX files through the document picker");
        Object mode = arguments.containsKey("mirrorMode") ? arguments.get("mirrorMode") : prefs.mirrorMode();
        Object base = arguments.containsKey("customBaseUrl") ? arguments.get("customBaseUrl") : prefs.customBaseUrl();
        if (!(mode instanceof String mirror) || (base != null && !(base instanceof String))) {
            throw new IllegalArgumentException("Invalid model mirror options");
        }
        String mainUrl = resolveUrl(mirror, (String) base, model, model.main());
        String projectorUrl = resolveUrl(mirror, (String) base, model, model.mmproj());
        var updates = new LinkedHashMap<String, Object>();
        updates.put("mirrorMode", mirror);
        updates.put("customBaseUrl", base);
        updates.put("activeModelId", model.id());
        settings.update(updates);
        error = null;
        if (installed(model)) {
            publish();
            return status();
        }
        boolean upstreamQ4 = QWEN_17B_ID.equals(model.id()) && !"custom".equals(mirror);
        currentFile = upstreamQ4
                ? (installed(model, model.mmproj()) ? model.mainFileName() : model.mmprojFileName())
                : (installed(model, model.main()) ? model.mmprojFileName() : model.mainFileName());
        currentTotal = -1;
        cancelled = false;
        downloading = true;
        downloadingModelId = model.id();
        publish();
        if (!mainUrl.startsWith("https://") || !projectorUrl.startsWith("https://")) {
            log.add("WARN", "Model download", "Model mirror uses insecure HTTP. Prefer HTTPS for model downloads.");
        }
        worker.execute(() -> download(model, mainUrl, projectorUrl, upstreamQ4));
        return status();
    }

    synchronized void cancel() {
        if (!downloading) return;
        cancelled = true;
        Call call = active.get();
        if (call != null) call.cancel();
        publish();
    }

    private void download(ModelEntry model, String mainUrl, String projectorUrl, boolean upstreamQ4) {
        try {
            Files.createDirectories(folder(model).toPath());
            if (downloadableNano(model.id())) {
                installNanoAsset(model, NANO_TOKENS);
                installNanoAsset(model, NANO_MEL);
            }
            if (upstreamQ4) downloadFile(model, model.mmproj(), projectorUrl);
            try {
                downloadFile(model, model.main(), mainUrl);
            } catch (IOException failure) {
                if (upstreamQ4 && "Download returned HTTP 404".equals(failure.getMessage())) {
                    throw new ImportError("INVALID_FILE", "Import the Q4_K_M model or download it from a custom mirror");
                }
                throw failure;
            }
            if (!upstreamQ4) downloadFile(model, model.mmproj(), projectorUrl);
        } catch (IOException | RuntimeException failure) {
            synchronized (this) {
                if (!cancelled) {
                    errorModelId = model.id();
                    error = failure instanceof ImportError ? failure.getMessage() : "Model download failed";
                }
            }
        } finally {
            synchronized (this) {
                downloading = false;
                cancelled = false;
                downloadingModelId = null;
                currentFile = null;
                notifyAll();
                publish();
            }
        }
    }

    private void installNanoAsset(ModelEntry model, ModelFile file) throws IOException {
        checkCancelled();
        Path temp = part(model, file).toPath();
        try (InputStream in = context.getAssets().open("nano/" + file.name())) {
            Files.copy(in, temp, java.nio.file.StandardCopyOption.REPLACE_EXISTING);
            verify(file, temp.toFile(), this::checkCancelled);
            SubtitleWriter.replace(temp, path(model, file.name()).toPath());
        } finally {
            Files.deleteIfExists(temp);
        }
    }

    private void downloadFile(ModelEntry model, ModelFile file, String url) throws IOException {
        checkCancelled();
        if (installed(model, file)) return;
        synchronized (this) {
            currentFile = file.name();
            currentTotal = -1;
            lastUpdate = 0;
            publish();
        }
        File part = part(model, file);
        // Unpinned files can come from a different origin on the next attempt.
        if (file.size() < 0 || part.length() > file.size()) Files.deleteIfExists(part.toPath());
        if (part.length() != file.size()) {
            ResumableDownload.get(http, url, Map.of(), part, file.size(), active, this::checkCancelled,
                    (bytes, total) -> publishProgress(total));
        }
        try {
            verify(file, part, this::checkCancelled);
        } catch (ImportError mismatch) {
            Files.deleteIfExists(part.toPath());
            throw mismatch;
        }
        synchronized (this) {
            checkCancelled();
            SubtitleWriter.replace(part.toPath(), path(model, file.name()).toPath());
            revisions.put(model.id(), ++revision);
            publish();
        }
    }

    private synchronized void publishProgress(long total) {
        currentTotal = total;
        long now = System.nanoTime();
        if (!cancelled && now - lastUpdate >= 250_000_000L) {
            lastUpdate = now;
            publish();
        }
    }

    synchronized Map<String, Object> selectModel(String modelId) {
        requireModel(modelId);
        settings.update(Map.of("activeModelId", modelId));
        error = null;
        publish();
        return status();
    }

    synchronized AsrSettingsStore.Settings updateSettings(Map<?, ?> args) {
        if (args.containsKey("activeModelId")) {
            if (!(args.get("activeModelId") instanceof String id)) throw new IllegalArgumentException("Invalid activeModelId");
            requireModel(id);
        }
        return settings.update(args);
    }

    synchronized ModelEntry createCustomModel(String displayName, String format, String customPrompt) throws IOException {
        long timestamp = System.currentTimeMillis();
        while (entries.containsKey("custom_" + timestamp) || new File(directory, "custom_" + timestamp).exists()) timestamp++;
        var entry = customEntry("custom_" + timestamp, displayName, format, customPrompt);
        storeEntry(entry);
        publish();
        return entry;
    }

    static ModelEntry customEntry(String id, String displayName, String format, String customPrompt) {
        if (displayName == null || displayName.isBlank()) throw new IllegalArgumentException("Missing displayName");
        if (!"gguf".equals(format) && !"onnx".equals(format)) throw new IllegalArgumentException("Invalid model format");
        boolean gguf = "gguf".equals(format);
        return new ModelEntry(id, displayName.strip(), format, false, gguf ? "model.gguf" : "model.onnx", -1,
                null, gguf ? "mmproj.gguf" : null, -1, null, gguf ? null : "tokens.txt", gguf ? null : "cmvn.json",
                customPrompt == null || customPrompt.isBlank() ? null : customPrompt.strip(), null, null, Map.of());
    }

    synchronized String importTarget(String modelId, String kind) {
        var model = modelId == null ? activeModel(settings.get().activeModelId()) : requireModel(modelId);
        importSpec(model, kind);
        return model.id();
    }

    private static ModelFile importSpec(ModelEntry model, String kind) {
        if (downloadableNano(model.id())) throw new IllegalArgumentException("Use the local Nano ZIP slot for imports");
        if (NANO_ID.equals(model.id())) {
            if ("nano".equals(kind)) return model.main();
            throw new IllegalArgumentException("Import a Nano bundle");
        }
        if (kind == null) throw new IllegalArgumentException("Missing model file kind");
        if ("gguf".equals(model.format())) {
            if ("main".equals(kind)) return model.main();
            if ("mmproj".equals(kind)) return model.mmproj();
        } else {
            if ("onnx".equals(kind)) return model.main();
            if ("tokens".equals(kind)) return new ModelFile(model.tokensFileName(), -1, null);
            if ("cmvn".equals(kind)) return new ModelFile(model.cmvnFileName(), -1, null);
        }
        throw new IllegalArgumentException("Unsupported file kind for " + model.format());
    }

    // Only fixed file names ever reach the filesystem. Validate before publishing.
    static void extractNano(InputStream stream, java.nio.file.Path target) throws IOException {
        var limits = new java.util.HashMap<>(Map.of("encoder.onnx", 1800L << 20,
                "decoder.onnx", 900L << 20, "tokens.txt", 4L << 20, "nemo128.onnx", 32L << 20));
        try (var zip = new java.util.zip.ZipInputStream(stream)) {
            byte[] block = new byte[65536];
            for (var entry = zip.getNextEntry(); entry != null; entry = zip.getNextEntry()) {
                Long limit = limits.remove(entry.getName());
                if (limit == null || entry.isDirectory()) throw new IOException("Invalid Nano bundle entry");
                long size = 0;
                try (var out = Files.newOutputStream(target.resolve(entry.getName()))) {
                    for (int n; (n = zip.read(block)) != -1;) {
                        if ((size += n) > limit) throw new IOException("Nano file exceeds size limit");
                        out.write(block, 0, n);
                    }
                }
                if (size == 0) throw new IOException("Empty Nano file");
            }
        }
        if (!limits.isEmpty()) throw new IOException("Incomplete Nano bundle");
    }

    interface NanoValidator {
        void validate(ModelFiles files) throws IOException;
    }

    static void replaceNanoDirectory(Path stage, Path dest) throws IOException {
        if (!Files.exists(dest)) {
            Files.move(stage, dest);
            return;
        }
        Path backup = dest.resolveSibling("nano-old-" + java.util.UUID.randomUUID());
        Files.move(dest, backup);
        try {
            Files.move(stage, dest);
        } catch (IOException failure) {
            Files.move(backup, dest);
            throw failure;
        }
        try (var paths = Files.walk(backup)) {
            for (Path path : paths.sorted(java.util.Comparator.reverseOrder()).collect(Collectors.toList())) {
                Files.delete(path);
            }
        }
    }

    private Map<String, Object> importNano(ModelEntry model, Uri uri, NanoValidator validator) throws IOException {
        Files.createDirectories(directory.toPath());
        var stage = createNanoStage();
        try {
            try (var input = context.getContentResolver().openInputStream(uri)) {
                if (input == null) throw new IOException("Cannot open Nano bundle");
                extractNano(input, stage);
            }
            var files = new ModelFiles(model, stage.resolve(model.mainFileName()).toFile(),
                    stage.resolve(model.mmprojFileName()).toFile(), stage.resolve(model.tokensFileName()).toFile(),
                    stage.resolve(model.cmvnFileName()).toFile(), 0);
            validator.validate(files);
            ModelEntry match = identifyNano(stage);
            synchronized (this) {
                var dest = folder(model).toPath();
                replaceNanoDirectory(stage, dest);
                importedRelease = match;
                revisions.put(model.id(), ++revision);
                error = null;
                publish();
                return status();
            }
        } finally {
            synchronized (this) { activeNanoStage = null; }
            for (var name : List.of("encoder.onnx","decoder.onnx","tokens.txt","nemo128.onnx"))
                Files.deleteIfExists(stage.resolve(name));
            Files.deleteIfExists(stage);
        }
    }

    Map<String, Object> importModelFile(String modelId, String kind, Uri uri, NanoValidator validator) throws IOException {
        ModelEntry model;
        ModelFile file;
        synchronized (this) {
            model = requireModel(importTarget(modelId, kind));
            file = importSpec(model, kind);
            beginImport();
        }
        if (NANO_ID.equals(model.id())) {
            try { return importNano(model, uri, validator); }
            finally { synchronized (this) { importing = false; } }
        }
        File stage = path(model, file.name() + ".import.part");
        try {
            copyImport(uri, stage, file, file.size());
            Map<String, Object> metadata = null;
            try {
                switch (kind) {
                    case "main", "mmproj" -> verify(file, stage, () -> {});
                    case "onnx" -> metadata = OnnxAsrEngine.inspectModel(stage);
                    case "tokens" -> OnnxAsrEngine.readTokens(stage);
                    case "cmvn" -> OnnxAsrEngine.readCmvn(stage);
                    default -> throw new IllegalArgumentException("Unsupported model file kind");
                }
            } catch (ai.onnxruntime.OrtException invalid) {
                throw new ImportError("INVALID_FILE", "ONNX Runtime could not open the selected model");
            }
            synchronized (this) {
                var replacement = metadata == null ? model : model.withMetadata(metadata);
                if (metadata != null) storeEntry(replacement);
                try {
                    SubtitleWriter.replace(stage.toPath(), path(model, file.name()).toPath());
                } catch (IOException failure) {
                    if (metadata != null) {
                        try { storeEntry(model); }
                        catch (IOException rollback) { failure.addSuppressed(rollback); }
                    }
                    throw failure;
                }
                revisions.put(model.id(), ++revision);
                Files.deleteIfExists(part(model, file).toPath());
                error = null;
                publish();
                return status();
            }
        } finally {
            finishImport(stage);
        }
    }

    static final long MAX_VAD_BYTES = 32L << 20;

    Map<String, Object> importCustomVadModel(Uri uri) throws IOException {
        synchronized (this) { beginImport(); }
        File stage = new File(directory, "custom_vad.onnx.import.part");
        try {
            copyImport(uri, stage, null, MAX_VAD_BYTES);
            try { V3CrnnVad.validateModelBytes(Files.readAllBytes(stage.toPath())); }
            catch (ai.onnxruntime.OrtException | IllegalArgumentException invalid) {
                throw new ImportError("INVALID_FILE", "The selected ONNX model does not match the V3 CRNN VAD");
            }
            synchronized (this) {
                SubtitleWriter.replace(stage.toPath(), customVad.toPath());
                settings.update(Map.of("customVadPath", customVad.getAbsolutePath()));
                publish();
                return status();
            }
        } finally {
            finishImport(stage);
        }
    }

    synchronized Map<String, Object> resetVadModel() throws IOException {
        if (importing) throw new IllegalStateException("A model import is active");
        Files.deleteIfExists(customVad.toPath());
        settings.update(java.util.Collections.singletonMap("customVadPath", null));
        publish();
        return status();
    }

    private void beginImport() throws ImportError {
        if (downloading || importing || deleting) throw new ImportError("INVALID_FILE", "A model operation is active");
        importing = true;
    }

    private void finishImport(File stage) throws IOException {
        try { Files.deleteIfExists(stage.toPath()); }
        finally { synchronized (this) { importing = false; } }
    }

    private void copyImport(Uri uri, File stage, ModelFile file, long maxBytes) throws IOException {
        Files.createDirectories(stage.toPath().getParent());
        try (InputStream in = context.getContentResolver().openInputStream(uri)) {
            if (in == null) throw new ImportError("INVALID_FILE", "The document cannot be opened");
            try (var out = Files.newOutputStream(stage.toPath())) {
                copyImport(in, out, file, maxBytes);
            }
        }
    }

    static void copyImport(InputStream in, java.io.OutputStream out, ModelFile file, long maxBytes) throws IOException {
        byte[] buffer = new byte[64 * 1024];
        long bytes = 0;
        for (int n; (n = in.read(buffer)) != -1;) {
            bytes += n;
            if (maxBytes >= 0 && bytes > maxBytes) {
                if (file != null) throw mismatch(file);
                throw new ImportError("INVALID_FILE", "Custom VAD model exceeds the 32 MiB limit");
            }
            out.write(buffer, 0, n);
        }
    }

    synchronized Map<String, Object> deleteCustomModel(String modelId) throws IOException, InterruptedException {
        if (requireModel(modelId).builtin()) throw new IllegalArgumentException("This model is built in");
        return deleteModel(modelId);
    }

    synchronized Map<String, Object> deleteModel(String modelId) throws IOException, InterruptedException {
        if (importing || deleting) throw new IllegalStateException("A model operation is active");
        var model = modelId == null ? activeModel(settings.get().activeModelId()) : requireModel(modelId);
        if (downloading && !model.id().equals(downloadingModelId)) throw new IllegalStateException("A different model is downloading");
        deleting = true;
        try {
            cancel();
            while (downloading) wait();
            for (String name : new String[]{model.mainFileName(), model.mmprojFileName(), model.tokensFileName(), model.cmvnFileName()}) {
                if (name == null) continue;
                for (String suffix : List.of("", ".part", ".import.part")) {
                    Files.deleteIfExists(path(model, name + suffix).toPath());
                }
            }
            revisions.put(model.id(), ++revision);
            if (NANO_ID.equals(model.id())) importedRelease = null;
            if (!model.builtin()) {
                var updated = new LinkedHashMap<>(entries);
                updated.remove(model.id());
                persistRegistry(updated);
                entries.remove(model.id());
                if (model.id().equals(settings.get().activeModelId())) settings.update(Map.of("activeModelId", MODEL_ID));
            }
            error = null;
        } finally {
            deleting = false;
            publish();
        }
        return status();
    }

    private void storeEntry(ModelEntry entry) throws IOException {
        var updated = new LinkedHashMap<>(entries);
        updated.put(entry.id(), entry);
        persistRegistry(updated);
        entries.put(entry.id(), entry);
    }

    private void persistRegistry(Map<String, ModelEntry> models) throws IOException {
        Files.createDirectories(directory.toPath());
        var rows = new JSONArray();
        for (var entry : models.values()) rows.put(new JSONObject(entry.toMap()));
        var stage = Files.createTempFile(directory.toPath(), "registry-", ".tmp");
        try {
            Files.write(stage, rows.toString().getBytes(StandardCharsets.UTF_8));
            SubtitleWriter.replace(stage, registryFile.toPath());
        } finally {
            Files.deleteIfExists(stage);
        }
    }

    private Path activeNanoStage;

    private synchronized Path createNanoStage() throws IOException {
        return activeNanoStage = Files.createTempDirectory(directory.toPath(), "nano-");
    }

    static void sweepNanoStages(Path root, Path active) {
        File[] stages = root.toFile().listFiles((dir, name) -> name.startsWith("nano-"));
        if (stages == null) return;
        for (File stage : stages) {
            Path path = stage.toPath();
            if (path.equals(active) || !Files.isDirectory(path, java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue;
            try (var paths = Files.walk(path)) {
                for (Path item : paths.sorted(java.util.Comparator.reverseOrder()).collect(Collectors.toList())) {
                    Files.deleteIfExists(item);
                }
            } catch (IOException | java.io.UncheckedIOException ignored) {
                // Retry abandoned files on next initialization.
            }
        }
    }

    synchronized void initializeRegistry() {
        sweepNanoStages(directory.toPath(), activeNanoStage);
        worker.execute(this::identifyExistingNano);
        if (registryFile.isFile()) return;
        try { persistRegistry(entries); }
        catch (IOException failure) { error = "The ASR model registry could not be created"; }
    }

    private void restoreRegistry() {
        if (!registryFile.isFile()) return;
        try {
            var rows = new JSONArray(new String(Files.readAllBytes(registryFile.toPath()), StandardCharsets.UTF_8));
            for (int i = 0; i < rows.length(); i++) {
                var row = rows.optJSONObject(i);
                if (row == null) continue;
                String id = row.optString("id");
                if (!id.matches("custom_[0-9]+")) continue;
                try {
                    var entry = customEntry(id, row.optString("displayName"), row.optString("format"),
                            row.isNull("customPrompt") ? null : row.optString("customPrompt"));
                    var metadata = row.optJSONObject("tensorMetadata");
                    entries.put(id, metadata == null ? entry : entry.withMetadata(jsonMap(metadata)));
                } catch (IllegalArgumentException | JSONException invalidEntry) {
                    // Continue loading the remaining entries.
                }
            }
        } catch (IOException | JSONException invalid) {
            error = "The ASR model registry could not be read";
        }
    }

    private static Map<String, Object> jsonMap(JSONObject json) throws JSONException {
        var map = new LinkedHashMap<String, Object>();
        for (var keys = json.keys(); keys.hasNext();) {
            String key = keys.next();
            map.put(key, jsonValue(json.get(key)));
        }
        return map;
    }

    private static Object jsonValue(Object value) throws JSONException {
        if (value instanceof JSONObject nested) return jsonMap(nested);
        if (value instanceof JSONArray array) {
            var list = new ArrayList<>();
            for (int i = 0; i < array.length(); i++) list.add(jsonValue(array.get(i)));
            return list;
        }
        return value == JSONObject.NULL ? null : value;
    }

    static boolean hasGgufHeader(File candidate) throws IOException {
        if (candidate.length() <= 1024) return false;
        try (var in = Files.newInputStream(candidate.toPath())) {
            byte[] header = new byte[4];
            int offset = 0;
            while (offset < header.length) {
                int read = in.read(header, offset, header.length - offset);
                if (read < 0) return false;
                offset += read;
            }
            return java.util.Arrays.equals(header, new byte[]{'G', 'G', 'U', 'F'});
        }
    }

    private static void verify(ModelFile file, File candidate, Runnable checkpoint) throws IOException {
        checkpoint.run();
        if (file.sha256() == null) {
            if (!hasGgufHeader(candidate)) throw new ImportError("INVALID_FILE", "Expected a GGUF file larger than 1024 bytes");
            return;
        }
        if (candidate.length() != file.size()) throw mismatch(file);
        try (var in = Files.newInputStream(candidate.toPath())) {
            if (!file.sha256().equals(sha256(in, checkpoint))) throw mismatch(file);
        }
    }

    private static ImportError mismatch(ModelFile file) {
        return new ImportError("CHECKSUM_MISMATCH", "File does not match the pinned " + file.name());
    }

    static String sha256(InputStream in, Runnable checkpoint) throws IOException {
        try {
            var digest = MessageDigest.getInstance("SHA-256");
            byte[] bytes = new byte[64 * 1024];
            for (int n; (n = in.read(bytes)) != -1;) {
                checkpoint.run();
                digest.update(bytes, 0, n);
            }
            var hash = new StringBuilder(64);
            for (byte b : digest.digest()) hash.append(String.format(Locale.ROOT, "%02x", b & 255));
            return hash.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }

    private void checkCancelled() { if (cancelled) throw new CancellationException(); }

    private void publish() { emit.accept(Map.of("type", "download_update", "status", status())); }
}
