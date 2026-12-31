package com.kikonext.translate;

import android.content.Context;
import android.net.Uri;

import com.kikonext.asr.ResumableDownload;

import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;

public final class PlamoModelManager {
    public static final String MODEL_08B_ID = "plamo3-0.8b-asmr-v2";
    public static final String MODEL_2B_ID = "plamo3-2b-asmr-v2";

    public static final String REPO_08B_PATH =
            "/lycs-selling-doors/PLaMo-3-Translate-0.8B-ASMR-ZH-GGUF/resolve/"
                    + "868cf9a21bf1f4770f871e5d05d39c73c67d005c/";
    public static final String FILE_08B = "PLaMo-08B-ASMR-V2-Pruned32768-Q4_K_M.gguf";
    public static final long SIZE_08B = 412_580_000L;
    public static final String SHA256_08B =
            "c39b94628d613f286433e5fd142e197ef62303846f98cdd35f36ed1c0187c27c";

    public static final String REPO_2B_PATH =
            "/lycs-selling-doors/PLaMo-3-Translate-2B-ASMR-ZH-GGUF/resolve/"
                    + "66a611e14b624081e42d80d8909aad912dfc9d69/";
    public static final String FILE_2B = "PLaMo-2B-ASMR-V2-Pruned32768-Q4_K_M.gguf";
    public static final long SIZE_2B = 1_540_809_056L;
    public static final String SHA256_2B =
            "18fa6eee7503f201611d39627096b1d425b7e854273575ce5a2fab17b756e450";

    public record ModelSpec(
            String id,
            String displayName,
            String subtitle,
            String fileName,
            String repoPath,
            long expectedSize,
            String expectedSha256,
            boolean recommended
    ) {}

    public record ModelFileHandle(ModelSpec spec, File file, long revision, boolean verified) {}

    public static final class ImportError extends IOException {
        public final String code;

        public ImportError(String code, String message) {
            super(message);
            this.code = code;
        }
    }

    private static final List<ModelSpec> BUILTIN = List.of(
            new ModelSpec(
                    MODEL_08B_ID,
                    "PLaMo 3 0.8B · ASMR V2 (Full SFT)",
                    "32K 裁剪词表 · Q4_K_M · 393 MiB · 速度快、低内存，推荐日常随译",
                    FILE_08B,
                    REPO_08B_PATH,
                    SIZE_08B,
                    SHA256_08B,
                    true
            ),
            new ModelSpec(
                    MODEL_2B_ID,
                    "PLaMo 3 2B · ASMR V2 (QLoRA)",
                    "32K 裁剪词表 · Q4_K_M · 1.43 GiB · 译文质量更高，需约 1.8 GiB 可用内存",
                    FILE_2B,
                    REPO_2B_PATH,
                    SIZE_2B,
                    SHA256_2B,
                    false
            )
    );

    static List<ModelSpec> builtinModels() {
        return BUILTIN;
    }

    static ModelSpec matchPinnedByDigest(long size, String sha256) {
        if (sha256 == null) return null;
        for (var spec : BUILTIN) {
            if (spec.expectedSize() == size && spec.expectedSha256().equalsIgnoreCase(sha256)) {
                return spec;
            }
        }
        return null;
    }

    static String normalizeBase(String base) {
        if (base == null || base.isBlank()) return null;
        HttpUrl url = HttpUrl.parse(base.strip());
        if (url == null || url.query() != null || url.fragment() != null
                || !url.username().isEmpty() || !url.password().isEmpty()) {
            throw new IllegalArgumentException("自定义下载地址必须是有效的 HTTP(S) 目录链接");
        }
        String normalized = url.toString();
        return normalized.endsWith("/") ? normalized : normalized + "/";
    }

