# KikoNext

简体中文 | [English](README_EN.md) | [日本語](README_JA.md)

[![Platform](https://img.shields.io/badge/Platform-Android%20arm64--v8a-3DDC84?logo=android)](https://github.com/lycs-selling-doors/KikoNext/releases)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**KikoNext** (`v0.2.0`) 是一款基于上游开源项目 **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** 二次开发的 Android (`arm64-v8a`) ASMR 客户端，融合极简扁平化「Acoustic Studio」界面、端侧离线日语 ASMR 语音听写与实时随听随译能力。

> **上游与非商用声明**
> - 本项目基于 **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** 开发并延续 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 开源协议，特此致谢上游作者与全部贡献者。
> - 本项目为**非商业性质**的开源个人项目，仅供技术学习、研究与个人自用，**不提供任何音频资源或付费服务，严禁用于任何商业用途**。使用本项目连接第三方/自建服务或调用外部大模型 API 时，请严格遵守当地法律法规、相关服务条款及内容版权规定。

---

## 核心特性

### 1. 极简「Acoustic Studio」扁平界面与播放器增强
- 统一折带图标与暗/亮两套低对比扁平主题，4-Tab 清晰导航（`发现` / `听写` / `片库` / `设置`），内置首次引导页与居中歌词舞台。
- 多维度作品筛选、双语标签筛选、NSFW 封面护盾、自建 Kikoeru-express 一键探测与站点切换。
- 封面自动取色、精细响度增益调节（`-12` 至 `+12 dB`）、悬浮字幕与 MiniPlayer 统一同步随译/存档/本地字幕、随译期实时歌词搜索跳转。
- 本地字幕（字幕库、随听随译本机归档及在线加载后保存的本地字幕）独立持久化存储，**不计入应用缓存且不受清缓存影响**。

### 2. 端侧离线 ASMR 语音听写 & 实时随听随译
- **立体声解码与专域 VAD**：16 kHz 立体声抗混叠解码 + 50 Hz Stereo PCEN + 内置 **AsmrTinyCrnn V3 R18** (`asmr_tiny_crnn_v3_r18_final.onnx`) 流式语音分段，支持导入自定义 ONNX VAD。
- **多引擎推理与静默后台**：支持 `llama.cpp b12470`（Snapdragon Hexagon `HTP0` NPU 卸载 + CPU 回退，默认推荐 `Qwen3-ASR-0.6B-JA-Anime-Galgame Q8_0`）及 ONNX / `Transcribe 2 Nano` 本地模型包导入；支持双小核静默后台模式与整部作品批量转写队列。
- **流式随听随译**：按 30 s 滚动窗口预载、跨窗复用常驻模型（零重复加载）；支持 DeepSeek 流式日文校对与简中翻译、可选思考强度与本地参考台本（UTF-8 / Shift_JIS / GBK 自动识别，假名归一化匹配），断网/限流自动指数退避重试，按曲目本地归档并支持导出 VTT。

### 3. 安全存储与安装包瘦身
- **Android Keystore 加密**：LLM API Key、站点 Token 与 Cookie 通过 Android Keystore AES-256-GCM 加密存储并自动从旧版明文迁移；严格执行同源凭据校验，禁止免费翻译失败时静默切至付费大模型。
- **极致体积优化**：Release 构建剥离原生 `.so` 调试符号、移除未使用 QNN 依赖并启用 R8 混淆与资源压缩，正式版 APK 体积由 ~185 MiB 缩减至 **~48.8 MiB**。

---

## 构建风味（Android `arm64-v8a`）

| 风味 | 适用设备 | 推理运行时 | 包名 |
| --- | --- | --- | --- |
| `snapdragon` | 高通骁龙 `arm64-v8a` 设备（骁龙 8 系 / 8 Elite 等） | `llama.cpp b12470` Snapdragon 运行时（Hexagon `HTP0` + CPU 回退）& `onnxruntime-android:1.29.0` | `com.kikonext.app` |
| `cpu` | 通用 Android `arm64-v8a` 设备 | `llama.cpp b12470` CPU 运行时 & `onnxruntime-android:1.29.0` | `com.kikonext.app` |

> 两个风味均内置 `asmr_tiny_crnn_v3_r18_final.onnx`（768 KiB）。首次使用可在引导页或 **听写 → 模型与引擎** 中下载/导入 `Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF`（`Q8_0` + `mmproj-Q8_0`，约 814 MiB，自动 SHA-256 校验）。

---

## 从源码构建

### 环境要求
- Flutter `>= 3.44.1`（实测 Flutter `3.50.1`）
- JDK 17
- Android SDK `compileSdk 36`（`minSdk 33`, `targetSdk 36`）及 NDK
- 通过 `Stage-PinnedRuntime.ps1` 准备固定版 `llama.cpp b12470` Android 运行时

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

## 致谢与开源协议

- **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** — 上游开源跨平台同人音声客户端（GPL-3.0）
- **AsmrSegmenter (`AsmrTinyCrnn V3 R18`)** — 50 Hz Stereo PCEN ASMR 语音分段模型
- **[Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)** / **`Qwen3-ASR-0.6B-JA-Anime-Galgame`** — 日语动漫/Galgame 语音识别模型
- **[llama.cpp](https://github.com/ggml-org/llama.cpp)** (`b12470`) & **ONNX Runtime (`1.29.0`)** — 端侧推理运行时

本项目以 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 协议开源，完整条款见 [LICENSE](LICENSE)。
