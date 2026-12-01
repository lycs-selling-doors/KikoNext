package com.kikonext.asr;

import android.content.Context;
import android.net.Uri;

import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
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

    static final class ImportError extends IOException {
        final String code;
        ImportError(String code, String message) { super(message); this.code = code; }
    }

    private final Context context;
    private final File directory;
    private final OkHttpClient http;
    private final AsrSettingsStore settings;
    private final Consumer<Map<String, Object>> emit;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final AtomicReference<Call> active = new AtomicReference<>();
    private volatile boolean cancelled;
    private boolean downloading, importing, deleting;
    private String currentFile, error;
    private long lastUpdate;

    AsrModelManager(Context context, OkHttpClient http, AsrSettingsStore settings, Consumer<Map<String, Object>> emit) {
        this.context = context;
        directory = new File(context.getFilesDir(), "asr-models");
        this.http = http;
        this.settings = settings;
        this.emit = emit;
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
        String base = switch (mode) {
            case "huggingface" -> "https://huggingface.co" + REPO_PATH;
            case "hf_mirror" -> "https://hf-mirror.com" + REPO_PATH;
            case "custom" -> normalizeBase(customBase);
            default -> throw new IllegalArgumentException("Invalid mirrorMode");
        };
        if (base == null) throw new IllegalArgumentException("customBaseUrl is required for the custom mirror");
        return base + file.name();
    }

    File path(ModelFile file) { return new File(directory, file.name()); }

    private File part(ModelFile file) { return new File(directory, file.name() + ".part"); }

    private boolean installed(ModelFile file) { return path(file).isFile() && path(file).length() == file.size(); }

    synchronized boolean installed() { return !deleting && installed(MAIN) && installed(MMPROJ); }

    synchronized Map<String, Object> status() {
        var prefs = settings.get();
        long bytes = downloadedBytes(MAIN) + downloadedBytes(MMPROJ);
        Map<String, Object> status = new LinkedHashMap<>();
        status.put("modelId", MODEL_ID);
        status.put("displayName", DISPLAY_NAME);
        status.put("installed", installed());
        status.put("downloading", downloading && !cancelled);
        status.put("downloadProgress", (double) bytes / TOTAL);
        status.put("downloadedBytes", bytes);
        status.put("totalBytes", TOTAL);
        status.put("currentFile", cancelled ? null : currentFile);
        status.put("error", error);
        status.put("mainFile", fileStatus(MAIN));
        status.put("mmprojFile", fileStatus(MMPROJ));
        status.put("mirrorMode", prefs.mirrorMode());
        status.put("customBaseUrl", prefs.customBaseUrl());
        return status;
    }

    private long downloadedBytes(ModelFile file) {
        return installed(file) ? file.size() : Math.min(part(file).length(), file.size());
    }

    private Map<String, Object> fileStatus(ModelFile file) {
        return Map.of("name", file.name(), "size", file.size(), "sha256", file.sha256(), "installed", installed(file));
    }

    synchronized Map<String, Object> start(Map<?, ?> arguments) {
        if (downloading && !cancelled) return status();
        if (downloading || importing || deleting) throw new IllegalStateException("A model operation is finishing");
        var prefs = settings.get();
        Object mode = arguments.containsKey("mirrorMode") ? arguments.get("mirrorMode") : prefs.mirrorMode();
        Object base = arguments.containsKey("customBaseUrl") ? arguments.get("customBaseUrl") : prefs.customBaseUrl();
        if (!(mode instanceof String mirror) || (base != null && !(base instanceof String))) {
            throw new IllegalArgumentException("Invalid model mirror options");
        }
        String mainUrl = resolveUrl(mirror, (String) base, MAIN);
        String projectorUrl = resolveUrl(mirror, (String) base, MMPROJ);
        settings.update(arguments);
        error = null;
        if (installed()) {
            publish();
            return status();
        }
        currentFile = installed(MAIN) ? MMPROJ.name() : MAIN.name();
        cancelled = false;
        downloading = true;
        publish();
        worker.execute(() -> download(mainUrl, projectorUrl));
        return status();
    }

    synchronized void cancel() {
        if (!downloading) return;
        cancelled = true;
        Call call = active.get();
        if (call != null) call.cancel();
        publish();
    }

    private void download(String mainUrl, String projectorUrl) {
        try {
            Files.createDirectories(directory.toPath());
            downloadFile(MAIN, mainUrl);
            downloadFile(MMPROJ, projectorUrl);
        } catch (IOException | RuntimeException failure) {
            synchronized (this) {
                if (!cancelled) error = failure instanceof ImportError ? failure.getMessage() : "Model download failed";
            }
        } finally {
            synchronized (this) {
                downloading = false;
                cancelled = false;
                currentFile = null;
                notifyAll();
                publish();
            }
        }
    }

    private void downloadFile(ModelFile file, String url) throws IOException {
        checkCancelled();
        if (installed(file)) return;
        synchronized (this) {
            currentFile = file.name();
            lastUpdate = 0;
            publish();
        }
        File part = part(file);
        if (part.length() > file.size()) Files.delete(part.toPath());
        if (part.length() != file.size()) {
            ResumableDownload.get(http, url, Map.of(), part, file.size(), active, this::checkCancelled,
                    (bytes, total) -> publishProgress());
        }
        try {
            verify(file, part, this::checkCancelled);
        } catch (ImportError mismatch) {
            Files.deleteIfExists(part.toPath());
            throw mismatch;
        }
        synchronized (this) {
            checkCancelled();
            SubtitleWriter.replace(part.toPath(), path(file).toPath());
            publish();
        }
    }

    private synchronized void publishProgress() {
        long now = System.nanoTime();
        if (!cancelled && now - lastUpdate >= 250_000_000L) {
            lastUpdate = now;
            publish();
        }
    }

    Map<String, Object> importFile(ModelFile file, Uri uri) throws IOException {
        synchronized (this) {
            if (downloading || importing || deleting) throw new ImportError("INVALID_FILE", "A model operation is active");
            importing = true;
        }
        // A separate staging file retains any resumable download until the import succeeds.
        File staging = new File(directory, file.name() + ".import.part");
        try {
            Files.createDirectories(directory.toPath());
            long bytes = 0;
            try (InputStream in = context.getContentResolver().openInputStream(uri)) {
                if (in == null) throw new ImportError("INVALID_FILE", "The document cannot be opened");
                try (var out = Files.newOutputStream(staging.toPath(), StandardOpenOption.CREATE,
                        StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.WRITE)) {
                    byte[] buffer = new byte[64 * 1024];
                    for (int n; (n = in.read(buffer)) != -1;) {
                        bytes += n;
                        if (bytes > file.size()) throw mismatch(file);
                        out.write(buffer, 0, n);
                    }
                }
            }
            verify(file, staging, () -> {});
            SubtitleWriter.replace(staging.toPath(), path(file).toPath());
            synchronized (this) {
                Files.deleteIfExists(part(file).toPath());
                error = null;
                publish();
                return status();
            }
        } finally {
            try {
                Files.deleteIfExists(staging.toPath());
            } finally {
                synchronized (this) { importing = false; }
            }
        }
    }

    synchronized Map<String, Object> delete() throws IOException, InterruptedException {
        if (importing || deleting) throw new IllegalStateException("A model operation is active");
        deleting = true;
        try {
            cancel();
            while (downloading) wait();
            for (var file : new ModelFile[] {MAIN, MMPROJ}) {
                Files.deleteIfExists(path(file).toPath());
                Files.deleteIfExists(part(file).toPath());
                Files.deleteIfExists(directory.toPath().resolve(file.name() + ".import.part"));
            }
            error = null;
        } finally {
            deleting = false;
            publish();
        }
        return status();
    }

    private static void verify(ModelFile file, File candidate, Runnable checkpoint) throws IOException {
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