    static String resolveUrl(String mirrorMode, String customBaseUrl, ModelSpec spec) {
        String base = switch (mirrorMode) {
            case "huggingface" -> "https://huggingface.co" + spec.repoPath();
            case "hf_mirror" -> "https://hf-mirror.com" + spec.repoPath();
            case "custom" -> normalizeBase(customBaseUrl);
            default -> throw new IllegalArgumentException("不支持的下载镜像模式: " + mirrorMode);
        };
        if (base == null) {
            throw new IllegalArgumentException("使用自定义镜像时请先填写有效的下载地址");
        }
        return base + spec.fileName();
    }

    private final Context context;
    private final File rootDir;
    private final OkHttpClient http;
    private final PlamoSettingsStore settings;
    private final PlamoRuntimeLog log;
    private final Consumer<Map<String, Object>> emit;
    private final ExecutorService downloadWorker = Executors.newSingleThreadExecutor();
    private final AtomicReference<Call> activeDownloadCall = new AtomicReference<>();
    private final Map<String, ModelSpec> specs = new LinkedHashMap<>();
    private final Map<String, Long> revisions = new LinkedHashMap<>();
    private final Map<String, Boolean> verifiedMap = new LinkedHashMap<>();
    private long revision;
    private boolean busy;
    private boolean downloading;
    private volatile boolean downloadCancelled;
    private String downloadingModelId;
    private long downloadedBytes;
    private long totalBytes;
    private String downloadError;
    private String downloadErrorModelId;
    private long lastProgressNs;

    PlamoModelManager(Context context, OkHttpClient http, PlamoSettingsStore settings,
                      PlamoRuntimeLog log, Consumer<Map<String, Object>> emit) {
        this.context = context;
        this.rootDir = new File(context.getFilesDir(), "plamo-models");
        this.http = http;
        this.settings = settings;
        this.log = log;
        this.emit = emit;
        for (var spec : BUILTIN) {
            specs.put(spec.id(), spec);
        }
        restoreVerificationCache();
    }

    synchronized ModelSpec activeSpec(String id) {
        return specs.getOrDefault(id, specs.get(MODEL_08B_ID));
    }

    synchronized ModelSpec requireSpec(String id) {
        var spec = specs.get(id);
        if (spec == null) throw new IllegalArgumentException("Unknown PLaMo model ID: " + id);
        return spec;
    }

    File modelFile(ModelSpec spec) {
        return new File(new File(rootDir, spec.id()), spec.fileName());
    }

    File partFile(ModelSpec spec) {
        return new File(new File(rootDir, spec.id()), spec.fileName() + ".part");
    }

    synchronized boolean installed(ModelSpec spec) {
        File target = modelFile(spec);
        if (!target.isFile() || target.length() <= 1024) return false;
        try {
            return hasGgufHeader(target);
        } catch (IOException ignored) {
            return false;
        }
    }

    synchronized boolean isAnyInstalled() {
        for (var spec : BUILTIN) {
            if (installed(spec)) return true;
        }
        return false;
    }

    synchronized ModelFileHandle requireInstalled(String id) throws IOException {
        var spec = activeSpec(id);
        if (!installed(spec)) {
            throw new IOException("请先下载或导入 " + spec.displayName());
        }
        return new ModelFileHandle(
                spec,
                modelFile(spec),
                revisions.getOrDefault(spec.id(), 0L),
                Boolean.TRUE.equals(verifiedMap.get(spec.id()))
        );
    }

