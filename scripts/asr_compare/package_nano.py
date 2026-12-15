"""Pack a Galgame Nano ONNX export for the Android model picker (no upload)."""
import argparse
import json
from pathlib import Path
from zipfile import ZipFile, ZIP_STORED


def vocabulary(checkpoint: Path) -> bytes:
    spec = json.loads((checkpoint / "processor/tokenizer.json").read_text(encoding="utf8"))
    vocab = spec["model"]["vocab"]
    pieces = [""] * 16384
    if isinstance(vocab, list):
        vocab = {row[0]: i for i, row in enumerate(vocab)}
    for piece, i in vocab.items():
        pieces[i] = piece
    for extra in spec.get("added_tokens", []):
        if extra["special"]:
            pieces[extra["id"]] = ""
    if pieces[13764] != "▁" or any("\n" in p or "\r" in p for p in pieces):
        raise ValueError("Expected Galgame Nano SentencePiece vocabulary with word-start ID 13764")
    return "".join(p + "\n" for p in pieces).encode("utf8")


def pack(checkpoint: Path, mel: Path, output: Path):
    tokens = vocabulary(checkpoint)
    paths = [(checkpoint / "encoder.onnx", "encoder.onnx"),
             (checkpoint / "decoder.onnx", "decoder.onnx"), (mel, "nemo128.onnx")]
    if any(not p.is_file() or not p.stat().st_size for p, _ in paths):
        raise ValueError("Missing encoder, decoder or NeMo frontend")
    with ZipFile(output, "x", compression=ZIP_STORED) as bundle:
        for path, name in paths:
            bundle.write(path, name)
        bundle.writestr("tokens.txt", tokens)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    parser.add_argument("nemo128", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    pack(args.checkpoint, args.nemo128, args.output)
