package com.kikonext.asr;

import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;

import org.junit.Test;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

import static com.meteor.kikoeruflutter.AudioHapticsBridgeKt.*;
import static org.junit.Assert.*;

public class AudioHapticsBridgeTest {
    @Test public void widePcmPreservesSignAndAdvancesOneSample() {
        var data = ByteBuffer.allocate(11).order(ByteOrder.LITTLE_ENDIAN);
        data.putShort((short) 0).put((byte) 0xc0).putInt(0x40000000).putFloat(-0.25f);
        data.flip();
        assertEquals(3, pcmWidth(AudioFormat.ENCODING_PCM_24BIT_PACKED));
        assertEquals(-0.5, pcmSample(data, AudioFormat.ENCODING_PCM_24BIT_PACKED), 0);
        assertEquals(4, pcmWidth(AudioFormat.ENCODING_PCM_32BIT));
        assertEquals(0.5, pcmSample(data, AudioFormat.ENCODING_PCM_32BIT), 0);
        assertEquals(-0.25, pcmSample(data, AudioFormat.ENCODING_PCM_FLOAT), 0);
        assertFalse(data.hasRemaining());
    }

    @Test public void partialFrameDoesNotSignalEosOrCodecConfig() {
        assertEquals(MediaCodec.BUFFER_FLAG_PARTIAL_FRAME, codecFlags(MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME));
        assertEquals(MediaCodec.BUFFER_FLAG_KEY_FRAME, codecFlags(MediaExtractor.SAMPLE_FLAG_SYNC));
        assertThrows(IllegalArgumentException.class, () -> codecFlags(MediaExtractor.SAMPLE_FLAG_ENCRYPTED));
    }
}
