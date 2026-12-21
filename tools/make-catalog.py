#!/usr/bin/env python3
"""Write data/catalog/catalog.json, the list of fonts Fonts offers, with every address pinned and hashed.

Usage: python3 -I tools/make-catalog.py WORKDIR [--skip-archives] [--only=SOURCE]...

Everything downloaded is data: it is read, hashed and thrown away with WORKDIR, never run or unpacked to disk. A
source that fails keeps what the previous catalog had, so a forge being down doesn't empty the list.
"""

import datetime
import hashlib
import io
import json
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "data" / "catalog" / "catalog.json"
MAX_DOWNLOAD = 200 * 1024 * 1024
SOURCES = [
    ("google", "Google Fonts"),
    ("nerd", "Nerd Fonts"),
    ("league", "The League of Moveable Type"),
    ("velvetyne", "Velvetyne"),
    ("collletttivo", "Collletttivo"),
]
CATEGORIES = {"SANS_SERIF": "Sans serif", "SERIF": "Serif", "DISPLAY": "Display", "HANDWRITING": "Handwriting",
              "MONOSPACE": "Monospace"}
# Licences that let anyone use, change and share a font
OPEN_LICENCES = re.compile(r"^(OFL-1\.1|Apache-2\.0|MIT|Ubuntu|UFL|BSD-|Bitstream-Vera|CC0-1\.0|LPPL-|GPL-|HPND)")


def log(text):
    print(text, file=sys.stderr, flush=True)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def get(url):
    request = urllib.request.Request(url, headers={"User-Agent": "oculus-fonts-catalog"})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                data = response.read(MAX_DOWNLOAD + 1)
            break
        except urllib.error.HTTPError as error:
            if error.code != 429 or attempt == 4:
                raise
            time.sleep(min(int(error.headers.get("Retry-After") or 60), 120))
    if len(data) > MAX_DOWNLOAD:
        raise ValueError(url + " is too large")
    return data


def git(*args, cwd=None):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout


