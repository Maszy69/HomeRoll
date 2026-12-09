"""Loopback-only Immich fixture for the iOS simulator integration test."""

import argparse
import json
import shutil
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit


OWNER = "00000000-0000-4000-8000-000000000001"
PIZZA = "00000000-0000-4000-8000-000000000011"
PASTA = "00000000-0000-4000-8000-000000000012"
RED_CAR = "00000000-0000-4000-8000-000000000013"
PHOTOS = {PIZZA: "pizza-margherita.jpg", PASTA: "pasta-red-sauce.jpg", RED_CAR: "car-ferrari.jpg"}
RECENT, MALFORMED, OLDER = "2024-03-01", "2024-02-01", "2024-01-01"
CORPUS = Path(__file__).resolve().parents[1] / "semantic" / "catalog"


def month(id_, date):
    return {
        "id": [id_], "isImage": [True], "fileCreatedAt": [date + "T12:00:00.000Z"],
        "thumbhash": ["revision-" + id_[-2:]], "ownerId": [OWNER],
        "visibility": ["timeline"], "isTrashed": [False],
    }


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        path = url.path
        query = parse_qs(url.query)
        if path == "/health":
            return self.send_json({"ready": True})
        if path in ("/fixture/initial", "/fixture/partial", "/fixture/reconciled"):
            self.server.phase = path.split("/")[-1]
            return self.send_json({"ready": True})
        if path.startswith("/models/"):
            name = path.removeprefix("/models/")
            if name in self.server.model_files:
                return self.send_file(self.server.models / name)
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            return self.send_error(401)
        if path == "/api/users/me":
            return self.send_json({"id": OWNER})
        if path == "/api/timeline/buckets":
            return self.send_json([
                {"timeBucket": RECENT, "count": 2 if self.server.phase == "partial" else 1},
                {"timeBucket": MALFORMED, "count": 1},
                {"timeBucket": OLDER, "count": 1},
            ])
        if path == "/api/timeline/bucket":
            bucket = query.get("timeBucket", [""])[0]
            if bucket == RECENT:
                return self.send_json(month(PIZZA if self.server.phase == "initial" else PASTA, bucket))
            if bucket == MALFORMED:
                invalid = month(PIZZA, bucket)
                invalid["isImage"] = []
                return self.send_json(invalid)
            if bucket == OLDER:
                return self.send_json(month(RED_CAR, bucket))
        parts = path.split("/")
        if len(parts) == 5 and parts[1:3] == ["api", "assets"] and parts[-1] == "thumbnail":
            if parts[3] in PHOTOS and query.get("size") == ["preview"] and query.get("edited") == ["true"]:
                return self.send_file(CORPUS / PHOTOS[parts[3]], "image/jpeg")
        # Fail if the local search calls a production-only or server-side ML endpoint.
        return self.send_error(404)

    def send_json(self, value):
        payload = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def send_file(self, path, content_type="application/octet-stream"):
        with path.open("rb") as source:
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(path.stat().st_size))
            self.end_headers()
            shutil.copyfileobj(source, self.wfile)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("models", type=Path)
    args = parser.parse_args()
    manifest_path = Path(__file__).resolve().parents[2] / "Resources" / "SemanticModel.json"
    with HTTPServer(("127.0.0.1", 29864), Fixture) as server:
        server.phase = "initial"
        server.models = args.models
        server.model_files = {file["path"] for file in json.loads(manifest_path.read_text())["files"]}
        server.serve_forever()
