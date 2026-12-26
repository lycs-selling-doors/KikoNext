package com.kikonext.asr;

import android.content.res.AssetManager;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;

import java.nio.FloatBuffer;
import java.io.IOException;
import java.io.File;
import java.nio.file.Files;
import java.util.Set;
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
    private boolean hiddenRequired;
    private float[] hState = null;

    static V3CrnnVad fromAssets(AssetManager assets) throws IOException, OrtException {
        try (var input = assets.open(ASSET);
             var out = new java.io.ByteArrayOutputStream()) {
            byte[] buffer = new byte[16 * 1024];
            for (int n; (n = input.read(buffer)) != -1;) {
                out.write(buffer, 0, n);
            }
            return new V3CrnnVad(out.toByteArray());
        }
    }

    static V3CrnnVad fromFile(File file) throws IOException, OrtException {
        return validated(Files.readAllBytes(file.toPath()));
    }

    static void validateModelBytes(byte[] modelBytes) throws OrtException {
        try (var vad = validated(modelBytes)) {
            // The caller only needs validation, so release the session immediately.
        }
    }

    private static V3CrnnVad validated(byte[] modelBytes) throws OrtException {
        var vad = new V3CrnnVad(modelBytes);
        boolean valid = false;
        try {
            if (!vad.session.getInputNames().equals(Set.of("x", "h_in"))
                    || !vad.session.getOutputNames().containsAll(Set.of("probs", "h_out"))) {
                throw new IllegalArgumentException("Expected V3 CRNN VAD inputs and outputs");
            }
            int frames = 16;
            var features = new float[3 * StereoPcenExtractor.N_MELS * frames];
            try {
                vad.runChunk(features, frames);
            } catch (OrtException missingHidden) {
                vad.hiddenRequired = true;
                vad.runChunk(features, frames);
            }
            vad.runChunk(features, frames);
            vad.resetState();
            valid = true;
            return vad;
        } finally {
            if (!valid) vad.close();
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
        if (hState == null && hiddenRequired) hState = new float[HIDDEN_SIZE];
        try (var xTensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(featuresNCHW), xShape);
             var hTensor = hState != null ? OnnxTensor.createTensor(env, FloatBuffer.wrap(hState), H_SHAPE) : null) {
            Map<String, OnnxTensor> inputs = (hTensor == null)
                    ? Map.of("x", xTensor)
                    : Map.of("x", xTensor, "h_in", hTensor);
            try (var result = session.run(inputs)) {
                var probsTensor = (OnnxTensor) result.get("probs").orElseThrow();
                FloatBuffer probsBuf = probsTensor.getFloatBuffer();
                if (probsBuf == null || !java.util.Arrays.equals(probsTensor.getInfo().getShape(), new long[]{1, frames, 3})) {
                    throw new IllegalArgumentException("Unexpected VAD probabilities shape");
                }
                float[][] probs = new float[frames][3];
                for (int t = 0; t < frames; t++) {
                    probs[t][0] = probsBuf.get();
                    probs[t][1] = probsBuf.get();
                    probs[t][2] = probsBuf.get();
                }
                var hidden = (OnnxTensor) result.get("h_out").orElseThrow();
                FloatBuffer hOutBuf = hidden.getFloatBuffer();
                if (hOutBuf == null || !java.util.Arrays.equals(hidden.getInfo().getShape(), H_SHAPE)) {
                    throw new IllegalArgumentException("Unexpected VAD hidden state shape");
                }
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
