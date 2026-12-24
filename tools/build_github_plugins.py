#!/usr/bin/env python3
"""Builds github_plugins.json, the list on Plugin Toolbox's "GitHub Plugins" tab.

A plugin is listed when its GitHub repository
- has the topic qfield-plugin and isn't archived,
- isn't in QField's own plugin list (QField installs those itself, and refuses them from any
  other link), and
- has a latest release with a zip QField can install: main.qml at the top of the zip, or in
  one folder at the top (as QField's installer requires).
Its name, description, author, version and icon come from the metadata.txt in that zip, so
the list shows what QField will show once it is installed. Repositories that are left out
are listed under "skipped", with the reason.

Icons: the file in the plugin's repository at the release's tag when it is there; else a copy
from the zip, written to --icons-dir and served from --icons-url; else the owner's avatar.

Uses only the Python standard library. GITHUB_TOKEN, if set, is sent to api.github.com only.

    python3 tools/build_github_plugins.py --out github_plugins.json [--icons-dir icons --icons-url URL/]
"""

import argparse
import io
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone

TOPIC = "qfield-plugin"
OFFICIAL_LIST = "https://qfield.org/plugins.json"
API = "https://api.github.com"
MAX_ZIP = 30 * 1024 * 1024       # bigger release zips are skipped
USER_AGENT = "QField-Plugin-Toolbox-list"


