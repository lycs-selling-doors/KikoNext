# KikoNext · Android 日语音声播放器

简体中文 | [English](README_EN.md) | [日本語](README_JA.md)

**听漏了一句耳语？用手机离线生成日语字幕，点一下就能回听。**

[下载 APK](https://github.com/lycs-selling-doors/KikoNext/releases) · [随听随译说明](scripts/live_translation.md#播放器) · [Android 真机测速](scripts/asr_compare/Nano-SM8850.zh.md) · [从源码构建](#从源码构建)

KikoNext（v0.2.2）是基于 [KikoFlu](https://github.com/pa-jesusf/KikoFlu) 开发的开源 ASMR 播放器。你可以直接播放带字幕的作品，也可以让手机为没有字幕的日语音轨生成时间轴。**本地日语听写无需 API 密钥**。想看中文时，可另行开启联网翻译。

> 本项目仅供个人学习、研究与非商业使用，不提供音频资源。请使用有权访问的内容，遵守所连接站点及模型的使用条款。

## 下载哪个版本？

[前往 GitHub Releases](https://github.com/lycs-selling-doors/KikoNext/releases) 选择适合手机的 APK。两个版本均面向 Android arm64-v8a，均可使用 Nano 离线听写。

| 版本 | 最低系统 | 适用情况 |
| --- | --- | --- |
| `cpu` | Android 10 / API 29 | 通用 ARM64 设备，不确定时选这个版本 |
| `snapdragon` | Android 13 / API 33 | 兼容的骁龙设备，使用 llama.cpp 模型时可尝试 Hexagon 加速，支持 CPU 回退 |

两个版本共用包名 `com.kikonext.app`。应用内置语音检测模型，听写模型按需下载。只想播放或阅读已有字幕，可以跳过模型安装。

## 从一句耳语开始

1. **选一条音轨。** 在「发现」按时长、标签或字幕筛选作品。进入作品详情，展开音频目录，点曲目旁的播放键。
2. **生成日语字幕。** 打开播放器的「字幕」页，点「本地 AI 听写字幕」。首次使用先下载或导入模型，推荐 Nano W8，约 623 MiB。安装后回到音轨发起听写。
3. **找到想再听的那句。** 在字幕里搜索关键词，跳转回对应位置。想记住某个片段，也可以在作品页添加本机私密笔记和时间戳。

整部作品可以加入听写队列。随听随译的结果可在本机归档并导出 VTT。本地字幕独立保存，清理应用缓存时会保留。

> **哪些步骤需要联网？** 浏览在线站点、串流和下载模型需要网络。音频和模型已在本机时，日语识别可离线完成。开启 DeepSeek 等在线翻译后，相关台词文本会发送给所选服务，可能按量计费。

## 为什么要为 ASMR 单独做语音检测？

一句很轻的「おやすみ」可能只出现在左耳，紧接着的翻书声却比人声更响。KikoNext 把这个问题分成两步处理。

### 先找出台词出现的时间

内置的 [ASMR Segmenter V3 R18](https://huggingface.co/lycs-selling-doors/asmr-segmenter) 只有 **768 KiB**。它每 20 毫秒分析一次左右声道的特征，分别估计台词、非语言人声和音效出现的可能性，再把选出的片段交给听写模型。

在模型作者公开的全年龄 ASMR 盲测中，测试集包含 15 条未见音轨，共 2.90 小时。

| 语音活动检测（VAD） | 耳语召回率 ↑ | 语音片段召回率 ↑ | 活跃非语音误报率 ↓ |
| --- | ---: | ---: | ---: |
| Silero VAD | 67.80% | 89.54% | **3.09%** |
| KikoNext 内置 V3 R18 | **91.68%** | **96.60%** | 7.41% |

在这组盲测中，V3 R18 的耳语召回率比 Silero 高 23.88 个百分点，活跃非语音误报率也高 4.32 个百分点。[查看测试方法与其他场景](https://huggingface.co/lycs-selling-doors/asmr-segmenter)

### 再把日语写成字幕

推荐的 [Transcribe 2 Nano 日语 Galgame / ASMR 微调版](https://huggingface.co/lycs-selling-doors/cohere-transcribe-2.0-nano-ja-galgame-asmr) 基于约 4.6 亿参数的 Cohere 模型。下面是模型作者在 5 部作品、22 条双耳音轨、共 5.01 小时音频上的识别结果，使用相同的语音切分和文本归一化流程。

| 语音识别（ASR） | 模型大小 | 日语字符错误率 CER ↓ |
| --- | ---: | ---: |
| 原版 Transcribe 2 Nano | 895 MiB | 13.03% |
| 微调版 BF16 | 895 MiB | 10.82% |
| **微调版 W8 · 推荐** | **623 MiB** | **10.87%** |
| 微调版 W4 · 节省空间 | 432 MiB | 10.94% |

W8 比微调版 BF16 小约 30%，字符错误率只增加 0.05 个百分点。空间有限时，可在「听写 → 模型与引擎 → 更多模型与自定义导入」选择 W4。[查看完整对照与评分方法](https://huggingface.co/lycs-selling-doors/cohere-transcribe-2.0-nano-ja-galgame-asmr)

### 手机上有多快？

在 Redmi K100 Pro（高通骁龙 8 Elite Gen 5 / SM8850）上，Nano W8 使用 CPU 四线程均衡模式，识别 21 段共 93.60 秒的音频平均用时 **4.98 秒**。这是模型加载完成后的分段识别耗时，不含模型加载、媒体解码、VAD、网络或翻译。不同设备和音轨的实际耗时会有差异。[测试配置](scripts/asr_compare/Nano-SM8850.zh.md) · [原始数据](scripts/asr_compare/nano-sm8850.csv)

## 日常收听

- **播放** · 封面自动取色、倍速、定时、响度增益、迷你播放器和桌面悬浮字幕。
- **回听** · 本机历史记录、剧情时间轴、私密笔记和时间戳。
- **片库** · 支持自建 Kikoeru-express、站点探测、标签排除和敏感封面遮挡。
- **进阶听写** · 可选 Qwen3-ASR、导入自定义 ONNX VAD，或提供本地参考台本辅助校对。
- **凭据保护** · 通过 Android Keystore 管理加密密钥，加密保存 API 密钥、站点令牌和 Cookie。免费翻译失败时不会自动切换到付费大模型。

## 从源码构建

### 环境要求
- Flutter `>= 3.44.1`（实测 Flutter `3.50.1`）
- JDK 17
- Android SDK `compileSdk 36`（`targetSdk 36`，最低版本见上表）及 NDK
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
- **[ASMR Segmenter](https://huggingface.co/lycs-selling-doors/asmr-segmenter) (`AsmrTinyCrnn V3 R18`)** — 50 Hz Stereo PCEN ASMR 语音分段模型
- **[Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano)** / **[日语 Galgame 与 ASMR 微调版](https://huggingface.co/lycs-selling-doors/cohere-transcribe-2.0-nano-ja-galgame-asmr)** — 默认推荐的离线听写模型
- **[Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)** / **`Qwen3-ASR-0.6B-JA-Anime-Galgame`** — 日语动漫/Galgame 语音识别模型
- **[llama.cpp](https://github.com/ggml-org/llama.cpp)** (`b12470`) & **ONNX Runtime (`1.29.0`)** — 端侧推理运行时

KikoNext 源代码以 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 协议开源，完整条款见 [LICENSE](LICENSE)。

内置的 ASMR Segmenter 权重及推荐的 Nano 微调权重均有非商业使用限制，具体条款见上方各模型卡。
