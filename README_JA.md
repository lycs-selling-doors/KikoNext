# KikoNext

[简体中文](README.md) | [English](README_EN.md) | 日本語

[![Platform](https://img.shields.io/badge/Platform-Android%20arm64--v8a-3DDC84?logo=android)](https://github.com/lycs-selling-doors/KikoNext/releases)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**KikoNext** (`v0.2.1`) は、上流オープンソースプロジェクト **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** をベースに二次開発した Android (`arm64-v8a`) 向け ASMR クライアントです。フラットな「Acoustic Studio」UI に加え、端末内オフライン日本語 ASMR 音声文字起こしおよびリアルタイム同時翻訳（随听随译）を備えています。

> **上流プロジェクト・ライセンスおよび非商用に関する声明**
> - 本プロジェクトは **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** の派生作品であり、**[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** の下で公開されています。上流作者およびすべてのコントリビューターに深く感謝いたします。
> - 本プロジェクトは**非商用**の個人オープンソースプロジェクトであり、技術学習・研究および個人利用のみを目的としています。**音声コンテンツや有料サービスの提供は一切行わず、商用利用を意図していません。** 外部・セルフホストサーバーや外部 LLM API を利用する際は、現地の法令、利用規約および著作権規定を遵守してください。

---

## 主な特徴

- **「Acoustic Studio」UI とプレーヤー強化**：4 タブ構成、初回オンボーディング、ジャケット自動配色、精密ラウドネス調整（`-12`〜`+12 dB`）、全画面・ミニプレーヤー・フローティング字幕の統一同期、リアルタイム文字起こし中の字幕検索ジャンプに対応。
- **ローカル字幕をキャッシュ対象外に保護**：字幕ライブラリ、リアルタイム生成アーカイブ、ローカル保存済みオンライン字幕はいずれもキャッシュディレクトリ外に永続保存され、キャッシュ容量の集計やキャッシュ削除の影響を受けません。
- **端末内オフライン ASMR 音声認識＆同時翻訳**：16 kHz アンチエイリアスステレオデコード + 50 Hz Stereo PCEN + 内蔵 **AsmrTinyCrnn V3 R18** ONNX VAD、`llama.cpp b12470`（Snapdragon Hexagon `HTP0` + CPU フォールバック）および ONNX / `Transcribe 2 Nano` ローカルモデル導入に対応。30 秒ローリングウィンドウでの常駐モデル再利用、DeepSeek ストリーミング校正・翻訳、台本参照（UTF-8 / Shift_JIS / GBK 対応）、VTT エクスポートをサポート。
- **セキュリティ強化と APK 軽量化**：Android Keystore（AES-256-GCM）による API キー・認証トークン・Cookie の暗号化保存と自動移行、同一オリジン認証チェック、ネイティブデバッグシンボル除去＋R8 最適化により Release APK を約 185 MiB から **約 48.8 MiB** へ削減。

---

## ビルドフレーバー（Android `arm64-v8a`）

| フレーバー | 対象端末 | 推論ランタイム | パッケージ名 |
| --- | --- | --- | --- |
| `snapdragon` | Qualcomm Snapdragon `arm64-v8a` 端末 | `llama.cpp b12470` Snapdragon ランタイム（Hexagon `HTP0` + CPU）& `onnxruntime-android:1.29.0` | `com.kikonext.app` |
| `cpu` | 汎用 Android `arm64-v8a` 端末 | `llama.cpp b12470` CPU ランタイム & `onnxruntime-android:1.29.0` | `com.kikonext.app` |

---

## 謝辞とライセンス

- **[KikoFlu](https://github.com/pa-jesusf/KikoFlu)** — 上流クロスプラットフォーム同人音声クライアント（GPL-3.0）
- **AsmrSegmenter (`AsmrTinyCrnn V3 R18`)** — 50 Hz Stereo PCEN ASMR VAD モデル
- **[Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)** / **`Qwen3-ASR-0.6B-JA-Anime-Galgame`** — 日本語アニメ／ギャルゲー向け音声認識モデル
- **[llama.cpp](https://github.com/ggml-org/llama.cpp)** (`b12470`) & **ONNX Runtime (`1.29.0`)**

本プロジェクトは **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** に準拠しています。詳細は [LICENSE](LICENSE) をご参照ください。
