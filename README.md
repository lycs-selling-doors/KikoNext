# KikoNext

**KikoNext** (`v0.1.2`) is a strictly Android client built on top of [KikoFlu](https://github.com/pa-jesusf/KikoFlu), combining an original flat "Acoustic Studio" UI redesign with an offline on-device ASMR Japanese subtitle transcription pipeline.

## Highlights

### 1. Original "Acoustic Studio" Flat Redesign & Smart Controls
- Unified KikoNext folded sound ribbon app & adaptive launcher icon, brand mark (`KikoNextLogoMark`), and Matte Obsidian Charcoal (`#111113` / `#1B1B20`, Electric Violet `#7C6CF6` + Studio Teal `#2DD4BF`) / Warm Architectural Paper (`#F7F6F2` / `#FFFFFF`, Deep Indigo `#5B4CE2`) themes with `elevation: 0` and `1px` borders.
- Dedicated **4-Tab Studio Shell** (`发现` / `听写` / `片库` / `设置`) promoting local AI subtitle transcription to a first-class flagship tab alongside discovery, personal library, and studio settings.
- Fixed 2-row studio **发现** header (`全部 | 热门 | 推荐` + infinite scroll without pagination), server-first multi-dimensional **筛选** panel (age rating, subtitles / local subtitle library, duration, quick tags, sort direction), bilingual `/api/tags/` picker (include/exclude modes), quick **NSFW 封面屏蔽** shield toggle (with per-rating blur + tap-to-reveal preview), and **随心听** random pick.
- **Self-Hosted Kikoeru-express Support**: URL/subpath normalization, live endpoint probe (`auth: false` direct connect), host-isolated cache, and quick `SiteSwitcherSheet` in the discovery header.
- Crisp `封面 | 歌词` segmented **播放器** stage with **封面自动选色**, `AudioGainDialog` fine loudness control (`-12` to `+12 dB`), inline local ASR bar, and Eara-inspired **AI 字幕润色** supporting chunked / whole-track / whole-work (`[T<track>:<cue>]`) translation, configurable thinking effort (`auto` / `none` / `low` / `medium` / `high`), and `/models` fetching with `.raw` atomic backups.
- Dedicated `lycs-selling-doors/KikoNext` GitHub release update channel.

### 2. Local Offline ASMR Subtitle Transcription
Runs completely on-device on Android arm64 without external ASR servers:
1. **Stereo Decode & VAD Segmentation**: Decodes audio tracks (`wav`, `flac`, `mp3`, `m4a`, `ogg`, `aac`) to 16 kHz stereo PCM, computes 50 Hz Stereo PCEN features, and segments speech with the bundled **AsmrTinyCrnn V3 R18** (`asmr_tiny_crnn_v3_r18_final.onnx`, ONNX Runtime `1.29.0`) or user-imported custom ONNX VAD.
2. **Whole-Work Batch Transcription & Multi-Model Runtimes**: Recursive online/offline work audio collector (`WholeWorkAsrSheet`) with queue pause/resume/cancel controls; supports `llama.cpp` server (`b12470`, GGUF+mmproj including unpinned custom models) and `OnnxAsrEngine` (CTC/SenseVoice).
3. **CPU Affinity, Silent Background & Expert Controls**: Supports `foreground`, `balanced`, `full_speed`, and `silent_background` (dual little-core `/system/bin/taskset` + `nice=10` + silent notification, preserving Hexagon `HTP0` offload on Snapdragon), plus secondary expert tuning (`⋮ -> 推理高级设置`), RTF watchdog, and automatic `.lrc` / `.vtt` registration.

## Build Flavors (Android `arm64-v8a`)

| Flavor | Target Devices | Inference Runtime | Package ID |
| --- | --- | --- | --- |
| `snapdragon` | Qualcomm Snapdragon arm64 devices (Snapdragon 8xx / 8 Elite, etc.) | `llama.cpp b12470` Snapdragon runtime (Hexagon HTP0 + QNN + OpenCL + CPU fallback) & `onnxruntime-android-qnn:1.29.0` | `com.kikonext.app` |
| `cpu` | Universal Android `arm64-v8a` devices | `llama.cpp b12470` CPU-only runtime & `onnxruntime-android:1.29.0` | `com.kikonext.app` |

> **Note**: Both APKs bundle `asmr_tiny_crnn_v3_r18_final.onnx` inside APK assets. On first use, open **听写 → 模型与引擎** to download or import the two pinned `Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF` (`Q8_0` + `mmproj-Q8_0`) files (~814 MiB total, SHA-256 verified automatically).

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