    synchronized Map<String, Object> statusMap() {
        var prefs = settings.get();
        var active = activeSpec(prefs.activeModelId());
        var list = new ArrayList<Map<String, Object>>(BUILTIN.size());
        for (var spec : BUILTIN) {
            File target = modelFile(spec);
            File part = partFile(spec);
            boolean ready = installed(spec);
            long partial = ready ? 0L : (part.isFile() ? Math.min(part.length(), spec.expectedSize()) : 0L);
            var item = new LinkedHashMap<String, Object>();
            item.put("id", spec.id());
            item.put("displayName", spec.displayName());
            item.put("subtitle", spec.subtitle());
            item.put("fileName", spec.fileName());
            item.put("repoPath", spec.repoPath());
            item.put("expectedSize", spec.expectedSize());
            item.put("expectedSha256", spec.expectedSha256());
            item.put("recommended", spec.recommended());
            item.put("installed", ready);
            item.put("verified", ready && Boolean.TRUE.equals(verifiedMap.get(spec.id())));
            item.put("actualSize", ready ? target.length() : 0L);
            item.put("partialBytes", partial);
            list.add(item);
        }
        boolean dlActive = downloading && !downloadCancelled;
        long dlTotal = totalBytes > 0
                ? totalBytes
                : (downloadingModelId != null && specs.containsKey(downloadingModelId)
                ? specs.get(downloadingModelId).expectedSize()
                : active.expectedSize());
        long dlBytes = dlActive ? downloadedBytes : 0L;
        double progress = dlActive && dlTotal > 0
                ? Math.min(1.0, (double) dlBytes / dlTotal)
                : (installed(active) ? 1.0 : 0.0);

        var status = new LinkedHashMap<String, Object>();
        status.put("activeModelId", active.id());
        status.put("activeDisplayName", active.displayName());
        status.put("installed", installed(active));
        status.put("verified", installed(active) && Boolean.TRUE.equals(verifiedMap.get(active.id())));
        status.put("anyInstalled", isAnyInstalled());
        status.put("importing", busy);
        status.put("downloading", dlActive);
        status.put("downloadingModelId", dlActive ? downloadingModelId : null);
        status.put("downloadProgress", progress);
        status.put("downloadedBytes", dlBytes);
        status.put("totalBytes", dlTotal);
        status.put("downloadError", downloadError);
        status.put("downloadErrorModelId", downloadErrorModelId);
        status.put("mirrorMode", prefs.mirrorMode());
        status.put("customBaseUrl", prefs.customBaseUrl());
        status.put("models", list);
        return status;
    }

    synchronized void selectModel(String modelId) {
        requireSpec(modelId);
        settings.update(Map.of("activeModelId", modelId));
        publish();
    }

    synchronized Map<String, Object> startDownload(String modelId, String mirrorModeOverride,
                                                   String customBaseOverride) {
        if (downloading && !downloadCancelled) {
            if (modelId == null || modelId.equals(downloadingModelId)) {
                return statusMap();
            }
            throw new IllegalStateException("另一个模型正在下载中，请先等待完成或取消当前下载");
        }
        if (downloading || busy) {
            throw new IllegalStateException("正在执行模型操作，请稍候");
        }
        var prefs = settings.get();
        ModelSpec spec = modelId == null || modelId.isBlank()
                ? activeSpec(prefs.activeModelId())
                : requireSpec(modelId);
        String mirror = mirrorModeOverride != null
                ? PlamoSettingsStore.normalizeMirrorMode(mirrorModeOverride)
                : prefs.mirrorMode();
        String customBase = customBaseOverride != null ? customBaseOverride : prefs.customBaseUrl();
        String url = resolveUrl(mirror, customBase, spec);

        var updates = new LinkedHashMap<String, Object>();
        updates.put("activeModelId", spec.id());
        updates.put("mirrorMode", mirror);
        if (customBaseOverride != null) {
            updates.put("customBaseUrl", customBase.isBlank() ? null : customBase);
        }
        settings.update(updates);

        downloadError = null;
        downloadErrorModelId = null;
        if (installed(spec) && Boolean.TRUE.equals(verifiedMap.get(spec.id()))) {
            publish();
            return statusMap();
        }

        File part = partFile(spec);
        long existing = part.isFile() ? Math.min(part.length(), spec.expectedSize()) : 0L;
        downloadCancelled = false;
        downloading = true;
        downloadingModelId = spec.id();
        downloadedBytes = existing;
        totalBytes = spec.expectedSize();
        lastProgressNs = 0L;
        publish();

        if (!url.startsWith("https://")) {
            log.add("WARN", "下载", "自定义下载源使用非 HTTPS 协议，建议优先使用 HTTPS");
        }
        log.add("INFO", "下载", "开始下载 " + spec.displayName() + "（" + mirror + "）");
        downloadWorker.execute(() -> runDownload(spec, url));
        return statusMap();
    }

