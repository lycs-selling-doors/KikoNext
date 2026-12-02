package com.kikonext.asr;

import android.content.res.AssetManager;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;

import java.nio.FloatBuffer;
import java.io.IOException;
import java.util.Map;

/**
 * Single-threaded CPU ONNX Runtime Mobile runner for asmr_tiny_crnn_v3_r18_final.onnx.
 */
final class V3CrnnVad implements AutoCloseable {
    static final String ASSET = "flutter_assets/assets/asr/asmr_tiny_crnn_v3_r18_final.onnx";
    static final String SHA256 = "620a53d79391c410d896f3598423725d3a63adc280e0f7b68d42c1eb36e69246";
    private static final int HIDDEN_SIZE = 2 * 1 * 96; // (2, B=1, 96)
    private static final long[] H_SHAPE = {2, 1, 96};

    private final OrtEnvironment env = OrtEnvironment.getEnvironment();
    private final OrtSession session;
    private float[] hState = null;

    static V3CrnnVad fromAssets(AssetManager assets) throws IOException, OrtException {
        try (var input = assets.open(ASSET)) {
            return new V3CrnnVad(input.readAllBytes());
        }
    }

    V3CrnnVad(byte[] modelBytes) throws OrtException {
        try (var options = new OrtSession.SessionOptions()) {
            options.setIntraOpNumThreads(1);
            options.setInterOpNumThreads(1);
            session = env.createSession(modelBytes, options);
        }
    }

    void resetState() {
        hState = null;
    }

    /**
     * Run streaming CRNN chunk.
     * @param featuresNCHW flat (1, 3, 64, T)
     * @param frames T
     * @return float[T][3] with [speech, nonverbal, sfx]
     */
    float[][] runChunk(float[] featuresNCHW, int frames) throws OrtException {
        long[] xShape = {1, 3, StereoPcenExtractor.N_MELS, frames};
        try (var xTensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(featuresNCHW), xShape);
             var hTensor = hState != null ? OnnxTensor.createTensor(env, FloatBuffer.wrap(hState), H_SHAPE) : null) {
            Map<String, OnnxTensor> inputs = (hTensor == null)
                    ? Map.of("x", xTensor)
                    : Map.of("x", xTensor, "h_in", hTensor);
            try (var result = session.run(inputs)) {
                FloatBuffer probsBuf = ((OnnxTensor) result.get("probs").orElseThrow()).getFloatBuffer();
                float[][] probs = new float[frames][3];
                for (int t = 0; t < frames; t++) {
                    probs[t][0] = probsBuf.get();
                    probs[t][1] = probsBuf.get();
                    probs[t][2] = probsBuf.get();
                }
                FloatBuffer hOutBuf = ((OnnxTensor) result.get("h_out").orElseThrow()).getFloatBuffer();
                if (hState == null) hState = new float[HIDDEN_SIZE];
                hOutBuf.get(hState);
                return probs;
            }
        }
    }

    @Override
    public void close() throws OrtException {
        session.close();
    }
}
