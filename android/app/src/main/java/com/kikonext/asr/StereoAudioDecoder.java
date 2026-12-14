package com.kikonext.asr;

import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;

import java.io.EOFException;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Objects;
import java.util.function.DoubleConsumer;

final class StereoAudioDecoder {
    static final int RATE = 16_000;
    private static final int FRAME_BYTES = 4;
    private static final int BUFFER_BYTES = 64 * 1024;

    private static final long PREVIEW_SAMPLES = 38L * RATE;

    record Decoded(File pcmFile, long totalSamples, boolean isMono, boolean decoderEos) {
        boolean previewEof() { return decoderEos || totalSamples < PREVIEW_SAMPLES; }
    }
    record Window(float[] left, float[] right) {}

    static Decoded decode(File input, File output, Runnable checkpoint, DoubleConsumer progress) throws IOException {
        try (var sink = new FileOutputStream(output)) {
            var resampler = new Resampler(sink);
            if (!decodeWave(input, resampler, checkpoint, progress)) {
                decodeMedia(input.getAbsolutePath(), null, -1, resampler, checkpoint, progress);
            }
            resampler.finish();
            if (resampler.written == 0) throw new IOException("Audio contains no samples");
            progress.accept(1);
            return new Decoded(output, resampler.written, resampler.mono, true);
        }
    }

    static boolean decodeWave(File file, Resampler output, Runnable checkpoint, DoubleConsumer progress)
            throws IOException {
        try (var input = new RandomAccessFile(file, "r")) {
            if (input.length() < 12 || input.readInt() != 0x52494646) return false; // RIFF
            long riffEnd = Math.min(input.length(), readUInt(input) + 8);
            if (input.readInt() != 0x57415645) return false; // WAVE
            int rate = 0, channels = 0, sampleBytes = 0;
            boolean floating = false;
            long dataStart = 0, dataSize = 0;
            while (input.getFilePointer() + 8 <= riffEnd) {
                checkpoint.run();
                int tag = input.readInt();
                long size = readUInt(input);
                long start = input.getFilePointer();
                if (size > riffEnd - start) throw new EOFException("Truncated WAV chunk");
                if (tag == 0x666d7420 && size >= 16) { // fmt
                    int format = readUShort(input);
                    channels = readUShort(input);
                    rate = Math.toIntExact(readUInt(input));
                    readUInt(input); // byte rate
                    int align = readUShort(input);
                    int bits = readUShort(input);
                    if (format == 0xfffe && size >= 40) {
                        input.seek(start + 24);
                        format = readUShort(input); // WAVE_FORMAT_EXTENSIBLE subformat
                    }
                    floating = format == 3;
                    if (floating ? bits != 32 : (format != 1 || bits < 8 || bits > 32 || bits % 8 != 0)) {
                        return false;
                    }
                    sampleBytes = bits / 8;
                    if (channels == 0 || align != channels * sampleBytes) throw new IOException("Invalid WAV format");
                } else if (tag == 0x64617461) { // data
                    dataStart = start;
                    dataSize = size;
                }
                if (rate > 0 && dataStart > 0) break;
                input.seek(start + size + (size & 1));
            }
            if (rate <= 0 || dataStart == 0) return false;
            int stride = channels * sampleBytes;
            if (dataSize % stride != 0) return false;
            output.configure(rate, channels);
            byte[] buffer = new byte[Math.max(1, BUFFER_BYTES / stride) * stride];
            input.seek(dataStart);
            for (long left = dataSize; left > 0;) {
                checkpoint.run();
                int count = (int) Math.min(left, buffer.length);
                input.readFully(buffer, 0, count);
                output.accept(ByteBuffer.wrap(buffer, 0, count).order(ByteOrder.LITTLE_ENDIAN), channels, sampleBytes, floating);
                left -= count;
                progress.accept(1 - (double) left / dataSize);
            }
            return true;
        }
    }

    private static int readUShort(RandomAccessFile input) throws IOException {
        return Short.toUnsignedInt(Short.reverseBytes(input.readShort()));
    }

    private static long readUInt(RandomAccessFile input) throws IOException {
        return Integer.toUnsignedLong(Integer.reverseBytes(input.readInt()));
    }