def fetch(url, api=False, method="GET", limit=None):
    """(status, body bytes, headers); status 0 when there was no answer. Retries a few times."""
    headers = {"User-Agent": USER_AGENT}
    if api:
        headers["Accept"] = "application/vnd.github+json"
        headers["X-GitHub-Api-Version"] = "2022-11-28"
        if os.environ.get("GITHUB_TOKEN"):
            headers["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers=headers, method=method)
            with urllib.request.urlopen(req, timeout=60) as r:
                size = int(r.headers.get("Content-Length") or 0)
                if limit and size > limit:
                    return 413, b"", r.headers
                body = r.read(limit + 1 if limit else -1) if method == "GET" else b""
                if limit and len(body) > limit:
                    return 413, b"", r.headers
                return r.status, body, r.headers
        except urllib.error.HTTPError as e:
            if api and e.code in (403, 429) and attempt < 2:      # rate limited: wait, then retry
                reset = int(e.headers.get("X-RateLimit-Reset") or 0)
                time.sleep(min(120, max(10, reset - time.time() + 2)))
                continue
            return e.code, b"", e.headers
        except (urllib.error.URLError, TimeoutError, ConnectionError, OSError):
            if attempt < 2:
                time.sleep(5)
                continue
    return 0, b"", {}


def api_json(path):
    status, body, _ = fetch(API + path, api=True)
    return status, (json.loads(body) if status == 200 and body else None)


def norm_url(u):
    return re.sub(r"(\.git)?/*$", "", str(u or "").strip().lower())


def plugin_folder(names, zip_name):
    """The folder QField installs the zip into, and the path of the plugin inside the zip;
    (None, None) when QField can't install it. Mirrors QfPluginManager::installFromZip."""
    if names and "main.qml" not in names and "/" in names[0]:
        top = names[0].split("/", 1)[0]
        return (top, top + "/") if top + "/main.qml" in names else (None, None)
    if "main.qml" in names:
        return re.sub(r"(-v?\d+(\.\d+)*)?\.zip$", "", zip_name, flags=re.I), ""
    return None, None


def read_metadata(text):
    meta = {}
    for line in text.splitlines():
        m = re.match(r"\s*([A-Za-z_][\w.]*)\s*=\s*(.*?)\s*$", line)
        if m and m.group(1) not in meta:
            meta[m.group(1)] = m.group(2).strip().strip('"').strip("'").strip()
    return meta


def clean_version(v):
    return re.sub(r"^[vV](?=\d)", "", str(v or "").strip())


def raw_url(repo, ref, path):
    return "https://raw.githubusercontent.com/%s/%s/%s" % (
        repo, urllib.parse.quote(ref, safe=""), urllib.parse.quote(path.lstrip("./")))


ICON_TYPES = (".svg", ".png", ".jpg", ".jpeg", ".webp")
MAX_ICON = 256 * 1024


def icon_url(repo, tag, prefix, icon, z, uuid, avatar, icons_dir, icons_url):
    """A web address for the plugin's icon (see the top of this file)."""
    icon = icon.replace("\\", "/").lstrip("./") if icon else ""
    names = z.namelist()
    if icon and prefix + icon in names:
        for path in ([icon] + ([prefix + icon] if prefix else [])):
            url = raw_url(repo, tag, path)
            if fetch(url, method="HEAD")[0] == 200:
                return url
        ext = os.path.splitext(icon)[1].lower()
        if icons_dir and icons_url and ext in ICON_TYPES and z.getinfo(prefix + icon).file_size <= MAX_ICON:
            name = re.sub(r"[^A-Za-z0-9._-]", "_", uuid) + ext
            with open(os.path.join(icons_dir, name), "wb") as f:
                f.write(z.read(prefix + icon))
            return icons_url + urllib.parse.quote(name)
    return avatar + ("&" if "?" in avatar else "?") + "s=64" if avatar else ""


def candidates(assets, repo_name):
    """The release's zips, the likeliest plugin first."""
    zips = [a for a in assets if str(a.get("name", "")).lower().endswith(".zip")]
    low = repo_name.lower()

    def rank(a):
        n = a["name"].lower()
        return (0 if n.startswith(low) else 1, 1 if ("source" in n or "latest" in n) else 0, n)
    return sorted(zips, key=rank)


def build(log, icons_dir=None, icons_url=None):
    status, body, _ = fetch(OFFICIAL_LIST)
    official = json.loads(body) if status == 200 else []
    if status != 200:
        log("QField's own list: HTTP %s (nothing is left out because of it)" % status)
    official_homes = {norm_url(p.get("homepage")) for p in official}
    official_ids = {str(p.get("uuid", "")).lower() for p in official}

    repos, page = [], 1
    while True:
        status, data = api_json("/search/repositories?q=%s&per_page=100&page=%d"
                                % (urllib.parse.quote("topic:%s archived:false" % TOPIC), page))
        if status != 200:
            raise SystemExit("GitHub search failed: HTTP %s" % status)
        repos += data["items"]
        if len(data["items"]) < 100 or len(repos) >= data["total_count"] or page >= 10:
            break
        page += 1

    plugins, skipped, seen = [], [], {}
    for repo in sorted(repos, key=lambda r: r["full_name"].lower()):
        full = repo["full_name"]

        def skip(reason):
            skipped.append({"repository": full, "reason": reason})
            log("  skip %-50s %s" % (full, reason))

        if norm_url(repo["html_url"]) in official_homes:
            skip("in QField's own plugin list")
            continue
        status, rel = api_json("/repos/%s/releases/latest" % full)
        if status == 404:
            skip("no release")
            continue
        if status != 200:
            skip("couldn't read its latest release (HTTP %s)" % status)
            continue
        zips = candidates(rel.get("assets", []), repo["name"])
        if not zips:
            skip("its latest release (%s) has no zip" % rel["tag_name"])
            continue
        found = None
        for asset in zips:
            if asset.get("size", 0) > MAX_ZIP:
                continue
            st, data, _ = fetch(asset["browser_download_url"], limit=MAX_ZIP)
            if st != 200:
                continue
            try:
                z = zipfile.ZipFile(io.BytesIO(data))
                names = z.namelist()
            except zipfile.BadZipFile:
                continue
            folder, prefix = plugin_folder(names, asset["name"])
            if folder:
                meta = {}
                if prefix + "metadata.txt" in names:
                    meta = read_metadata(z.read(prefix + "metadata.txt").decode("utf-8", "replace"))
                found = (asset, folder, prefix, z, meta)
                break
        if not found:
            skip("no zip in its latest release (%s) that QField can install" % rel["tag_name"])
            continue
        asset, folder, prefix, z, meta = found
        if folder.lower() in official_ids:
            skip("installs as %s, a plugin in QField's own list" % folder)
            continue
        if folder.lower() in seen:
            skip("installs as %s, like %s" % (folder, seen[folder.lower()]))
            continue
        seen[folder.lower()] = full
        owner = repo["owner"]["login"]
        plugins.append({
            "uuid": folder,
            "name": meta.get("name") or repo["name"],
            "description": meta.get("description") or repo.get("description") or "",
            "author": meta.get("author") or owner,
            "icon": icon_url(full, rel["tag_name"], prefix, meta.get("icon", ""), z, folder,
                             repo["owner"].get("avatar_url", ""), icons_dir, icons_url),
            "version": meta.get("version") or clean_version(rel["tag_name"]),
            "download": asset["browser_download_url"],
            "homepage": repo["html_url"],
            "release": rel["tag_name"],
            "released": str(rel.get("published_at") or "")[:10],
            "stars": repo.get("stargazers_count", 0),
            "repository": full,
        })
        log("  list %-50s %s (%s)" % (full, folder, asset["name"]))
    plugins.sort(key=lambda p: (p["name"].lower(), p["repository"].lower()))
    return {
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "topic": TOPIC,
        "plugins": plugins,
        "skipped": skipped,
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", required=True, help="where to write the list (JSON)")
    ap.add_argument("--icons-dir", help="where to write icons copied from the zips")
    ap.add_argument("--icons-url", help="the web address --icons-dir is served from, ending in /")
    args = ap.parse_args()
    if args.icons_dir:
        os.makedirs(args.icons_dir, exist_ok=True)
    result = build(lambda s: print(s, flush=True), args.icons_dir, args.icons_url)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(result, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("%d plugins listed, %d repositories skipped -> %s"
          % (len(result["plugins"]), len(result["skipped"]), args.out))


if __name__ == "__main__":
    sys.exit(main())
