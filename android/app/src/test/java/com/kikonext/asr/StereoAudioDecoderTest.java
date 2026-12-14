package com.kikonext.asr;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;

import static org.junit.Assert.*;

public class StereoAudioDecoderTest {
    @Rule public final TemporaryFolder temporary = new TemporaryFolder();

    @Test public void paddedPartialFrameFallsBackBeforeAnyOutput() throws Exception {
        var file = temporary.newFile("odd.wav");
        Files.write(file.toPath(), LlamaAsrEngine.wave(new byte[5]));
        var sink = new ByteArrayOutputStream();
        var resampler = new StereoAudioDecoder.Resampler(sink);
        assertFalse(StereoAudioDecoder.decodeWave(file, resampler, () -> {}, ignored -> {}));
        resampler.finish();
        assertEquals(0, sink.size());
    }

    @Test public void buffersStereoFramesAndAttenuatesAboveNyquist() throws Exception {
        assertEquals(0.707, rms(16000, 1000), 0.002);
        for (int rate : new int[]{44100, 48000, 96000}) {
            assertEquals(0.707, rms(rate, 1000), 0.01);
            assertTrue(rms(rate, 12000) < 0.08);
        }
    }

    private static double rms(int rate, int hz) throws Exception {
        var sink = new ByteArrayOutputStream() {
            int calls;
            @Override public void write(int b) { fail("Unbuffered write"); }
            @Override public void write(byte[] b, int off, int len) {
                calls++;
                super.write(b, off, len);
            }
        };
        var resampler = new StereoAudioDecoder.Resampler(sink);
        resampler.configure(rate, 1);
        var input = ByteBuffer.allocate(2 * rate).order(ByteOrder.LITTLE_ENDIAN);
        for (int second = 0; second < 2; second++) {
            input.clear();
            for (int i = 0; i < rate; i++) input.putShort((short) (32767 * Math.sin(2 * Math.PI * hz * i / rate)));
            input.flip();
            resampler.accept(input, 1, 2, false);
        }
        resampler.finish();
        assertEquals(32000 * 4, sink.size());
        assertEquals(2, sink.calls);
        var out = ByteBuffer.wrap(sink.toByteArray()).order(ByteOrder.LITTLE_ENDIAN);
        double sum = 0;
        while (out.hasRemaining()) {
            short left = out.getShort();
            assertEquals(left, out.getShort());
            sum += (double) left * left;
        }
        return Math.sqrt(sum / 32000) / 32768;
    }
}
