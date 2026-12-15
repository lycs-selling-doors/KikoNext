# KikoNext

[简体中文](README.md) | English | [日本語](README_JA.md)

[![Platform](https://img.shields.io/badge/Platform-Android%20arm64--v8a-3DDC84?logo=android)](https://github.com/lycs-selling-doors/KikoNext/releases)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**KikoNext** (`v0.2.1`) is an Android-only (`arm64-v8a`) ASMR client forked from the upstream open-source project **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)**, combining an original flat "Acoustic Studio" UI redesign with on-device Japanese ASMR speech recognition and live streaming subtitle translation.

> **Upstream Attribution, License & Non-Commercial Notice**
> - This project is derived from **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** and is licensed under the **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)**. Huge thanks to the upstream author and all contributors.
> - This is a **non-commercial**, personal open-source project intended strictly for technical learning, research, and personal use. **It does not provide any audio content or paid services and is not intended for commercial use.** When connecting to third-party/self-hosted servers or external LLM APIs, please comply with local laws, service terms, and copyright regulations.

---

## Highlights

- **Acoustic Studio Flat UI & Player Enhancements**: 4-Tab layout (`Discover` / `Transcribe` / `Library` / `Settings`), first-run onboarding, dynamic cover color, fine loudness gain (`-12` to `+12 dB`), unified live/archive/local subtitles across Fullscreen Player, MiniPlayer, and Floating Lyrics, plus live lyric search while transcribing.
- **Persistent Local Subtitles Excluded from Cache**: Subtitle library files, live transcription archives, and locally saved online subtitles are stored persistently outside the app cache directory—never counted in cache size and never wiped by cache cleanup.
- **On-Device ASMR ASR & Live Translation**: 16 kHz anti-aliased stereo decoding + 50 Hz Stereo PCEN + bundled **AsmrTinyCrnn V3 R18** ONNX VAD; `llama.cpp b12470` (Snapdragon Hexagon `HTP0` offload + CPU fallback) and ONNX / `Transcribe 2 Nano` local bundle import; rolling 30 s window live subtitles with model reuse across windows, streaming DeepSeek proofreading & Chinese translation, reference script matching (UTF-8 / Shift_JIS / GBK), and VTT export.
- **Security & Compact APKs**: Android Keystore AES-256-GCM encryption for API keys, auth tokens, and cookies (with automatic migration from legacy plaintext); strict same-origin credential checks; stripped native libraries + R8 minification reducing the release APK from ~185 MiB to **~48.8 MiB**.

---

## Build Flavors (Android `arm64-v8a`)

| Flavor | Target Devices | Inference Runtime | Package ID |
| --- | --- | --- | --- |
| `snapdragon` | Qualcomm Snapdragon `arm64-v8a` devices | `llama.cpp b12470` Snapdragon runtime (Hexagon `HTP0` + CPU fallback) & `onnxruntime-android:1.29.0` | `com.kikonext.app` |
| `cpu` | Universal Android `arm64-v8a` devices | `llama.cpp b12470` CPU runtime & `onnxruntime-android:1.29.0` | `com.kikonext.app` |

---

## Build from Source

```powershell
.\Stage-PinnedRuntime.ps1 -Variant all
flutter pub get
flutter gen-l10n
cd android
.\gradlew.bat :app:verifyPinnedRuntime :app:verifyPinnedCpuRuntime :app:testSnapdragonDebugUnitTest :app:testCpuDebugUnitTest
cd ..
flutter build apk --release --flavor snapdragon --target-platform android-arm64
flutter build apk --release --flavor cpu --target-platform android-arm64
```

---

## Credits & License

- **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** — Upstream cross-platform doujin audio client (GPL-3.0)
- **AsmrSegmenter (`AsmrTinyCrnn V3 R18`)** — 50 Hz Stereo PCEN ASMR VAD model
- **[Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)** / **`Qwen3-ASR-0.6B-JA-Anime-Galgame`** — Japanese anime/galgame ASR model
- **[llama.cpp](https://github.com/ggml-org/llama.cpp)** (`b12470`) & **ONNX Runtime (`1.29.0`)**

Licensed under the **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)**. See [LICENSE](LICENSE) for full terms.
