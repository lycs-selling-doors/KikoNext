# Android CPU speech benchmark

This directory runs two FP32 ONNX models on an SM8850 Android device using the shell account, without installing an app. It is independent of the production player.

- Parakeet JA 0.6B uses the OpenVoiceOS TDT export, NeMo 80-bin features, a joint decoder and recurrent state.
- Cohere Transcribe 2.0 Nano uses the Galgame step-00001000 export, 128-bin NeMo features, a Japanese verbatim prompt, and a decoder with self and cross attention caches. The NeMo frontend does not reproduce the optional PyTorch dither.

The runner needs PowerShell 7.3+, JDK 17, Android SDK 36 with platform tools on PATH and ANDROID_HOME configured, and Python with numpy, soundfile and tokenizers. Use the CPU Android ONNX Runtime 1.29.0 AAR. Supply the data directory containing asr_eval_clips, asr_model_eval and cohere_transcribe2_eval. The checkpoint's verification.json selects 19 unique clips. The TDT export requires both .onnx_data files. The preprocessors directory is onnx_asr/preprocessors/data.

Run from the KikoNext directory with paths to the local dependencies. Select the authorized serial first.

~~~powershell
adb devices -l
./scripts/asr_compare/run.ps1 -Serial $serial -Processed $processed -Parakeet $parakeet -Preprocessors $preprocessors -OrtAar $aar -Python $python -Repeat 2
~~~

About 4.1 GiB of temporary device storage is needed. Each invocation uses its own directory under /data/local/tmp. The runner removes its files on exit, including PCM samples, and keeps the logs and summary.json on the workstation. Raw logs include recoverable token IDs. Keep them private.

The device computes features, encoder outputs, and greedy token generation. The host maps IDs to text only for validation. Each case starts a separate process, loads the model, warms once with clip 1, and runs the batch. The four modes are bal (4 workers, nice 1), two (2 workers, nice 10), pin (2 workers, nice 10, CPU 0–1) and gap (pin with 250 ms between clips). Counts refer to the intra-op setting per inference session, including its calling thread. The frontend uses one thread. Inter-op threads are set to one and intra-op spinning is off.

Use elapsed_s for the sum of measured feature extraction and inference times, and wall_s for time including PCM reads, diagnostics, and configured pauses. Both exclude model loading and warm-up. VmHWM is the process high-water RSS. Battery readings are not power measurements. The mask checks cover the allowed CPUs of every visible thread at each sampling point. They do not indicate actual per-core utilization.
