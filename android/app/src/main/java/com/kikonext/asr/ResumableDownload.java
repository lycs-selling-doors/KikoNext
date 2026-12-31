package com.kikonext.asr;

import okhttp3.Call;
import okhttp3.OkHttpClient;
import okhttp3.Request;

import java.io.BufferedOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;

public final class ResumableDownload {
    private static final Pattern RANGE = Pattern.compile("bytes (\\d+)-(\\d+)/(\\d+|\\*)");
    private static final Pattern UNSATISFIED = Pattern.compile("bytes \\*/(\\d+)");

    public interface Progress { void update(long bytes, long total); }

    public static void get(OkHttpClient client, String url, Map<String, String> headers, File part, long expectedBytes,
                    AtomicReference<Call> active, Runnable checkpoint, Progress progress) throws IOException {
        long existing = part.length();
        var request = new Request.Builder().url(url);
        headers.forEach(request::header);
        request.header("Accept-Encoding", "identity").removeHeader("Range");
        if (existing > 0) request.header("Range", "bytes=" + existing + "-");

        Call call = client.newCall(request.build());
        active.set(call);
        try {
            checkpoint.run();
            try (var response = call.execute()) {
                String rangeHeader = response.header("Content-Range", "");
                if (response.code() == 416 && existing > 0) {
                    var range = UNSATISFIED.matcher(rangeHeader);
                    if (existing == expectedBytes && range.matches() && Long.parseLong(range.group(1)) == existing) {
                        progress.update(existing, existing);
                        return;
                    }
                    Files.deleteIfExists(part.toPath());
                    throw new IOException("Download returned HTTP 416 at the saved byte offset");
                }
                if ((response.code() != 200 && response.code() != 206) || response.body() == null) {
                    throw new IOException("Download returned HTTP " + response.code());
                }
                long responseBytes = response.body().contentLength();
                String length = response.header("Content-Length");
                if (length != null) {
                    long declared = Long.parseLong(length);
                    if (declared < 0 || (responseBytes >= 0 && declared != responseBytes)) {
                        throw new IOException("Download returned a conflicting Content-Length");
                    }
                    responseBytes = declared;
                }
                long total = responseBytes;
                if (response.code() == 206) {
                    var range = RANGE.matcher(rangeHeader);
                    if (!range.matches() || Long.parseLong(range.group(1)) != existing) {
                        throw new IOException("Download returned an unexpected byte range");
                    }
                    long lastByte = Long.parseLong(range.group(2));
                    long rangeBytes = lastByte - existing + 1;
                    total = "*".equals(range.group(3)) ? -1 : Long.parseLong(range.group(3));
                    if (rangeBytes <= 0 || (total >= 0 && lastByte >= total)
                            || (responseBytes >= 0 && responseBytes != rangeBytes)) {
                        throw new IOException("Download returned an invalid byte range length");
                    }
                    responseBytes = rangeBytes;
                } else {
                    existing = 0; // The origin ignored Range. Replace the partial file.
                }
                if (expectedBytes >= 0) {
                    if (total >= 0 && total != expectedBytes) throw new IOException("Download size differs from the catalog");
                    total = expectedBytes;
                }
                long written = existing;
                try (var input = response.body().byteStream();
                     var output = new BufferedOutputStream(new FileOutputStream(part, existing > 0))) {
                    byte[] buffer = new byte[64 * 1024];
                    progress.update(written, total);
                    for (int n; (n = input.read(buffer)) != -1;) {
                        checkpoint.run();
                        written += n;
                        if (total >= 0 && written > total) throw new IOException("Download exceeded the expected size");
                        output.write(buffer, 0, n);
                        progress.update(written, total);
                    }
                }
                if (written == 0 || Files.size(part.toPath()) != written
                        || (total >= 0 && written != total)
                        || (responseBytes >= 0 && written - existing != responseBytes)) {
                    throw new IOException("Download ended before the file was complete");
                }
                checkpoint.run();
            }
        } catch (NumberFormatException invalid) {
            throw new IOException("Invalid download length", invalid);
        } finally {
            active.compareAndSet(call, null);
        }
    }
}
