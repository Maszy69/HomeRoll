"""Download only the pinned public MobileCLIP-S2 benchmark inputs."""

import hashlib
import json
import subprocess
import sys
from pathlib import Path
from tempfile import NamedTemporaryFile


MANIFEST = Path(__file__).resolve().parents[2] / "Resources" / "SemanticModel.json"


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(root):
    for file in json.loads(MANIFEST.read_text())["files"]:
        name, url, expected = file["path"], file["url"], file["sha256"]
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
                 "--retry", "3", "--max-time", "180", "--output", str(temporary), url],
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
