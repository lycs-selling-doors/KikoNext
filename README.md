# KikoNext

**KikoNext** (`v0.1.0`) is an Android client built on top of [KikoFlu](https://github.com/pa-jesusf/KikoFlu), combining a flat dark/light UI redesign inspired by Kikoeta with an offline on-device ASMR Japanese subtitle transcription pipeline.

## Highlights

### 1. Flat Visual Redesign
- Unified flat surfaces (`elevation: 0`, `1px` crisp borders, `NoSplash.splashFactory`) via `KikoNextPalette` across dark (`#0B0E15` / `#131826`) and light (`#F2F5FB` / `#FFFFFF`) themes.
- Streamlined 3-tab shell (`首页` / `收藏` / `更多`) with compact KikoNext header bar, search/filter pills, flat masonry & list work cards with online/local subtitle badges, flat player stage with `-10s` / `+10s` quick skip and volume loudness boost, compact work detail 2×2 action grid, and a unified **更多** hub (`播放历史`, `歌单`, `黑名单`, `随心听`, `下载`, `歌词库`, `本地听写`, `设置`).

### 2. Local Offline ASMR Subtitle Transcription
Runs completely on-device on Android arm64 without external ASR servers:
1. **Stereo Decode & VAD Segmentation**: Decodes audio tracks (`wav`, `flac`, `mp3`, `m4a`, `ogg`, `aac`) to 16 kHz stereo PCM, computes 50 Hz Stereo PCEN features, and segments speech with the bundled **AsmrTinyCrnn V3 R18** (`asmr_tiny_crnn_v3_r18_final.onnx`, ONNX Runtime `1.29.0`).
2. **Whisper / Galgame ASR Inference**: Feeds segmented speech clips to `llama.cpp` (`b12470`, `libqwen_llama_server.so`) running **Qwen3-ASR-0.6B-JA-Anime-Galgame-Q8_0** (`mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF`, pinned HuggingFace revision `2efed6929be6178c8420452ee94ffaf8c139d334`).
3. **Foreground Queue & Watchdogs**: Supports queued background transcription (`LocalAsrService`), repetition guard, Real-Time Factor (RTF) watchdog (`foreground`, `balanced`, `full_speed` presets), self-test probes, idle model unload, and automatic saving + binding of generated `.lrc` / `.vtt` subtitles directly into KikoNext's subtitle library and active lyric view.

## Build Flavors (Android `arm64-v8a`)

| Flavor | Target Devices | Inference Runtime | Package ID |
| --- | --- | --- | --- |
| `snapdragon` | Qualcomm Snapdragon arm64 devices (Snapdragon 8xx / 8 Elite, etc.) | `llama.cpp b12470` Snapdragon runtime (Hexagon HTP0 + QNN + OpenCL + CPU fallback) & `onnxruntime-android-qnn:1.29.0` | `com.kikonext.app` |
| `cpu` | Universal Android `arm64-v8a` devices | `llama.cpp b12470` CPU-only runtime & `onnxruntime-android:1.29.0` | `com.kikonext.app` |

> **Note**: Both APKs bundle `asmr_tiny_crnn_v3_r18_final.onnx` inside APK assets. On first use, open **更多 → 本地听写 → 模型与引擎** to download or import the two pinned `Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF` (`Q8_0` + `mmproj-Q8_0`) files (~814 MiB total, SHA-256 verified automatically).

## Building from Source

### Prerequisites
- Flutter `>= 3.44.1` (tested with Flutter `3.50.1` / Dart `3.14.0`)
- JDK 17
- Android SDK `compileSdk 36` (`minSdk 33`, `targetSdk 36`)
- Pinned `llama.cpp b12470` Android runtimes staged via `Stage-PinnedRuntime.ps1`

### 1. Stage Pinned Native Runtimes
From the repository root on Windows PowerShell:

```powershell
.\Stage-PinnedRuntime.ps1 -Variant all
```

Checksums are verified against `Runtime-SHA256.txt` (`snapdragon`) and `Runtime-CPU-SHA256.txt` (`cpu`).

### 2. Run Verification & Build Release APKs

```powershell
flutter pub get
flutter gen-l10n
cd android
.\gradlew.bat :app:verifyPinnedRuntime :app:verifyPinnedCpuRuntime :app:testSnapdragonDebugUnitTest :app:testCpuDebugUnitTest
cd ..
flutter build apk --release --flavor snapdragon --target-platform android-arm64
flutter build apk --release --flavor cpu --target-platform android-arm64
```

## Credits & Upstream Projects
- **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** — Upstream Flutter Kikoeru client foundation
- **AsmrSegmenter (`AsmrTinyCrnn V3 R18`)** — 50 Hz Stereo PCEN ASMR speech segmentation model
- **[Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)** / **`Qwen3-ASR-0.6B-JA-Anime-Galgame`** (`jaykwok` / `mradermacher` GGUF quantization) — Japanese anime/galgame speech recognition model
- **[llama.cpp](https://github.com/ggml-org/llama.cpp)** (`b12470`) & **ONNX Runtime (`1.29.0`)** — On-device inference runtimes