    // Decode 30 s plus enough lookahead to finish the last VAD clip (max 8 s).
    static Decoded preview(String source, java.util.Map<String,String> headers, long startMs,
                           File file, Runnable checkpoint) throws IOException {
        try (var sink = new FileOutputStream(file)) {
            var output = new Resampler(sink);
            boolean eos = decodeMedia(source, headers, startMs, output, checkpoint, ignored -> {});
            output.finish();
            if (output.written == 0) throw new IOException("No audio in preview window");
            return new Decoded(file, output.written, output.mono, eos);
        }
    }

    private static boolean decodeMedia(String source, java.util.Map<String,String> headers, long startMs,
                                    Resampler output, Runnable checkpoint, DoubleConsumer progress)
            throws IOException {
        var extractor = new MediaExtractor();
        MediaCodec codec = null;
        try {
            if (headers == null) extractor.setDataSource(source);
            else extractor.setDataSource(source, headers);
            MediaFormat format = null;
            String mime = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                var track = extractor.getTrackFormat(i);
                String type = track.getString(MediaFormat.KEY_MIME);
                if (type != null && type.startsWith("audio/")) {
                    extractor.selectTrack(i);
                    format = track;
                    mime = type;
                    break;
                }
            }
            if (format == null) throw new IOException("No audio track found");
            long durationUs = format.getLong(MediaFormat.KEY_DURATION, 0);
            if (startMs > 0) {
                extractor.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
                long actual = extractor.getSampleTime();
                if (actual < 0 || actual > startMs * 1000 + 100_000 || startMs * 1000 - actual > 10_000_000)
                    throw new IOException("Source cannot seek to preview window");
                output.skip = Math.max(0, (startMs * 1000 - actual) * RATE / 1_000_000);
            }
            if ("audio/raw".equals(mime)) {
                int channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                int encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT);
                int bytes = sampleBytes(encoding);
                output.configure(format.getInteger(MediaFormat.KEY_SAMPLE_RATE), channels);
                long maximum = Math.max(format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, BUFFER_BYTES), BUFFER_BYTES);
                ByteBuffer raw = ByteBuffer.allocateDirect(Math.toIntExact(maximum)).order(ByteOrder.LITTLE_ENDIAN);
                while (true) {
                    checkpoint.run();
                    long size = extractor.getSampleSize();
                    if (size < 0) break;
                    if (size > raw.capacity()) {
                        raw = ByteBuffer.allocateDirect(Math.toIntExact(size)).order(ByteOrder.LITTLE_ENDIAN);
                    }
                    raw.clear();
                    int count = extractor.readSampleData(raw, 0);
                    if (count < 0) break;
                    raw.position(0).limit(count);
                    output.accept(raw, channels, bytes, encoding == AudioFormat.ENCODING_PCM_FLOAT);
                    if (startMs >= 0 && output.written >= PREVIEW_SAMPLES) return !extractor.advance();
                    if (durationUs > 0) progress.accept((double) extractor.getSampleTime() / durationUs);
                    extractor.advance();
                }
                return true;
            }
            codec = MediaCodec.createDecoderByType(Objects.requireNonNull(mime));
            codec.configure(format, null, null, 0);
            codec.start();

            var info = new MediaCodec.BufferInfo();
            boolean inputDone = false;
            boolean outputDone = false;
            int channels = 0, encoding = AudioFormat.ENCODING_PCM_16BIT;
            long lastActivity = System.nanoTime();
            while (!outputDone) {
                checkpoint.run();
                if (!inputDone) {
                    int index = codec.dequeueInputBuffer(10_000);
                    if (index >= 0) {
                        ByteBuffer buffer = Objects.requireNonNull(codec.getInputBuffer(index));
                        buffer.clear();
                        int count = extractor.readSampleData(buffer, 0);
                        if (count < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputDone = true;
                        } else {
                            codec.queueInputBuffer(index, 0, count, extractor.getSampleTime(), 0);
                            extractor.advance();
                        }
                        lastActivity = System.nanoTime();
                    }
                }
                int index = codec.dequeueOutputBuffer(info, 10_000);
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    var decoded = codec.getOutputFormat();
                    channels = decoded.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    encoding = decoded.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT);
                    output.configure(decoded.getInteger(MediaFormat.KEY_SAMPLE_RATE), channels);
                    lastActivity = System.nanoTime();
                } else if (index >= 0) {
                    try {
                        if (info.size > 0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                            if (channels <= 0) {
                                channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT, 0);
                                encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT);
                                output.configure(format.getInteger(MediaFormat.KEY_SAMPLE_RATE, 0), channels);
                            }
                            var buffer = Objects.requireNonNull(codec.getOutputBuffer(index)).order(ByteOrder.LITTLE_ENDIAN);
                            buffer.position(info.offset).limit(info.offset + info.size);
                            output.accept(buffer, channels, sampleBytes(encoding), encoding == AudioFormat.ENCODING_PCM_FLOAT);
                        }
                        if (durationUs > 0) progress.accept((double) info.presentationTimeUs / durationUs);
                        outputDone = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
                    } finally {
                        codec.releaseOutputBuffer(index, false);
                    }
                    if (startMs >= 0 && output.written >= PREVIEW_SAMPLES) return outputDone;
                    lastActivity = System.nanoTime();
                } else if (System.nanoTime() - lastActivity > 30_000_000_000L) {
                    throw new IOException("Audio decoder stalled");
                }
            }
            return true;
        } finally {
            try {
                if (codec != null) codec.release();
            } finally {
                extractor.release();
            }
        }
    }

    private static int sampleBytes(int encoding) throws IOException {
        return switch (encoding) {
            case AudioFormat.ENCODING_PCM_8BIT -> 1;
            case AudioFormat.ENCODING_PCM_16BIT -> 2;
            case AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3;
            case AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4;
            default -> throw new IOException("Unsupported decoded PCM encoding " + encoding);
        };
    }

    private static double sample(ByteBuffer pcm, int bytes, boolean floating) {
        if (floating) {
            float value = pcm.getFloat();
            return Float.isFinite(value) ? value : 0;
        }
        return switch (bytes) {
            case 1 -> ((pcm.get() & 255) - 128) / 128.0;
            case 2 -> pcm.getShort() / 32768.0;
            case 3 -> ((pcm.get() & 255) | ((pcm.get() & 255) << 8) | (pcm.get() << 16)) / 8388608.0;
            case 4 -> pcm.getInt() / 2147483648.0;
            default -> throw new IllegalArgumentException("Unsupported PCM width");
        };
    }

    // Fourth-order Butterworth low-pass as two biquads. Keep state across codec buffers.
    private static final class LowPass {
        private final double b, a1, a2;
        private double z1, z2;

        LowPass(int rate, double q) {
            double k = Math.tan(Math.PI * 6800 / rate);
            double norm = 1 / (1 + k / q + k * k);
            b = k * k * norm;
            a1 = 2 * (k * k - 1) * norm;
            a2 = (1 - k / q + k * k) * norm;
        }

        double filter(double sample) {
            double x = b * sample;
            double y = x + z1;
            z1 = 2 * x - a1 * y + z2;
            z2 = x - a2 * y;
            return y;
        }
    }

    static final class Resampler {
        private LowPass left1, left2, right1, right2;
        private final byte[] buffer = new byte[BUFFER_BYTES];
        private int buffered;
        private final OutputStream output;
        private int inputRate;
        private int inputChannels;
        private long inputFrames;
        private long nextTick;
        private long written;
        private long skip;
        private double previousLeft, previousRight;
        private boolean mono = true;

        Resampler(OutputStream output) { this.output = output; }

        void configure(int rate, int channels) throws IOException {
            if (rate <= 0 || channels <= 0) throw new IOException("Invalid decoded PCM format");
            if (inputFrames > 0 && (rate != inputRate || channels != inputChannels)) {
                throw new IOException("Audio changed sample rate or channel count during decoding");
            }
            if (rate != inputRate && rate > RATE) {
                left1 = new LowPass(rate, 0.5411961);
                left2 = new LowPass(rate, 1.306563);
                right1 = new LowPass(rate, 0.5411961);
                right2 = new LowPass(rate, 1.306563);
            }
            inputRate = rate;
            inputChannels = channels;
            mono = channels == 1;
        }

        void accept(ByteBuffer pcm, int channels, int bytes, boolean floating) throws IOException {
            int stride = channels * bytes;
            if (stride <= 0 || pcm.remaining() % stride != 0) throw new IOException("Incomplete decoded PCM frame");
            while (pcm.hasRemaining()) {
                double left = sample(pcm, bytes, floating);
                double right = channels > 1 ? sample(pcm, bytes, floating) : left;
                if (channels > 2) {
                    // Share additional channels equally between both ears and normalize the sum.
                    double shared = 0;
                    for (int c = 2; c < channels; c++) shared += 0.5 * sample(pcm, bytes, floating);
                    double gain = 1.0 / (1 + 0.5 * (channels - 2));
                    left = (left + shared) * gain;
                    right = (right + shared) * gain;
                }
                if (inputRate > RATE) {
                    left = left2.filter(left1.filter(left));
                    right = mono ? left : right2.filter(right1.filter(right));
                }
                long tick = inputFrames++ * RATE;
                while (nextTick <= tick) {
                    double fraction = 1 - (tick - nextTick) / (double) RATE;
                    write(previousLeft + (left - previousLeft) * fraction,
                            previousRight + (right - previousRight) * fraction);
                }
                previousLeft = left;
                previousRight = right;
            }
        }

        void finish() throws IOException {
            while (nextTick < inputFrames * RATE) write(previousLeft, previousRight);
            if (buffered > 0) flushBuffer();
        }

        private void flushBuffer() throws IOException {
            output.write(buffer, 0, buffered);
            buffered = 0;
        }

        private void write(double left, double right) throws IOException {
            if (skip > 0) {
                skip--;
                nextTick += inputRate;
                return;
            }
            writeSample(left);
            writeSample(right);
            if (buffered == buffer.length) flushBuffer();
            nextTick += inputRate;
            written++;
        }

        private void writeSample(double value) {
            int s = (int) Math.max(-32768, Math.min(32767, Math.round(value * 32768)));
            buffer[buffered++] = (byte) s;
            buffer[buffered++] = (byte) (s >>> 8);
        }
    }

    static final class Reader implements AutoCloseable {
        private final RandomAccessFile file;
        private final long totalSamples;
        private final byte[] bytes = new byte[BUFFER_BYTES];

        Reader(File pcmFile, long totalSamples) throws IOException {
            this.file = new RandomAccessFile(pcmFile, "r");
            this.totalSamples = totalSamples;
        }

        Window readWindow(long startSample, int frameSamples, int leftPadSamples, int rightPadSamples) throws IOException {
            int count = Math.addExact(frameSamples, Math.addExact(leftPadSamples, rightPadSamples));
            float[] left = new float[count], right = new float[count];
            long rawStart = startSample - leftPadSamples;
            long first = Math.max(0, rawStart);
            long end = Math.min(rawStart + count, totalSamples);
            if (first < end) {
                file.seek(first * FRAME_BYTES);
                for (long at = first; at < end;) {
                    int size = (int) Math.min(end - at, bytes.length / FRAME_BYTES);
                    file.readFully(bytes, 0, size * FRAME_BYTES);
                    int dst = (int) (at - rawStart);
                    for (int i = 0; i < size; i++) {
                        left[dst + i] = readShort(bytes, i * FRAME_BYTES) / 32768f;
                        right[dst + i] = readShort(bytes, i * FRAME_BYTES + 2) / 32768f;
                    }
                    at += size;
                }
            }
            return new Window(left, right);
        }

        @Override public void close() throws IOException { file.close(); }
    }

    static byte[] readSegmentMono(File pcmFile, long totalSamples, AsmrSegmenter.SpeechSegment segment)
            throws IOException {
        long start = Math.max(0, Math.min(totalSamples, Math.round(segment.startMs() * RATE / 1000)));
        long end = Math.max(start, Math.min(totalSamples, Math.round(segment.endMs() * RATE / 1000)));
        float leftGain = switch (segment.channel()) {
            case "left" -> 0.85f;
            case "right" -> 0.15f;
            default -> 0.5f;
        };
        float rightGain = 1f - leftGain;
        byte[] mono = new byte[Math.toIntExact((end - start) * 2)];
        byte[] raw = new byte[BUFFER_BYTES];
        try (var pcm = new RandomAccessFile(pcmFile, "r")) {
            pcm.seek(start * FRAME_BYTES);
            for (int out = 0; out < mono.length;) {
                int frames = Math.min((mono.length - out) / 2, raw.length / FRAME_BYTES);
                pcm.readFully(raw, 0, frames * FRAME_BYTES);
                for (int i = 0; i < frames; i++) {
                    int left = readShort(raw, i * FRAME_BYTES);
                    int right = readShort(raw, i * FRAME_BYTES + 2);
                    int mixed = Math.max(-32768, Math.min(32767, Math.round(leftGain * left + rightGain * right)));
                    mono[out++] = (byte) mixed;
                    mono[out++] = (byte) (mixed >>> 8);
                }
            }
        }
        return mono;
    }

    private static short readShort(byte[] raw, int index) {
        return (short) ((raw[index] & 255) | (raw[index + 1] << 8));
    }
}
