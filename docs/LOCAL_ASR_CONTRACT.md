# KikoNext Local ASR Platform Channel Contract

This document defines the exact MethodChannel / EventChannel contract between the Flutter frontend (`lib/src/services/local_asr_service.dart`) and the Android native backend (`android/app/src/main/java/com/kikonext/asr/...` + `LocalAsrPlugin.kt`).

## 1. Channels

- **MethodChannel**: `com.kikonext.app/local_asr`
- **EventChannel**: `com.kikonext.app/local_asr_events`

All method arguments and return payloads are JSON-compatible maps/primitives (`String`, `int`, `double`, `bool`, `List`, `Map<String, Object?>`, or `null`).

## 2. Flavor & Build Identity

Two Android product flavors exist under `flavorDimensions += "runtime"`:

| Flavor | `BuildConfig.CPU_ONLY` | `versionNameSuffix` | Native ASR Runtime | ONNX Runtime |
| --- | --- | --- | --- | --- |
| `snapdragon` | `false` | `""` | `llama.cpp b12470` Snapdragon arm64 (CPU + Hexagon `HTP0`) | `onnxruntime-android-qnn:1.29.0` |
| `cpu` | `true` | `"-cpu"` | `llama.cpp b12470` generic ARM64 CPU | `onnxruntime-android:1.29.0` |

Both flavors bundle `assets/asr/asmr_tiny_crnn_v3_r18_final.onnx` through Flutter assets (768 KiB, SHA-256 `620a53d79391c410d896f3598423725d3a63adc280e0f7b68d42c1eb36e69246`) and run `V3CrnnVad` on 1-thread CPU ONNX Runtime.

## 3. Pinned ASR Model Catalog

- **Model ID**: `qwen3-asr-0.6b-ja-anime-galgame-q8_0`
- **Display Name**: `Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)`
- **Upstream Hugging Face Repo**: `mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF` (revision `2efed6929be6178c8420452ee94ffaf8c139d334`)
- **Required Files**:
  1. `Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf`
     - Size: `639444224` bytes
     - SHA-256: `ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd`
  2. `Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf`
     - Size: `214393344` bytes
     - SHA-256: `5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74`

## 4. MethodChannel Methods

### 4.1 `getRuntimeInfo`
Arguments: none.
Returns `Map<String, Object?>`:
```json
{
  "flavor": "snapdragon",
  "cpuOnly": false,
  "runtimeLabel": "llama.cpp b12470 · Snapdragon arm64",
  "vadModelReady": true,
  "vadModelSha256": "620a53d79391c410d896f3598423725d3a63adc280e0f7b68d42c1eb36e69246",
  "supportedBackends": ["auto", "HTP0", "CPU"],
  "activeBackend": "HTP0",
  "activeModelId": "qwen3-asr-0.6b-ja-anime-galgame-q8_0",
  "modelLoaded": false,
  "htpVerified": false,
  "htpProbeMessage": "..."
}
```
On `cpu` flavor, `supportedBackends` is `["CPU"]`, `cpuOnly` is `true`, and `flavor` is `"cpu"`.

### 4.2 `getModelStatus`
Arguments: none.
Returns `Map<String, Object?>`:
```json
{
  "modelId": "qwen3-asr-0.6b-ja-anime-galgame-q8_0",
  "displayName": "Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)",
  "installed": false,
  "downloading": false,
  "downloadProgress": 0.0,
  "downloadedBytes": 0,
  "totalBytes": 853837568,
  "currentFile": null,
  "error": null,
  "mainFile": {
    "name": "Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf",
    "size": 639444224,
    "sha256": "ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd",
    "installed": false
  },
  "mmprojFile": {
    "name": "Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf",
    "size": 214393344,
    "sha256": "5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74",
    "installed": false
  },
  "mirrorMode": "huggingface",
  "customBaseUrl": null
}
```

### 4.3 `startModelDownload`
Arguments: `{ "mirrorMode": "huggingface" | "hf_mirror" | "custom", "customBaseUrl": String? }`
- `huggingface`: `https://huggingface.co/mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF/resolve/2efed6929be6178c8420452ee94ffaf8c139d334/`
- `hf_mirror`: `https://hf-mirror.com/mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF/resolve/2efed6929be6178c8420452ee94ffaf8c139d334/`
- `custom`: base URL supplied by user (normalized with trailing `/`).
Returns: updated `getModelStatus()` map immediately while download runs asynchronously and emits `download_update` events.

### 4.4 `cancelModelDownload`
Arguments: none. Returns `bool` (`true`).

### 4.5 `importModelFile`
Arguments: `{ "kind": "main" | "mmproj" }`
Opens Android SAF `ACTION_OPEN_DOCUMENT`, copies the selected file to `.part`, verifies SHA-256 against the pinned checksum for `kind`, atomically moves into place, and returns the updated `getModelStatus()` map. Throws `INVALID_FILE` / `CHECKSUM_MISMATCH` / `CANCELLED` on failure or user cancellation.

