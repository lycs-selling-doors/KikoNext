package com.kikonext.asr;

import ai.onnxruntime.*;
import java.io.*;
import java.nio.*;
import java.nio.file.Files;
import java.util.*;

// Galgame / ASMR W8, W4 and compatible local bundles. Each recognition has its own decoder KV cache.
final class NanoTranscriber implements AutoCloseable {
    private final OrtSession mel, encoder, decoder;
    private final List<String> tokens;

    NanoTranscriber(AsrModelManager.ModelFiles files, int threads) throws IOException, OrtException {
        tokens = Files.readAllLines(files.tokens().toPath());
        if (tokens.size() != 16384) throw new IOException("Invalid Nano vocabulary");
        mel = open(files.cmvn().getAbsolutePath(), 1);
        try {
            encoder = open(files.main().getAbsolutePath(), threads);
            try { decoder = open(files.mmproj().getAbsolutePath(), threads); }
            catch (Throwable failure) { encoder.close(); throw failure; }
        } catch (Throwable failure) { mel.close(); throw failure; }
    }

    @Override public void close() throws OrtException {
        try (mel; encoder; decoder) {}
    }

    String recognize(byte[] pcm, Runnable check) throws OrtException, IOException {
        int n = pcm.length / 2;
        var data = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer();
        float[] wave = new float[n];
        for (int i = 0; i < n; i++) wave[i] = data.get() / 32768f;
        check.run();
        try (var wav = f(wave, 1, n); var lens = l(new long[]{n}, 1);
             var features = mel.run(Map.of("waveforms", wav, "waveforms_lens", lens));
             var encoded = encode(features)) {
            return decode(cohere(encoded, check), tokens);
        }
    }

    static String decode(List<Integer> ids, List<String> tokens) {
        var text = new StringBuilder();
        var bytes = new ByteArrayOutputStream();
        for (int id : ids) {
            String piece = tokens.get(id);
            if (piece.matches("<0x[0-9A-Fa-f]{2}>")) {
                bytes.write(Integer.parseInt(piece.substring(3,5), 16));
                continue;
            }
            if (bytes.size() != 0) {
                text.append(new String(bytes.toByteArray(), java.nio.charset.StandardCharsets.UTF_8));
                bytes.reset();
            }
            text.append(piece);
        }
        if (bytes.size() != 0) text.append(new String(bytes.toByteArray(), java.nio.charset.StandardCharsets.UTF_8));
        String decoded = text.toString().replace('▁', ' ').strip();
        return decoded.codePoints().anyMatch(Character::isLetterOrDigit) ? decoded : "";
    }

    static OnnxTensor f(float[] a, long... shape) throws OrtException {
        return OnnxTensor.createTensor(OrtEnvironment.getEnvironment(), FloatBuffer.wrap(a), shape);
    }
    static OnnxTensor l(long[] a, long... shape) throws OrtException {
        return OnnxTensor.createTensor(OrtEnvironment.getEnvironment(), LongBuffer.wrap(a), shape);
    }
    static OnnxTensor out(OrtSession.Result r, int i) { return (OnnxTensor)r.get(i); }
    static int argmax(FloatBuffer logits, int vocabulary) throws IOException {
        if (logits == null || vocabulary <= 0 || logits.remaining() != vocabulary) {
            throw new IOException("Invalid Nano logits buffer");
        }
        int best = -1;
        float score = Float.NEGATIVE_INFINITY;
        for (int i = 0; i < vocabulary; i++) {
            float value = logits.get(logits.position() + i);
            if (value > score) {
                score = value;
                best = i;
            }
        }
        if (best < 0 || best >= vocabulary) throw new IOException("Invalid Nano token ID");
        return best;
    }

    static int validLength(long length, int frames) {
        return (int) Math.max(0L, Math.min(length, frames));
    }

    static final class Generation {
        final List<Integer> ids = new ArrayList<>();
        // One character per vocabulary ID keeps loop boundaries aligned with byte tokens.
        private final StringBuilder sequence = new StringBuilder();

        boolean append(int id) {
            if (id == 3) return false;
            ids.add(id);
            sequence.append((char) id);
            var loop = RepetitionMonitor.check(sequence.toString());
            if (loop.triggered()) {
                int prefix = ids.size() - loop.unit().length() * loop.repeats();
                ids.subList(prefix, ids.size()).clear();
                return false;
            }
            return ids.size() < 506;
        }
    }
    static OrtSession open(String name, int threads) throws OrtException {
        try (OrtSession.SessionOptions opts = new OrtSession.SessionOptions()) {
            opts.setIntraOpNumThreads(threads);
            opts.setInterOpNumThreads(1);
            opts.addConfigEntry("session.intra_op.allow_spinning","0");
            return OrtEnvironment.getEnvironment().createSession(new File(name).getAbsolutePath(),opts);
        }
    }
    private OrtSession.Result encode(OrtSession.Result features) throws OrtException {
        OnnxTensor x = out(features,0), len = out(features,1);
        Map<String,OnnxTensor> m=new HashMap<>();
        int n=(int)x.getInfo().getShape()[2];
        float[] values=new float[128*n];
        FloatBuffer src=x.getFloatBuffer();
        for(int k=0;k<128;k++) for(int t=0;t<n;t++) values[t*128+k]=src.get();
        long[] mask=new long[n];
        Arrays.fill(mask,0,validLength(len.getLongBuffer().get(), n),1L);
        try(OnnxTensor a=f(values,1,n,128); OnnxTensor b=l(mask,1,n)) {
            m.put("input_features",a);
            m.put("attention_mask",b);
            return encoder.run(m);
        }
    }
    private List<Integer> cohere(OrtSession.Result enc, Runnable check) throws OrtException, IOException {
        Map<String,OnnxTensor> m=new HashMap<>();
        m.put("encoder_mask",out(enc,0));
        m.put("cross_keys",out(enc,1));
        m.put("cross_values",out(enc,2));
        Generation result = new Generation();
        // CohereAsrV2Processor prepends the word-start id to the chat prompt.
        long[] ids={13764,7,4,5,221,98};
        OrtSession.Result prev=null;
        try(OnnxTensor empty=f(new float[0],4,1,4,0,128)) {
            while (true) {
                check.run();
                m.put("past_keys",prev==null?empty:out(prev,1));
                m.put("past_values",prev==null?empty:out(prev,2));
                try(OnnxTensor input=l(ids,1,ids.length)) {
                    m.put("input_ids",input);
                    OrtSession.Result next=decoder.run(m);
                    if(prev!=null) prev.close();
                    prev=next;
                }
                int id = argmax(out(prev, 0).getFloatBuffer(), tokens.size());
                if (!result.append(id)) return result.ids;
                ids=new long[]{id};
            }
        } finally { if(prev!=null) prev.close(); }
    }
}