def sha256(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


def quote(path):
    return urllib.parse.quote(path)


def google(work):
    clone = work / "google-fonts"
    if not clone.exists():
        git("clone", "-q", "--depth", "1", "--filter=blob:none", "--no-checkout",
            "https://github.com/google/fonts.git", str(clone))
        git("sparse-checkout", "set", "--no-cone", "/*/*/METADATA.pb", cwd=clone)
        git("checkout", "-q", cwd=clone)
    commit = git("rev-parse", "HEAD", cwd=clone).strip()
    # git's own names for the files: their hashes, without downloading a single font
    blobs = {}
    for line in git("-c", "core.quotePath=false", "ls-tree", "-r", "HEAD", cwd=clone).splitlines():
        meta, path = line.split("\t", 1)
        blobs[path] = "git:" + meta.split()[2]

    def pinned(path, name):
        return {"name": name, "url": f"https://raw.githubusercontent.com/google/fonts/{commit}/{quote(path)}",
                "hash": blobs[path]}

    families = []
    for metadata in sorted(clone.glob("*/*/METADATA.pb")):
        folder = metadata.parent.relative_to(clone).as_posix()
        if folder.split("/")[0] not in ("ofl", "apache", "ufl"):
            continue
        text = metadata.read_text(encoding="utf-8")
        field = lambda key: re.findall(rf'^{key}: "((?:[^"\\]|\\.)*)"', text, re.M)
        if not field("name"):
            continue
        name = field("name")[0]
        fonts = []
        for block in re.findall(r"^fonts \{(.*?)^\}", text, re.M | re.S):
            filename = re.search(r'filename: "([^"]+)"', block)
            if filename and f"{folder}/{filename[1]}" in blobs:
                style = re.search(r'style: "([^"]+)"', block)
                weight = re.search(r"weight: (\d+)", block)
                fonts.append((filename[1], style[1] if style else "normal", int(weight[1]) if weight else 400))
        if not fonts:
            continue
        regular = min(fonts, key=lambda f: (f[1] != "normal", abs(f[2] - 400)))[0]
        category = field("category") or re.findall(r"^category: (\w+)", text, re.M)
        entry = {
            "id": "google:" + slug(name), "source": "google", "name": name,
            "category": CATEGORIES.get(category[0], "") if category else "",
            "licence": {"OFL": "OFL-1.1", "APACHE2": "Apache-2.0", "UFL": "UFL-1.0"}.get(
                (re.findall(r'^license: "(\w+)"', text, re.M) or [""])[0], ""),
            "designer": (field("designer") or [""])[0],
            "files": [pinned(f"{folder}/{f}", f) for f in dict.fromkeys(f[0] for f in fonts)],
            "preview": pinned(f"{folder}/{regular}", regular),
        }
        for licence in ("OFL.txt", "LICENSE.txt", "UFL.txt", "LICENCE.txt"):
            if f"{folder}/{licence}" in blobs:
                entry["licence_file"] = pinned(f"{folder}/{licence}", licence)
                break
        families.append(entry)
    return families


def nerd(work):
    index = json.loads(get("https://raw.githubusercontent.com/ryanoasis/nerd-fonts/master/bin/scripts/lib/fonts.json"))
    request = urllib.request.Request("https://github.com/ryanoasis/nerd-fonts/releases/latest",
                                     headers={"User-Agent": "oculus-fonts-catalog"})
    with urllib.request.urlopen(request, timeout=60) as response:
        tag = response.url.rsplit("/", 1)[1]
    release = f"https://github.com/ryanoasis/nerd-fonts/releases/download/{tag}"
    sums = {}
    for line in get(release + "/SHA-256.txt").decode().splitlines():
        parts = line.split()
        if len(parts) == 2:
            sums[parts[1].lstrip("*")] = "sha256:" + parts[0]

    families = []
    for font in index["fonts"]:
        archive = font["folderName"] + ".tar.xz"
        if archive not in sums or not OPEN_LICENCES.match(font.get("licenseId", "")):
            continue
        name = font["patchedName"] + " Nerd Font"
        families.append({
            "id": "nerd:" + slug(name), "source": "nerd", "name": name,
            "category": "Monospace" if font.get("isMonospaced") else "", "licence": font["licenseId"],
            "designer": "",
            "archive": {"name": archive, "url": f"{release}/{quote(archive)}", "hash": sums[archive]},
        })
    return families


def pick_fonts(names):
    """One desktop file per style: OpenType before TrueType, and nothing made for the web."""
    best = {}
    for name in names:
        lower = name.lower()
        suffix = pathlib.PurePosixPath(lower).suffix
        parts = lower.split("/")
        if suffix not in (".otf", ".ttf") or "__macosx" in parts or any("web" in part for part in parts[:-1]):
            continue
        stem = pathlib.PurePosixPath(lower).stem
        rank = (suffix != ".otf", len(parts))
        if stem not in best or rank < best[stem][0]:
            best[stem] = (rank, name)
    return sorted(name for _, name in best.values())


def find_licence(archive, paths):
    for path in sorted(paths, key=len):
        if not re.search(r"^(ofl|licen[cs]e|copying)|open ?font ?licen[cs]e", pathlib.PurePosixPath(path).name, re.I):
            continue
        text = archive.read(paths[path])[:200000].decode("utf-8", "replace").lower()
        for words, licence in (("sil open font license", "OFL-1.1"), ("apache license", "Apache-2.0"),
                               ("gnu general public license", "GPL-3.0"), ("cc0 1.0", "CC0-1.0"),
                               ("wtfpl", "WTFPL"), ("mit license", "MIT"), ("ubuntu font licence", "UFL-1.0")):
            if words in text:
                return licence
    return None


def from_archive(source, name, repository, commit, archive_url, raw_url):
    data = get(archive_url)
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        # Forge archives hold one folder named for the commit
        paths = {info.filename.split("/", 1)[1]: info for info in archive.infolist()
                 if not info.is_dir() and "/" in info.filename and info.file_size <= MAX_DOWNLOAD}
        chosen = pick_fonts(paths)
        # A font that doesn't say how it may be used is not offered
        licence = find_licence(archive, paths)
        if not chosen or not licence:
            return None
        members = {path: sha256(archive.read(paths[path])) for path in chosen}
    regular = min(chosen, key=lambda p: (not re.search(r"regular", p, re.I), bool(re.search(r"italic", p, re.I)),
                                         len(p)))
    return {
        "id": f"{source}:{slug(name)}", "source": source, "name": name, "category": "", "licence": licence,
        "designer": "",
        "archive": {"name": repository + ".zip", "url": archive_url},
        "members": members,
        "preview": {"name": pathlib.PurePosixPath(regular).name, "url": raw_url + quote(regular),
                    "hash": members[regular]},
    }


def title(repository):
    return " ".join(word if any(c.isupper() for c in word) else word.capitalize()
                    for word in re.split(r"[-_ ]+", repository) if word)


def head(url):
    return git("ls-remote", url, "HEAD").split()[0]


def github_organisation(source, organisation):
    repos = json.loads(get(f"https://api.github.com/users/{organisation}/repos?per_page=100"))
    families = []
    for repo in sorted(repos, key=lambda r: r["name"].lower()):
        name = repo["name"]
        if repo.get("fork") or repo.get("archived") or name.startswith(".") or "github.io" in name:
            continue
        # A font without a licence file is not offered
        try:
            commit = head(f"https://github.com/{organisation}/{name}.git")
            entry = from_archive(source, title(name), name, commit,
                                 f"https://github.com/{organisation}/{name}/archive/{commit}.zip",
                                 f"https://raw.githubusercontent.com/{organisation}/{name}/{commit}/")
        except Exception as error:  # one broken repository must not stop the rest
            log(f"  {organisation}/{name}: {error}")
            continue
        if entry:
            families.append(entry)
        log(f"  {organisation}/{name}: {'ok' if entry else 'no fonts or no licence'}")
    return families


def velvetyne(work):
    repos = json.loads(get("https://gitlab.com/api/v4/groups/velvetyne/projects?per_page=100"))
    families = []
    for repo in sorted(repos, key=lambda r: r["path"].lower()):
        path = repo["path"]
        time.sleep(13)  # GitLab allows only a few archive downloads a minute
        base = f"https://gitlab.com/velvetyne/{path}"
        try:
            commit = head(base + ".git")
            entry = from_archive("velvetyne", title(path), path, commit,
                                 f"{base}/-/archive/{commit}/{path}-{commit}.zip", f"{base}/-/raw/{commit}/")
        except Exception as error:
            log(f"  velvetyne/{path}: {error}")
            continue
        if entry:
            families.append(entry)
        log(f"  velvetyne/{path}: {'ok' if entry else 'no fonts or no licence'}")
    return families


def main():
    work = pathlib.Path(sys.argv[1])
    work.mkdir(parents=True, exist_ok=True)
    skip_archives = "--skip-archives" in sys.argv
    only = [a.split("=", 1)[1] for a in sys.argv if a.startswith("--only=")]
    previous = json.loads(OUTPUT.read_text()) if OUTPUT.exists() else {"families": []}
    makers = {
        "google": google, "nerd": nerd,
        "league": lambda work: github_organisation("league", "theleagueof"),
        "velvetyne": velvetyne,
        "collletttivo": lambda work: github_organisation("collletttivo", "collletttivo"),
    }

    families = []
    for source, _ in SOURCES:
        old = [f for f in previous["families"] if f["source"] == source]
        found = old
        if (not only or source in only) and not (skip_archives and source in ("league", "velvetyne", "collletttivo")):
            log(source)
            try:
                found = makers[source](work) or old
            except Exception as error:
                log(f"  {source}: {error}; keeping the previous list")
        log(f"  {len(found)} families")
        families += found

    known = {f["id"] for f in families}
    popular = [line.strip() for line in (ROOT / "tools" / "popular.txt").read_text().splitlines()
               if line.strip() and not line.startswith("#")]
    for missing in [p for p in popular if p not in known]:
        log("popular.txt: no such family: " + missing)

    catalog = {
        "version": 1,
        "generated": datetime.date.today().isoformat(),
        "sources": [{"id": i, "name": n} for i, n in SOURCES if any(f["source"] == i for f in families)],
        "popular": [p for p in popular if p in known],
        "families": families,
    }
    # One family per line, so that the weekly changes can be read
    lines = ",\n".join(json.dumps(f, ensure_ascii=False, separators=(",", ":")) for f in families)
    head_text = json.dumps({k: v for k, v in catalog.items() if k != "families"}, ensure_ascii=False,
                           separators=(",", ":"))
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(f'{head_text[:-1]},"families":[\n{lines}\n]}}\n', encoding="utf-8")


if __name__ == "__main__":
    main()