### 4.6 `deleteModel`
Arguments: none. Unloads active `llama-server`, deletes both GGUF files and any `.part` files, returns updated `getModelStatus()` map.

### 4.7 `getSettings` / `updateSettings`
`updateSettings` accepts partial or full map and returns the normalized settings map:
```json
{
  "backendMode": "auto",
  "performancePreset": "balanced",
  "rtfWatchdogEnabled": true,
  "rtfManualLimit": null,
  "autoSaveToSubtitleLibrary": true,
  "idleUnloadMinutes": 5,
  "mirrorMode": "huggingface",
  "customBaseUrl": null
}
```
Preset definitions (matching `qwen-asr-android` + `AsmrLongProbe`):
- `foreground`: `-t 4 --threads-batch 4 -b 512 --ubatch-size 256`, `nice +1`, 300 ms inter-clip gap
- `balanced` (default): `-t 4 --threads-batch 4 -b 512 --ubatch-size 256`, `nice +1`, 0 ms gap
- `full_speed`: `-t 6 --threads-batch 6 -b 512 --ubatch-size 512`, `nice 0`, 0 ms gap
All presets pass `--cache-ram 0 --no-mmproj-offload -c 2048 -n 256 --parallel 1`.

### 4.8 `runHardwareSelfTest`
Arguments: none.
Loads `llama-server` with the installed model using the selected backend (`CPU` on `cpu` flavor; `HTP0` or fallback `CPU` on `snapdragon` when `auto`), runs a short 2 s silent/tone WAV health inference, inspects `llama-server` log for `offloaded X/Y layers` (`HTP0`), caches `htpVerified`, and returns:
```json
{
  "ok": true,
  "backend": "HTP0",
  "offloadedLayers": 29,
  "totalLayers": 29,
  "loadMs": 2480,
  "message": "HTP0 verified: offloaded 29/29 layers"
}
```

### 4.9 `enqueueTranscription`
Arguments:
```json
{
  "jobId": "string",
  "workId": "RJ123456",
  "trackId": "string",
  "trackTitle": "01.track.wav",
  "sourceType": "file",
  "sourcePathOrUrl": "/path/or/https://...",
  "headers": { "Authorization": "..." },
  "outputDir": "/path/to/subtitle/dir",
  "outputBaseName": "01.track"
}
```
Starts `LocalAsrService` as a foreground service (`dataSync`), queues the job, and returns the created job map.

### 4.10 `pauseJob`, `resumeJob`, `cancelJob`, `getJobs`, `clearFinishedJobs`
- `pauseJob({ "jobId": String })` -> `bool`
- `resumeJob({ "jobId": String })` -> `bool`
- `cancelJob({ "jobId": String })` -> `bool`
- `getJobs()` -> `List<Map<String, Object?>>`
- `clearFinishedJobs()` -> `List<Map<String, Object?>>` (removes finished/failed/cancelled history entries and returns remaining jobs)

Job object schema:
```json
{
  "jobId": "string",
  "workId": "RJ123456",
  "trackId": "string",
  "trackTitle": "01.track.wav",
  "stage": "transcribing",
  "progress": 0.45,
  "completedClips": 9,
  "totalClips": 20,
  "latestRtf": 0.27,
  "avgRtf": 0.26,
  "backend": "HTP0",
  "lrcPath": "/.../01.track.lrc",
  "vttPath": "/.../01.track.vtt",
  "error": null,
  "createdAtMs": 1764612000000,
  "updatedAtMs": 1764612050000
}
```
Valid `stage` values: `queued`, `downloading_audio`, `decoding_stereo`, `vad_segmenting`, `loading_model`, `transcribing`, `recovering`, `writing_subtitles`, `completed`, `paused`, `failed`, `cancelled`.

### 4.11 `unloadRuntime`
Arguments: none. Terminates active `llama-server` process cleanly. Returns `bool`.

### 4.12 `getLogs` / `clearLogs`
- `getLogs({ "limit": 200 })` -> `List<Map<String, Object?>>` where each item has `{ "timestampMs": int, "level": "INFO"|"WARN"|"ERROR", "component": String, "message": String }`.
- `clearLogs()` -> `bool`.

## 5. EventChannel Events (`com.kikonext.app/local_asr_events`)

Every emitted event is a `Map<String, Object?>` with `"type"`:
- `"job_update"`: `{ "type": "job_update", "job": <Job object> }`
- `"segment_emitted"`: `{ "type": "segment_emitted", "jobId": String, "trackId": String, "startMs": double, "endMs": double, "text": String, "channel": "left"|"right"|"mid", "rtf": double }`
- `"download_update"`: `{ "type": "download_update", "status": <getModelStatus() map> }`
- `"runtime_update"`: `{ "type": "runtime_update", "runtime": <getRuntimeInfo() map> }`
- `"log_line"`: `{ "type": "log_line", "entry": <LogEntry map> }`
