import ai.onnxruntime.*;
import java.io.*;
import java.nio.*;
import java.nio.file.*;
import java.util.*;

// Standalone Android command line driver. Requires the ONNX Runtime Android AAR.
public class Bench {
    static final OrtEnvironment env = OrtEnvironment.getEnvironment();
    static OrtSession mel, encoder, decoder;
    static boolean nano;
    static double ms(long start) { return (System.nanoTime() - start) * 1e-6; }
    static OnnxTensor f(float[] a, long... shape) throws Exception {
        return OnnxTensor.createTensor(env, FloatBuffer.wrap(a), shape);
    }
    static OnnxTensor l(long[] a, long... shape) throws Exception {
        return OnnxTensor.createTensor(env, LongBuffer.wrap(a), shape);
    }
    static OnnxTensor integer(int a, long... shape) throws Exception {
        return OnnxTensor.createTensor(env, IntBuffer.wrap(new int[]{a}), shape);
    }
    static OnnxTensor out(OrtSession.Result r, int i) { return (OnnxTensor)r.get(i); }
    static int argmax(FloatBuffer v, int start, int end) {
        int best = start;
        for (int i=start+1; i<end; i++) if(v.get(i)>v.get(best)) best=i;
        return best-start;
    }
    static OrtSession open(String name, int threads) throws Exception {
        try (OrtSession.SessionOptions opts = new OrtSession.SessionOptions()) {
            opts.setIntraOpNumThreads(threads);
            opts.setInterOpNumThreads(1);
            opts.addConfigEntry("session.intra_op.allow_spinning","0");
            return env.createSession(new File(name).getAbsolutePath(),opts);
        }
    }
    static void status() throws Exception {
        Map<String,Integer> counts = new TreeMap<>();
        for(File dir : new File("/proc/self/task").listFiles()) {
            try {
                String mask = "", nice = "";
                for(String s : Files.readAllLines(new File(dir,"status").toPath()))
                    if(s.startsWith("Cpus_allowed_list:")) mask=s.split(":")[1].trim();
                String stat=Files.readAllLines(new File(dir,"stat").toPath()).get(0);
                nice=stat.substring(stat.lastIndexOf(") ")+2).split(" ")[16];
                String key=mask+"@"+nice;
                counts.put(key,counts.getOrDefault(key,0)+1);
            } catch (IOException ignored) { /* ART may retire a worker during sampling. */ }
        }
        for(String s : Files.readAllLines(Paths.get("/proc/self/status")))
            if(s.startsWith("VmHWM:")) System.out.println("STAT "+s+" mask@nice="+counts);
    }
    static OrtSession.Result encode(OrtSession.Result features) throws Exception {
        OnnxTensor x = out(features,0), len = out(features,1);
        Map<String,OnnxTensor> m=new HashMap<>();
        if (!nano) {
            m.put("audio_signal",x);
            m.put("length",len);
            return encoder.run(m);
        }
        int n=(int)x.getInfo().getShape()[2];
        float[] values=new float[128*n];
        FloatBuffer src=x.getFloatBuffer();
        for(int k=0;k<128;k++) for(int t=0;t<n;t++) values[t*128+k]=src.get();
        long[] mask=new long[n];
        Arrays.fill(mask,0,(int)len.getLongBuffer().get(),1L);
        try(OnnxTensor a=f(values,1,n,128); OnnxTensor b=l(mask,1,n)) {
            m.put("input_features",a);
            m.put("attention_mask",b);
            return encoder.run(m);
        }
    }
    static List<Integer> cohere(OrtSession.Result enc) throws Exception {
        Map<String,OnnxTensor> m=new HashMap<>();
        m.put("encoder_mask",out(enc,0));
        m.put("cross_keys",out(enc,1));
        m.put("cross_values",out(enc,2));
        List<Integer> result=new ArrayList<>();
        // CohereAsrV2Processor prepends the word-start id to the chat prompt.
        long[] ids={13764,7,4,5,221,98};
        OrtSession.Result prev=null;
        try(OnnxTensor empty=f(new float[0],4,1,4,0,128)) {
            for(int i=0;i<506;i++) {
                m.put("past_keys",prev==null?empty:out(prev,1));
                m.put("past_values",prev==null?empty:out(prev,2));
                try(OnnxTensor input=l(ids,1,ids.length)) {
                    m.put("input_ids",input);
                    OrtSession.Result next=decoder.run(m);
                    if(prev!=null) prev.close();
                    prev=next;
                }
                int id=argmax(out(prev,0).getFloatBuffer(),0,16384);
                if(id==3) return result;
                result.add(id);
                ids=new long[]{id};
            }
            throw new IllegalStateException("generation limit");
        } finally { if(prev!=null) prev.close(); }
    }
    static List<Integer> parakeet(OrtSession.Result enc) throws Exception {
        Map<String,OnnxTensor> m=new HashMap<>();
        FloatBuffer data=out(enc,0).getFloatBuffer();
        int stride=(int)out(enc,0).getInfo().getShape()[2], n=(int)out(enc,1).getLongBuffer().get();
        int t=0, emitted=0, last=3072;
        float[] frame=new float[1024];
        List<Integer> result=new ArrayList<>();
        OrtSession.Result prev=null;
        try(OnnxTensor zero=f(new float[1280],2,1,640); OnnxTensor one=integer(1,1)) {
            m.put("target_length",one);
            while(t<n) {
                for(int i=0;i<1024;i++) frame[i]=data.get(i*stride+t);
                m.put("input_states_1",prev==null?zero:out(prev,2));
                m.put("input_states_2",prev==null?zero:out(prev,3));
                try(OnnxTensor ef=f(frame,1,1024,1); OnnxTensor target=integer(last,1,1)) {
                    m.put("encoder_outputs",ef);
                    m.put("targets",target);
                    OrtSession.Result r=decoder.run(m);
                    FloatBuffer logits=out(r,0).getFloatBuffer();
                    int id=argmax(logits,0,3073), step=argmax(logits,3073,3078);
                    if(id!=3072) {
                        if(prev!=null) prev.close();
                        prev=r;
                        result.add(last=id);
                        emitted++;
                    } else r.close();
                    if(step>0 || id==3072 || emitted==10) {
                        t+=Math.max(step,1);
                        emitted=0;
                    }
                }
            }
        } finally { if(prev!=null) prev.close(); }
        return result;
    }
    static void run(int index, boolean warm) throws Exception {
        byte[] bytes=Files.readAllBytes(Paths.get(index+".pcm"));
        int n=bytes.length/4;
        FloatBuffer pcm=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer();
        long start=System.nanoTime();
        try(OnnxTensor wav=OnnxTensor.createTensor(env,pcm,new long[]{1,n});
            OnnxTensor lens=l(new long[]{n},1)) {
            Map<String,OnnxTensor> args=new HashMap<>();
            args.put("waveforms",wav);
            args.put("waveforms_lens",lens);
            try(OrtSession.Result feat=mel.run(args)) {
                double a=ms(start);
                try(OrtSession.Result enc=encode(feat)) {
                    double b=ms(start);
                    List<Integer> tokens=nano?cohere(enc):parakeet(enc);
                    double c=ms(start);
                    System.out.printf(Locale.ROOT,"%s %d %.3f %.3f %.3f %.3f %s%n",
                        warm?"WARM":"RUN",index,a,b-a,c-b,c,tokens);
                }
            }
        }
    }
    public static void main(String[] args) throws Exception {
        nano=args[0].equals("nano");
        int threads=Integer.parseInt(args[1]), count=Integer.parseInt(args[2]);
        System.out.println("BEGIN "+args[0]+" threads="+threads+" ort="+env.getVersion());
        status();
        long start=System.nanoTime();
        try(OrtSession front=open(nano?"nemo128.onnx":"nemo80.onnx",1);
            OrtSession e=open(nano?"nano/encoder.onnx":"para/encoder-model.onnx",threads);
            OrtSession d=open(nano?"nano/decoder.onnx":"para/decoder_joint-model.onnx",threads)) {
            mel=front;
            encoder=e;
            decoder=d;
            System.out.println("LOAD "+ms(start));
            status();
            run(1,true);
            status();
            int gap=args.length==4?Integer.parseInt(args[3]):0;
            start=System.nanoTime();
            for(int j=0;j<count;j++) {
                if(j>0 && gap>0) Thread.sleep(gap);
                run(j,false);
                status();
            }
            System.out.println("WALL "+ms(start));
        }
        System.out.println("DONE");
    }
}
