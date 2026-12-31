"""iOS-Quellen für cloke: Listen im AltStore-Format (JSON), in denen Entwickler ihre Apps unverschlüsselt anbieten.

Fest eingetragen sind nur Quellen, die die Entwickler der Apps selbst betreiben; weitere fügt der Nutzer hinzu
(cloke source add <adresse>). Installiert wird mit clokeos-ipa, das verschlüsselte Apps ablehnt.
cloke setzt C auf sein eigenes Modul (Laden, Cache, Vergleich der Namen).
"""
import json
import os
import plistlib
import re
import time
import urllib.parse
import zipfile
from concurrent.futures import ThreadPoolExecutor

C = None
BUILTIN = [
    ("AltStore", "https://apps.altstore.io/"),
    ("UTM", "https://alt.getutm.app"),
    ("DolphiniOS", "https://altstore.oatmealdome.me/"),
]
TTL = 6 * 3600


def _file():
    return os.path.join(C.DATA, "ios-sources.json")


def _state():
    try:
        with open(_file()) as f:
            d = json.load(f)
        return {"added": [x for x in d["added"] if https(x["url"])], "off": list(d["off"])}
    except (OSError, ValueError, KeyError, TypeError):
        return {"added": [], "off": []}


def _save(st):
    os.makedirs(C.DATA, exist_ok=True)
    tmp = _file() + f".{os.getpid()}"
    with open(tmp, "w") as f:
        json.dump(st, f, indent=1)
    os.replace(tmp, _file())


def https(url):
    u = urllib.parse.urlsplit(url) if isinstance(url, str) else None
    return bool(u and u.scheme == "https" and u.hostname and not re.search(r"[\s\x00-\x1f]", url))


def sources():
    st = _state()
    return [{"name": n, "url": u, "builtin": True} for n, u in BUILTIN if u not in st["off"]] + \
           [{"name": x["name"], "url": x["url"], "builtin": False} for x in st["added"]]


def _text(v, n=200):
    """Fremder Text für Terminal und App Store: eine Zeile, ohne Steuerzeichen"""
    return " ".join(re.sub(r"[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]", " ", v if isinstance(v, str) else "").split())[:n]


def parse(d, url):
    """(Name, Apps) einer Quelle. Ausgelassen wird, was sich nicht frei laden lässt (nur für zahlende Unterstützer, keine https-Adresse)."""
    if not isinstance(d, dict) or not isinstance(d.get("apps"), list):
        raise RuntimeError("this is not a source in the AltStore format")
    out = []
    for a in d["apps"]:
        if not isinstance(a, dict) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{1,200}", str(a.get("bundleIdentifier") or "")):
            continue
        vs = a.get("versions") if isinstance(a.get("versions"), list) and a["versions"] else [a]
        v = next((v for v in vs if isinstance(v, dict) and https(v.get("downloadURL")) and
                  not re.search(r"(^|\.)patreon\.com$", urllib.parse.urlsplit(v["downloadURL"]).hostname)), None)
        if not v or a.get("patreon") or a.get("marketplaceID") and not v["downloadURL"].lower().split("?")[0].endswith(".ipa"):
            continue
        sha = str(v.get("sha256") or "").lower()
        out.append({"id": a["bundleIdentifier"], "name": _text(a.get("name"), 80) or a["bundleIdentifier"],
                    "desc": _text(a.get("subtitle")) or _text(a.get("localizedDescription")), "dev": _text(a.get("developerName"), 80),
                    "version": _text(str(v.get("version") or ""), 40), "url": v["downloadURL"],
                    "size": v["size"] if isinstance(v.get("size"), int) else 0, "sha256": sha if re.fullmatch(r"[0-9a-f]{64}", sha) else "",
                    "icon": a["iconURL"] if https(a.get("iconURL")) else "", "source": url})
    return _text(d.get("name"), 80) or urllib.parse.urlsplit(url).hostname, out


def _load(url, ttl=TTL):
    return C.cached_json("ios-" + url, ttl, lambda: parse(json.loads(C.fetch_url(url)), url), "iOS source " + urllib.parse.urlsplit(url).hostname)


def apps(only=None):
    """Alle Apps aller Quellen; steht dieselbe Kennung in mehreren, gilt die erste (die eingebauten zuerst)."""
    srcs = [s for s in sources() if not only or s["url"] == only]

    def one(s):
        try:
            return _load(s["url"])[1]
        except Exception as e:  # noqa: BLE001
            C.err(f"iOS source {s['name']}: {C.reason(e)}")
            return []
    seen = {}
    with ThreadPoolExecutor(6) as ex:
        for rows in ex.map(one, srcs):
            for a in rows:
                seen.setdefault(a["id"], a)
    return list(seen.values())


