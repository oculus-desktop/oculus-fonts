#!/usr/bin/env python3
"""The shipped catalog is one the app accepts: every download pinned, hashed and from a host it allows."""
import json
import pathlib
import sys
import urllib.parse

HOSTS = {"raw.githubusercontent.com", "github.com", "gitlab.com"}
catalog = json.loads(pathlib.Path(sys.argv[1], "data/catalog/catalog.json").read_text())
assert catalog["version"] == 1
ids = set()
for family in catalog["families"]:
    name = family["id"]
    assert name not in ids, name + " is listed twice"
    ids.add(name)
    files = family.get("files", []) + [family[k] for k in ("licence_file", "preview") if k in family]
    if "archive" in family:
        files.append(family["archive"])
        assert family["archive"].get("hash") or family.get("members"), name + " can't be checked"
    for file in files:
        url = urllib.parse.urlsplit(file["url"])
        assert url.scheme == "https" and url.netloc in HOSTS, name + ": " + file["url"]
        if file is not family.get("archive"):
            assert file.get("hash", "").startswith(("sha256:", "git:")), name + ": no hash"
assert set(catalog["popular"]) <= ids