    synchronized void cancelDownload() {
        if (!downloading) return;
        downloadCancelled = true;
        Call call = activeDownloadCall.get();
        if (call != null) call.cancel();
        log.add("INFO", "下载", "已取消模型下载（已保留断点缓存）");
        publish();
    }

    private void checkDownloadCancelled() {
        if (downloadCancelled || Thread.currentThread().isInterrupted()) {
            throw new CancellationException("已取消模型下载");
        }
    }

    private void runDownload(ModelSpec spec, String url) {
        try {
            File part = partFile(spec);
            Files.createDirectories(part.getParentFile().toPath());
            if (part.isFile() && part.length() > spec.expectedSize()) {
                Files.deleteIfExists(part.toPath());
            }
            if (!part.isFile() || part.length() != spec.expectedSize()) {
                ResumableDownload.get(
                        http,
                        url,
                        Map.of(),
                        part,
                        spec.expectedSize(),
                        activeDownloadCall,
                        this::checkDownloadCancelled,
                        this::updateDownloadProgress
                );
            }
            checkDownloadCancelled();
            if (!hasGgufHeader(part)) {
                Files.deleteIfExists(part.toPath());
                throw new ImportError("INVALID_FILE", "下载的文件不是有效的 GGUF 模型，已删除缓存");
            }
            String actualHash;
            try (InputStream in = Files.newInputStream(part.toPath())) {
                actualHash = sha256(in, this::checkDownloadCancelled);
            }
            if (!spec.expectedSha256().equalsIgnoreCase(actualHash)) {
                Files.deleteIfExists(part.toPath());
                throw new ImportError("CHECKSUM_MISMATCH", "模型文件 SHA-256 校验失败，已清理损坏缓存，请重试下载");
            }

            File dest = modelFile(spec);
            synchronized (this) {
                checkDownloadCancelled();
                replaceAtomic(part.toPath(), dest.toPath());
                String fingerprint = dest.length() + "/" + dest.lastModified();
                context.getSharedPreferences("plamo_model_identity", Context.MODE_PRIVATE).edit()
                        .putString(spec.id() + "_fp", fingerprint)
                        .putBoolean(spec.id() + "_verified", true)
                        .apply();
                revisions.put(spec.id(), ++revision);
                verifiedMap.put(spec.id(), true);
                downloadedBytes = spec.expectedSize();
                totalBytes = spec.expectedSize();
            }
            log.add("INFO", "下载", "已下载并校验 " + spec.displayName());
        } catch (CancellationException ignored) {
            // Keep .part file for resuming later.
        } catch (IOException | RuntimeException failure) {
            synchronized (this) {
                if (!downloadCancelled) {
                    downloadErrorModelId = spec.id();
                    downloadError = failure instanceof ImportError
                            ? failure.getMessage()
                            : "模型下载失败：" + (failure.getMessage() == null ? "请检查网络或切换镜像源" : failure.getMessage());
                    log.add("ERROR", "下载", downloadError);
                }
            }
        } finally {
            synchronized (this) {
                downloading = false;
                downloadCancelled = false;
                downloadingModelId = null;
                lastProgressNs = 0L;
                publish();
            }
        }
    }

    private synchronized void updateDownloadProgress(long bytes, long total) {
        downloadedBytes = bytes;
        if (total > 0) totalBytes = total;
        long now = System.nanoTime();
        if (!downloadCancelled && (now - lastProgressNs >= 200_000_000L || (total > 0 && bytes >= total))) {
            lastProgressNs = now;
            publish();
        }
    }

