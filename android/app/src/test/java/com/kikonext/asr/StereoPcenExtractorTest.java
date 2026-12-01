package com.kikonext.asr;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.util.Random;

import static org.junit.Assert.*;

public class StereoPcenExtractorTest {
    private static final int CHUNK_FRAMES = 50;

    @Rule public final TemporaryFolder temporary = new TemporaryFolder();

    @Test public void overlapMatchesFullArrayIncludingBothFileBoundaries() throws Exception {
        int samples = 320 * 122 + 17;
        int frames = (samples - 1) / 320 + 1;
        float[] left = new float[samples], right = new float[samples];
        ByteBuffer bytes = ByteBuffer.allocate(samples * 4).order(ByteOrder.LITTLE_ENDIAN);
        Random random = new Random(42);
        for (int i = 0; i < samples; i++) {
            short l = (short) (0.6 * Short.MAX_VALUE * Math.sin(i * .04) + random.nextInt(400));
            short r = (short) (0.3 * Short.MAX_VALUE * Math.cos(i * .12) + random.nextInt(700));
            left[i] = l / 32768f;
            right[i] = r / 32768f;
            bytes.putShort(l).putShort(r);
        }
        var pcm = temporary.newFile("stereo-16k.pcm");
        Files.write(pcm.toPath(), bytes.array());
        var full = new StereoPcenExtractor().extractFrameRange(left, right, samples, 0, frames, false);
        assertEquals(frames, full.frames());
        assertEquals(1 * 3 * 64 * frames, full.tensorNCHW().length);
        assertEquals(frames, full.leftRatio().length);
        var extractor = new StereoPcenExtractor();
        float maxDiff = 0;
        try (var input = new StereoAudioDecoder.Reader(pcm, samples)) {
            for (int start = 0; start < frames; start += CHUNK_FRAMES) {
                int end = Math.min(start + CHUNK_FRAMES, frames);
                var chunk = extractor.extractWindow(input, start, end, false);
                int count = chunk.frames();
                assertEquals(end - start, count);
                assertEquals(3 * 64 * count, chunk.tensorNCHW().length);
                for (int t = 0; t < count; t++) {
                    assertEquals(full.leftRatio()[start + t], chunk.leftRatio()[t], 0f);
                    for (int band = 0; band < 3 * 64; band++) {
                        float expected = full.tensorNCHW()[band * frames + start + t];
                        float actual = chunk.tensorNCHW()[band * count + t];
                        assertTrue(Float.isFinite(actual));
                        maxDiff = Math.max(maxDiff, Math.abs(expected - actual));
                        assertEquals(Float.floatToIntBits(expected), Float.floatToIntBits(actual));
                    }
                }
            }
        }
        assertTrue("Chunked extraction drift: " + maxDiff, maxDiff < 1e-5);
    }

    @Test public void monoUsesMidChannelAndZeroAsymmetry() {
        float[] mono = new float[640];
        mono[0] = .75f;
        var features = new StereoPcenExtractor().extractFrameRange(mono, mono, mono.length, 0, 2, true);
        assertArrayEquals(new float[] {.5f, .5f}, features.leftRatio(), 0f);
        for (int i = 128; i < 256; i++) assertEquals(0, features.tensorNCHW()[i], 0);
    }

    @Test public void pcmWavFastPathResamplesAndDuplicatesMono() throws Exception {
        ByteBuffer wave = ByteBuffer.allocate(50).order(ByteOrder.LITTLE_ENDIAN);
        wave.putInt(0x46464952).putInt(42).putInt(0x45564157).putInt(0x20746d66)
                .putInt(16).putShort((short) 1).putShort((short) 1).putInt(8000).putInt(16000)
                .putShort((short) 2).putShort((short) 16).putInt(0x61746164).putInt(6)
                .putShort((short) 0).putShort((short) 1000).putShort((short) 2000);
        var source = temporary.newFile("source.wav");
        var pcm = temporary.newFile("decoded.pcm");
        Files.write(source.toPath(), wave.array());
        var result = StereoAudioDecoder.decode(source, pcm, () -> {}, value -> {});
        assertTrue(result.isMono());
        assertEquals(6, result.totalSamples());
        var data = ByteBuffer.wrap(Files.readAllBytes(pcm.toPath())).order(ByteOrder.LITTLE_ENDIAN);
        for (int value : new int[] {0, 500, 1000, 1500, 2000, 2000}) {
            assertEquals(value, data.getShort());
            assertEquals(value, data.getShort());
        }
    }

    @Test public void segmentReaderSeeksClampsAndWeightsDominantEar() throws Exception {
        var pcm = temporary.newFile("segment.pcm");
        ByteBuffer stereo = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN);
        for (int left : new int[] {3000, 8000, 8000}) stereo.putShort((short) left).putShort((short) 2000);
        Files.write(pcm.toPath(), stereo.array());
        for (String ear : new String[] {"left", "right", "mid"}) {
            var clip = new AsmrSegmenter.SpeechSegment(.0625, 1, 1, 1, 0, .5f, ear);
            byte[] mono = StereoAudioDecoder.readSegmentMono(pcm, 3, clip);
            assertEquals(4, mono.length);
            var data = ByteBuffer.wrap(mono).order(ByteOrder.LITTLE_ENDIAN);
            int expected = "left".equals(ear) ? 7100 : "right".equals(ear) ? 2900 : 5000;
            assertEquals(expected, data.getShort());
            assertEquals(expected, data.getShort());
        }
    }
}
