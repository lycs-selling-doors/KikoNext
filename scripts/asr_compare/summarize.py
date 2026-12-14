"""Aggregate complete device runs only. Compare tokens and desktop transcripts."""
from pathlib import Path
from tokenizers import Tokenizer
import json
import re
import sys

root = Path(sys.argv[1])
para = Path(sys.argv[2])
nano = root / 'cohere_transcribe2_eval/nano_galgame_onnx/step-00001000'
clips = json.loads(Path('clips.json').read_text())
seconds = sum(c['seconds'] for c in clips)
tokenizer = Tokenizer.from_file(str(nano / 'processor/tokenizer.json'))
vocab = {}
for line in (para / 'vocab.txt').read_text(encoding='utf8').splitlines():
    tok, idx = line.rsplit(' ', 1)
    vocab[int(idx)] = tok

def decode(model, ids):
    if model == 'nano':
        return tokenizer.decode(ids).strip()
    return ''.join(vocab[i] for i in ids).replace('▁', ' ').strip()

references = {'nano': {r['clip']:r['onnx'] for r in json.loads(
    (nano/'verification.json').read_text(encoding='utf8'))['clips']},
    'para': {r['clip_id']:r['text'] for r in map(json.loads,
    (root/'asr_model_eval/parakeet_ja_0.6b.jsonl').read_text(encoding='utf8').splitlines())}}
runs = {}
for path in sorted(Path.cwd().glob('*-*-*.log')):
    model, mode, rep = path.stem.split('-')
    if model not in references:
        continue
    lines = path.read_text(encoding='utf-8-sig').splitlines()
    if not lines or lines[-1] != 'DONE':
        print(f'Excluded incomplete run: {path.name}', file=sys.stderr)
        continue
    rows = [s.split(' ', 6) for s in lines if s.startswith('RUN ')]
    assert [int(row[1]) for row in rows] == list(range(len(clips)))
    ids = [json.loads(row[-1]) for row in rows]
    texts = [decode(model, t) for t in ids]
    times = [sum(float(r[i]) for r in rows)/1000 for i in range(2,6)]
    load = next(float(s.split()[1])/1000 for s in lines if s.startswith('LOAD '))
    wall = next((float(s.split()[1])/1000 for s in lines if s.startswith('WALL ')), None)
    stats = [s for s in lines if s.startswith('STAT ')]
    masks = sorted(set(m for s in stats for m in re.findall(r'(\d+(?:-\d+)?)@', s)))
    assert len(stats) == len(clips) + 3
    if mode in ['pin', 'gap']:
        assert masks == ['0-1'], masks
    temp = [int(s.split(':')[-1])/10 for s in path.with_suffix('.temp').read_text().splitlines()]
    runs[path.stem] = dict(
        load_s=load, mel_s=times[0], encoder_s=times[1], decoder_s=times[2],
        elapsed_s=times[3], rtf=times[3]/seconds, wall_s=wall,
        wall_rtf=wall/seconds if wall else None,
        peak_mib=max(int(s.split()[2]) for s in stats)/1024,
        masks=masks, samples=len(stats), battery_c=temp,
        desktop_equal=sum(t == references[model][c['id']] for t,c in zip(texts,clips)),
        tokens=ids,
    )
for key, data in runs.items():
    baseline = runs.get(key.split('-')[0]+'-bal-1')
    if baseline:
        data['equal_to_balanced'] = sum(a==b for a,b in zip(data['tokens'],baseline['tokens']))
    print(key, {k:round(v,4) if isinstance(v,float) else v for k,v in data.items()
                if k != 'tokens'})
for data in runs.values():
    del data['tokens']
Path('summary.json').write_text(json.dumps(dict(seconds=seconds,clips=len(clips),runs=runs),
                                            indent=2), encoding='utf8')