    void refreshVerificationCache() {
        var prefs = context.getSharedPreferences("plamo_model_identity", Context.MODE_PRIVATE);
        for (var spec : BUILTIN) {
            File target = modelFile(spec);
            if (!target.isFile() || target.length() <= 1024) {
                synchronized (this) {
                    verifiedMap.put(spec.id(), false);
                }
                continue;
            }
            String fingerprint = target.length() + "/" + target.lastModified();
            String cachedFp = prefs.getString(spec.id() + "_fp", "");
            boolean verified;
            if (fingerprint.equals(cachedFp)) {
                verified = prefs.getBoolean(spec.id() + "_verified", false);
            } else if (target.length() != spec.expectedSize()) {
                verified = false;
                prefs.edit().putString(spec.id() + "_fp", fingerprint).putBoolean(spec.id() + "_verified", false).apply();
            } else {
                try (InputStream in = Files.newInputStream(target.toPath())) {
                    String hash = sha256(in, () -> {});
                    verified = spec.expectedSha256().equalsIgnoreCase(hash);
                } catch (IOException ignored) {
                    verified = false;
                }
                prefs.edit().putString(spec.id() + "_fp", fingerprint).putBoolean(spec.id() + "_verified", verified).apply();
            }
            synchronized (this) {
                verifiedMap.put(spec.id(), verified);
            }
        }
        publish();
    }

    private void restoreVerificationCache() {
        var prefs = context.getSharedPreferences("plamo_model_identity", Context.MODE_PRIVATE);
        for (var spec : BUILTIN) {
            File target = modelFile(spec);
            if (!target.isFile()) {
                verifiedMap.put(spec.id(), false);
                continue;
            }
            String fingerprint = target.length() + "/" + target.lastModified();
            boolean cached = fingerprint.equals(prefs.getString(spec.id() + "_fp", ""))
                    && prefs.getBoolean(spec.id() + "_verified", false);
            verifiedMap.put(spec.id(), cached);
        }
    }

    /**
     * Imports a local GGUF file via Android SAF Uri.
     * If requestedModelId is null, auto-identifies the V2 model by SHA-256 and size.
     */
    Map<String, Object> importModel(String requestedModelId, Uri uri) throws IOException {
        ModelSpec requested = requestedModelId == null ? null : requireSpec(requestedModelId);
        synchronized (this) {
            if (busy || downloading) throw new ImportError("BUSY", "正在下载、导入或删除模型，请稍候");
            busy = true;
            downloadError = null;
            downloadErrorModelId = null;
            publish();
        }
        Path stageDir = rootDir.toPath();
        Files.createDirectories(stageDir);
        Path stage = Files.createTempFile(stageDir, "import-", ".gguf.part");
        try {
            CopyStats stats;
            try (InputStream in = context.getContentResolver().openInputStream(uri)) {
                if (in == null) throw new ImportError("INVALID_FILE", "无法打开所选文件");
                stats = streamAndHashGguf(in, stage);
            }
            ModelSpec matched = matchPinnedByDigest(stats.bytes(), stats.sha256());
            ModelSpec targetSpec;
            boolean verified;
            if (requested == null) {
                if (matched == null) {
                    throw new ImportError(
                            "UNRECOGNIZED_MODEL",
                            "未匹配到 PLaMo 3 0.8B V2 或 2B V2 的官方 SHA-256 校验和；如需测试自定义 GGUF，请在对应槽位导入。"
                    );
                }
                targetSpec = matched;
                verified = true;
            } else {
                if (matched != null && !matched.id().equals(requested.id())) {
                    throw new ImportError(
                            "WRONG_MODEL_SLOT",
                            "所选文件是 " + matched.displayName() + "，请导入到对应槽位或使用自动识别导入。"
                    );
                }
                targetSpec = requested;
                verified = matched != null && matched.id().equals(requested.id());
            }

            File dest = modelFile(targetSpec);
            Files.createDirectories(dest.getParentFile().toPath());
            replaceAtomic(stage, dest.toPath());
            Files.deleteIfExists(partFile(targetSpec).toPath());
            String fingerprint = dest.length() + "/" + dest.lastModified();
            context.getSharedPreferences("plamo_model_identity", Context.MODE_PRIVATE).edit()
                    .putString(targetSpec.id() + "_fp", fingerprint)
                    .putBoolean(targetSpec.id() + "_verified", verified)
                    .apply();

            synchronized (this) {
                revisions.put(targetSpec.id(), ++revision);
                verifiedMap.put(targetSpec.id(), verified);
                var currentActive = activeSpec(settings.get().activeModelId());
                if (requested == null || !installed(currentActive)) {
                    settings.update(Map.of("activeModelId", targetSpec.id()));
                }
            }
            log.add("INFO", "模型", "已导入 " + targetSpec.displayName()
                    + (verified ? "（SHA-256 已校验）" : "（自定义 GGUF）"));
            return statusMap();
        } finally {
            Files.deleteIfExists(stage);
            synchronized (this) {
                busy = false;
                publish();
            }
        }
    }

