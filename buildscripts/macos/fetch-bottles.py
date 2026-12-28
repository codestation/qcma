#!/usr/bin/env python3
"""Fetch official Homebrew bottles for the macOS 15 arm64 build."""

import hashlib
import json
import shutil
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


TAG = "arm64_sequoia"
FORMULAE = ("qtbase", "qttools", "ffmpeg", "libusb", "libxml2")


def read_json(url):
    with urllib.request.urlopen(url, timeout=60) as response:
        return json.load(response)


def formula(name):
    return read_json(f"https://formulae.brew.sh/api/formula/{name}.json")


def fetch(entry, output):
    name = entry["name"]
    stable = entry["bottle"]["stable"]
    bottle = stable["files"].get(TAG) or stable["files"].get("all")
    if bottle is None:
        raise ValueError(f"No official {TAG} bottle for {name}.")
    tag = TAG if TAG in stable["files"] else "all"
    version = entry["versions"]["stable"]
    if entry["revision"]:
        version += f'_{entry["revision"]}'
    rebuild = f'.{stable["rebuild"]}' if stable["rebuild"] else ""
    destination = output / f"{name}--{version}.{tag}.bottle{rebuild}.tar.gz"
    if not destination.exists():
        url = urllib.parse.urlsplit(bottle["url"])
        if url.scheme != "https" or url.netloc != "ghcr.io" or not url.path.startswith("/v2/homebrew/core/"):
            raise ValueError(f"Unexpected bottle source for {name}.")
        repository = url.path.split("/blobs/", 1)[0].removeprefix("/v2/")
        query = urllib.parse.urlencode({"service": "ghcr.io", "scope": f"repository:{repository}:pull"})
        token = read_json(f"https://ghcr.io/token?{query}")["token"]
        request = urllib.request.Request(bottle["url"], headers={"Authorization": f"Bearer {token}"})
        temporary = destination.with_suffix(".download")
        with urllib.request.urlopen(request, timeout=120) as response, temporary.open("wb") as archive:
            shutil.copyfileobj(response, archive)
        verify(temporary, bottle["sha256"])
        temporary.replace(destination)
    else:
        verify(destination, bottle["sha256"])
    return destination


def verify(archive, checksum):
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != checksum:
        raise ValueError(f"Homebrew checksum mismatch for {archive}.")


def main(output):
    output.mkdir(parents=True, exist_ok=True)
    formulae = {}
    pending = set(FORMULAE)
    with ThreadPoolExecutor(max_workers=8) as pool:
        while pending:
            pending_names = sorted(pending)
            formulae.update(zip(pending_names, pool.map(formula, pending_names)))
            pending = {dep for name in pending_names for dep in formulae[name]["dependencies"]} - formulae.keys()

        ordered = {}

        def add(name):
            if name not in ordered:
                for dependency in formulae[name]["dependencies"]:
                    add(dependency)
                ordered[name] = formulae[name]

        for name in FORMULAE:
            add(name)
        for path in pool.map(lambda entry: fetch(entry, output), ordered.values()):
            print(path)


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