def entry(pid, only=None):
    return next((a for a in apps(only) if a["id"] == pid), None)


def search(q):
    return [(a["id"], a["name"], a["desc"], a["version"], s) for a in apps()
            for s in [3 if q == a["id"] else C.match_score(q, a["name"])] if s]


def add(url):
    if "://" not in url:
        url = "https://" + url
    if not https(url):
        raise RuntimeError("a source needs an https address")
    if any(s["url"].rstrip("/") == url.rstrip("/") for s in sources()):
        raise RuntimeError("this source is already in the list")
    st = _state()
    for n, u in BUILTIN:
        if u.rstrip("/") == url.rstrip("/"):
            st["off"].remove(u)
            _save(st)
            return n, len(_load(u)[1])
    try:
        name, rows = _load(url, 0)
    except RuntimeError:
        raise
    except ValueError as e:
        raise RuntimeError("this is not a source in the AltStore format") from e
    except Exception as e:  # noqa: BLE001
        raise RuntimeError(f"the source cannot be read ({C.reason(e)})") from e
    st["added"].append({"name": name, "url": url})
    _save(st)
    return name, len(rows)


def remove(what):
    s = next((s for s in sources() if what.rstrip("/") == s["url"].rstrip("/")), None)
    if not s:
        hit = [s for s in sources() if C.norm(s["name"]) == C.norm(what)]
        if len(hit) != 1:
            raise RuntimeError(f"no source '{what}'" if not hit else f"several sources are named '{what}', give the address")
        s = hit[0]
    st = _state()
    st["off"] += [s["url"]] if s["builtin"] else []
    st["added"] = [x for x in st["added"] if x["url"] != s["url"]]
    _save(st)
    return s["name"]


def icon(a):
    """Pfad des geladenen Symbols oder ''"""
    if not a["icon"]:
        return ""
    path = os.path.join(C.CACHE, "icons", "ios-" + re.sub(r"[^A-Za-z0-9._-]", "_", a["id"]) + ".png")
    try:
        if not os.path.exists(path) and not C.OFFLINE:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            data = C.fetch_url(a["icon"], 8)
            if data[:4] not in (b"\x89PNG", b"\xff\xd8\xff\xe0", b"\xff\xd8\xff\xe1") or len(data) > 8 << 20:
                return ""
            with open(path + f".{os.getpid()}", "wb") as f:
                f.write(data)
            os.replace(path + f".{os.getpid()}", path)
    except Exception:  # noqa: BLE001
        return ""
    return path if os.path.exists(path) else ""


def catalog():
    rows = sorted(apps(), key=lambda a: a["name"].lower())
    names = {s["url"]: s["name"] for s in sources()}
    with ThreadPoolExecutor(6) as ex:
        icons = list(ex.map(icon, rows))
    return [{"backend": "altstore", "id": a["id"], "name": a["name"], "os": "ios", "version": a["version"], "description": a["desc"] or a["dev"],
             "kind": "app", "layer": "", "recommended": False, "size": a["size"], "png": p, "source": names.get(a["source"], "")} for a, p in zip(rows, icons)]


def bundle_id(path):
    """Kennung aus der .ipa selbst"""
    try:
        with zipfile.ZipFile(path) as z:
            n = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
            return str(plistlib.loads(z.read(n)).get("CFBundleIdentifier") or "")
    except (StopIteration, zipfile.BadZipFile, plistlib.InvalidFileException, OSError, ValueError) as e:
        raise RuntimeError("the download is not an iOS app; nothing was installed") from e


def install(pid, only=None):
    """(Version, Pfad, Name, Quelle) oder RuntimeError"""
    a = entry(pid, only)
    if not a:
        raise RuntimeError(f"no iOS source offers '{pid}'")
    f = C.download(a["url"], a["sha256"], a["name"])
    try:
        got = bundle_id(f)
        if got != pid:
            raise RuntimeError(f"the source announced {pid}, but the file contains {_text(got) or 'an app without a name'}; nothing was installed")
        app, d = C.run_ipa_tool(f)
    finally:
        os.remove(f)    # .ipa-Dateien sind groß; die App liegt danach in Applications
    return str(d.get("CFBundleShortVersionString") or a["version"]), app, d["CFBundleName"], a["source"]


def newer(row):
    """Neuere Fassung aus derselben Quelle, sonst None"""
    a = entry(row["id"], row.get("source"))
    return a if a and C.vkey(a["version"]) > C.vkey(row.get("source_version") or row.get("version")) else None


def record_of(res, pid, scope):
    v, path, name, src = res
    a = entry(pid, src) or {}
    return {"name": name, "backend": "altstore", "id": pid, "os": "ios", "version": v, "source_version": a.get("version", v), "source": src,
            "scope": scope, "path": path, "time": int(time.time())}