    synchronized Map<String, Object> deleteModel(String modelId) throws IOException {
        if (busy || downloading) throw new IllegalStateException("正在执行模型操作，请稍候");
        var spec = requireSpec(modelId);
        busy = true;
        try {
            Files.deleteIfExists(modelFile(spec).toPath());
            Files.deleteIfExists(partFile(spec).toPath());
            revisions.put(spec.id(), ++revision);
            verifiedMap.put(spec.id(), false);
            context.getSharedPreferences("plamo_model_identity", Context.MODE_PRIVATE).edit()
                    .remove(spec.id() + "_fp")
                    .remove(spec.id() + "_verified")
                    .apply();
            log.add("INFO", "模型", "已移除 " + spec.displayName());
            return statusMap();
        } finally {
            busy = false;
            publish();
        }
    }

    record CopyStats(long bytes, String sha256) {}

    static CopyStats streamAndHashGguf(InputStream in, Path dest) throws IOException {
        MessageDigest md;
        try {
            md = MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
        byte[] header = new byte[4];
        int headerRead = 0;
        long total = 0;
        byte[] buf = new byte[64 * 1024];
        try (OutputStream out = Files.newOutputStream(dest)) {
            for (int n; (n = in.read(buf)) != -1; ) {
                if (headerRead < 4) {
                    int take = Math.min(4 - headerRead, n);
                    System.arraycopy(buf, 0, header, headerRead, take);
                    headerRead += take;
                    if (headerRead == 4 && !Arrays.equals(header, new byte[]{'G', 'G', 'U', 'F'})) {
                        throw new ImportError("INVALID_FILE", "所选文件不是有效的 GGUF 模型文件");
                    }
                }
                md.update(buf, 0, n);
                out.write(buf, 0, n);
                total += n;
            }
        }
        if (headerRead < 4 || total <= 1024 || !Arrays.equals(header, new byte[]{'G', 'G', 'U', 'F'})) {
            throw new ImportError("INVALID_FILE", "所选文件不是有效的 GGUF 模型文件");
        }
        var hex = new StringBuilder(64);
        for (byte b : md.digest()) hex.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        return new CopyStats(total, hex.toString());
    }

    static boolean hasGgufHeader(File candidate) throws IOException {
        if (candidate.length() <= 1024) return false;
        try (InputStream in = Files.newInputStream(candidate.toPath())) {
            byte[] header = new byte[4];
            int offset = 0;
            while (offset < 4) {
                int read = in.read(header, offset, 4 - offset);
                if (read < 0) return false;
                offset += read;
            }
            return Arrays.equals(header, new byte[]{'G', 'G', 'U', 'F'});
        }
    }

    private static String sha256(InputStream in, Runnable checkpoint) throws IOException {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] buf = new byte[64 * 1024];
            for (int n; (n = in.read(buf)) != -1; ) {
                checkpoint.run();
                md.update(buf, 0, n);
            }
            var hex = new StringBuilder(64);
            for (byte b : md.digest()) hex.append(String.format(Locale.ROOT, "%02x", b & 0xff));
            return hex.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }

    private static void replaceAtomic(Path from, Path to) throws IOException {
        try {
            Files.move(from, to, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } catch (java.nio.file.AtomicMoveNotSupportedException ignored) {
            Files.move(from, to, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private void publish() {
        emit.accept(Map.of("type", "status_update"));
    }
}
