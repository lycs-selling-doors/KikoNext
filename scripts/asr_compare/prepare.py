"""Prepare a fixed evaluation batch without sending any text or metadata to the phone."""
import json
import sys
from pathlib import Path

import soundfile as sf

processed = Path(sys.argv[1])
base = processed / 'cohere_transcribe2_eval/nano_galgame_onnx/step-00001000'
verification = json.loads((base / 'verification.json').read_text(encoding='utf8'))
ids = list(dict.fromkeys(row['clip'] for row in verification['clips']))
clips = []
for i, key in enumerate(ids):
    audio, sr = sf.read(processed / 'asr_eval_clips/v3_r18_final' / (key + '.wav'), dtype='float32')
    assert sr == 16000 and audio.ndim == 1
    audio.astype('<f4').tofile(f'{i}.pcm')
    clips.append(dict(id=key, seconds=len(audio)/sr))
Path('clips.json').write_text(json.dumps(clips, indent=2), encoding='utf8')
print(f'{len(clips)} unique clips, {sum(c["seconds"] for c in clips):.2f} seconds')
