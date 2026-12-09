"""Download only the pinned public MobileCLIP-S2 benchmark inputs."""

import hashlib
import subprocess
import sys
from pathlib import Path
from tempfile import NamedTemporaryFile


MODEL_REVISION = "3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947"
TOKENIZER_REVISION = "3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268"
MODEL_BASE = f"https://huggingface.co/apple/coreml-mobileclip/resolve/{MODEL_REVISION}"
TOKENIZER_BASE = f"https://huggingface.co/openai/clip-vit-base-patch32/resolve/{TOKENIZER_REVISION}"

FILES = {
    "mobileclip_s2_image.mlpackage/Manifest.json":
        (MODEL_BASE, "6a1a3f93b8dca6c237dbb5dc7b19bb3c987042d14860288304986c099d8796b6"),
    "mobileclip_s2_image.mlpackage/Data/com.apple.CoreML/model.mlmodel":
        (MODEL_BASE, "2aeb3359f6cde65e9f9248ec2a742e9939bd4bbf48c2f55fcd255b4504d96a1b"),
    "mobileclip_s2_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin":
        (MODEL_BASE, "6cbc7fb06b6072c1cae9c4496d67e0e6217adbf726dfeb82e44d4efe87c34c00"),
    "mobileclip_s2_text.mlpackage/Manifest.json":
        (MODEL_BASE, "ea6a189d82fee2ee36eadb99022cda66a7f6b50a4bf9cc1d9541c7ea3b4242a0"),
    "mobileclip_s2_text.mlpackage/Data/com.apple.CoreML/model.mlmodel":
        (MODEL_BASE, "b8651b6d030bae419a9548b41c8fae11f96b59cfa21b6e532a4c4434522b4b80"),
    "mobileclip_s2_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin":
        (MODEL_BASE, "8e8d5454f104b6cbb58d98bf11e038ff1f1943599efea111260a832f094cd0ce"),
    "merges.txt": (TOKENIZER_BASE, "f526393189112391ce6f9795d4695f704121ce452c3aad1f5335cc41337eba85"),
    "vocab.json": (TOKENIZER_BASE, "5047b556ce86ccaf6aa22b3ffccfc52d391ea4accdab9c2f2407da5b742d4363"),
}


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(root):
    for name, (base, expected) in FILES.items():
        target = root / name
        if target.is_file() and sha256(target) == expected:
            print(f"Verified cached {name}", flush=True)
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        with NamedTemporaryFile(dir=target.parent, delete=False) as handle:
            temporary = Path(handle.name)
        try:
            subprocess.run(
                ["curl", "--fail", "--silent", "--show-error", "--location",
                 "--retry", "3", "--max-time", "180", "--output", str(temporary), f"{base}/{name}"],
                check=True,
            )
            if sha256(temporary) != expected:
                raise ValueError(f"SHA-256 mismatch: {name}")
            temporary.replace(target)
            print(f"Verified download {name}", flush=True)
        finally:
            temporary.unlink(missing_ok=True)


if __name__ == "__main__":
    download(Path(sys.argv[1]))
