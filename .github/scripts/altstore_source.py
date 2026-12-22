import argparse
import datetime
import hashlib
import json
import os
import plistlib
import re
import struct
import sys
import zipfile
import zlib

BUNDLE_ID = "pk.cinejoy.ios"
IPA_NAME = "cinejoy-ios.ipa"
SCREENSHOT_RE = re.compile(r"^cinejoy-ios-screenshot-(\d+)\.png$")
ICON_PATH = "ios/CineJoy/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
SOURCE_URL = "https://github.com/jewguard/cinejoy/releases/latest/download/altstore.json"
MAX_VERSIONS = 10
MAX_NOTE_LEN = 400
SUPPORT_NOTE = "Support is on the website, not in chat. Open a ticket for install help, updates, and troubleshooting: https://beta.jewguard.dev/tickets"
SUPPORT_RE = re.compile(r"^Support (?:for this client )?is on .*$", re.MULTILINE)
PRIVACY_RE = re.compile(r"^(?:NS)?(.+)UsageDescription.*$")
IMPLICIT_ENTITLEMENTS = {"application-identifier", "com.apple.developer.team-identifier"}
CATEGORIES = {"developer", "entertainment", "games", "lifestyle", "other", "photo-video", "social", "utilities"}
HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2}))?$")
VERSION_RE = re.compile(r"^\d+(\.\d+){0,3}$")

SOURCE_META = {
    "name": "CineJoy",
    "identifier": "pk.cinejoy.source",
    "subtitle": "Unofficial open source CineJoy client",
    "description": "AltStore and Feather source for the jewguard/cinejoy GitHub project. Every IPA is built by GitHub Actions and is the same file as the one on the GitHub release. This is an unofficial open source project and is not affiliated with cinejoy.pk.",
    "website": "https://github.com/jewguard/cinejoy",
    "tintColor": "#E50914",
}

APP_META = {
    "name": "CineJoy",
    "bundleIdentifier": BUNDLE_ID,
    "developerName": "jewguard",
    "subtitle": "Unofficial open source CineJoy client",
    "localizedDescription": "An unofficial, free and open source GPL client for the CineJoy website, with Picture in Picture and AirPlay, auto hiding playback controls and automatic reconnection on unstable networks. It is not affiliated with cinejoy.pk and hosts no media. Source code and release notes are at github.com/jewguard/cinejoy.",
    "tintColor": "#E50914",
    "category": "entertainment",
}


class SourceError(Exception):
    pass


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def png_size(path):
    with open(path, "rb") as fh:
        head = fh.read(24)
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise SourceError(f"{path} is not a PNG")
    return struct.unpack(">II", head[16:24])


def png_pixels(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise SourceError(f"{path} is not a PNG")
    pos = 8
    width = height = depth = color = interlace = None
    idat = []
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.append(body)
        elif kind == b"IEND":
            break
        pos += 12 + length
    channels = {2: 3, 6: 4, 0: 1, 4: 2}.get(color)
    if channels is None or depth != 8 or interlace != 0:
        raise SourceError(f"{path} must be an 8 bit non interlaced PNG")
    raw = zlib.decompress(b"".join(idat))
    stride = width * channels
    rows = []
    prev = bytearray(stride)
    pos = 0
    for _ in range(height):
        kind = raw[pos]
        line = bytearray(raw[pos + 1:pos + 1 + stride])
        pos += 1 + stride
        for i in range(stride):
            left = line[i - channels] if i >= channels else 0
            up = prev[i]
            corner = prev[i - channels] if i >= channels else 0
            if kind == 1:
                line[i] = (line[i] + left) & 0xFF
            elif kind == 2:
                line[i] = (line[i] + up) & 0xFF
            elif kind == 3:
                line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
            elif kind == 4:
                p = left + up - corner
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - corner)
                pred = left if pa <= pb and pa <= pc else (up if pb <= pc else corner)
                line[i] = (line[i] + pred) & 0xFF
        rows.append(bytes(line))
        prev = line
    return width, height, channels, rows


def screenshot_color_count(path, step=7):
    width, height, channels, rows = png_pixels(path)
    colors = set()
    for y in range(0, height, step):
        row = rows[y]
        for x in range(0, width, step):
            colors.add(row[x * channels:x * channels + min(channels, 3)])
    return len(colors)


def macho_entitlements(blob):
    found = {}
    if len(blob) < 8:
        return found
    magic_be = struct.unpack(">I", blob[:4])[0]
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack(">I", blob[4:8])[0]
        wide = magic_be == 0xCAFEBABF
        entry = 32 if wide else 20
        for i in range(count):
            off = 8 + i * entry
            if wide:
                _, _, offset, size, _, _ = struct.unpack(">iiQQII", blob[off:off + entry])
            else:
                _, _, offset, size, _ = struct.unpack(">iiIII", blob[off:off + entry])
            found.update(macho_entitlements(blob[offset:offset + size]))
        return found
    magic_le = struct.unpack("<I", blob[:4])[0]
    if magic_le == 0xFEEDFACF:
        header = 32
    elif magic_le == 0xFEEDFACE:
        header = 28
    else:
        return found
    ncmds = struct.unpack("<I", blob[16:20])[0]
    pos = header
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", blob[pos:pos + 8])
        if cmd == 0x1D:
            dataoff, datasize = struct.unpack("<II", blob[pos + 8:pos + 16])
            found.update(signature_entitlements(blob[dataoff:dataoff + datasize]))
        if size <= 0:
            break
        pos += size
    return found


def signature_entitlements(sig):
    if len(sig) < 12 or struct.unpack(">I", sig[:4])[0] != 0xFADE0CC0:
        return {}
    count = struct.unpack(">I", sig[8:12])[0]
    for i in range(count):
        _, offset = struct.unpack(">II", sig[12 + i * 8:20 + i * 8])
        magic, length = struct.unpack(">II", sig[offset:offset + 8])
        if magic == 0xFADE7171:
            return plistlib.loads(sig[offset + 8:offset + length])
    return {}


def read_ipa(path):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        plists = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if len(plists) != 1:
            raise SourceError(f"{path} must hold exactly one Payload app")
        app_dir = plists[0][: -len("Info.plist")]
        info = plistlib.loads(archive.read(plists[0]))
        bundles = [(app_dir, info)]
        for name in names:
            match = re.fullmatch(re.escape(app_dir) + r"PlugIns/[^/]+\.appex/Info\.plist", name)
            if match:
                bundles.append((name[: -len("Info.plist")], plistlib.loads(archive.read(name))))
        entitlements = set()
        privacy = {}
        for bundle_dir, bundle_info in bundles:
            executable = bundle_info.get("CFBundleExecutable")
            if executable and bundle_dir + executable in names:
                entitlements.update(macho_entitlements(archive.read(bundle_dir + executable)).keys())
            for key, value in bundle_info.items():
                if PRIVACY_RE.match(key) and isinstance(value, str):
                    privacy[key] = value
    return {
        "bundleIdentifier": info.get("CFBundleIdentifier"),
        "version": info.get("CFBundleShortVersionString"),
        "buildVersion": info.get("CFBundleVersion"),
        "minOSVersion": info.get("MinimumOSVersion"),
        "entitlements": sorted(entitlements - IMPLICIT_ENTITLEMENTS),
        "privacy": dict(sorted(privacy.items())),
        "size": os.path.getsize(path),
        "sha256": sha256_file(path),
    }


def check_ipa(meta, version=None, build=None, min_os=None):
    problems = []
    if meta["bundleIdentifier"] != BUNDLE_ID:
        problems.append(f"bundle id is {meta['bundleIdentifier']}, expected {BUNDLE_ID}")
    if version is not None and meta["version"] != version:
        problems.append(f"CFBundleShortVersionString is {meta['version']}, expected {version}")
    if build is not None and meta["buildVersion"] != build:
        problems.append(f"CFBundleVersion is {meta['buildVersion']}, expected {build}")
    if min_os is not None and meta["minOSVersion"] != min_os:
        problems.append(f"MinimumOSVersion is {meta['minOSVersion']}, expected {min_os}")
    if not meta["version"] or not VERSION_RE.match(str(meta["version"])):
        problems.append(f"CFBundleShortVersionString {meta['version']!r} is not a plain version")
    if not meta["buildVersion"]:
        problems.append("CFBundleVersion is missing")
    if not meta["minOSVersion"]:
        problems.append("MinimumOSVersion is missing")
    if problems:
        raise SourceError(", ".join(problems))


def plain_notes(text):
    lines = []
    for line in text.splitlines():
        line = line.strip()
        if not line or line == "---" or line.startswith("#"):
            continue
        line = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", line)
        line = line.replace("`", "").replace("**", "").replace(";", ",")
        lines.append(line)
    items = [line for line in lines if not SUPPORT_RE.match(line)]
    tail = "\n" + SUPPORT_NOTE if len(items) < len(lines) else ""
    note = "\n".join(items).strip()
    limit = MAX_NOTE_LEN - len(tail)
    if len(note) > limit:
        note = note[:limit].rsplit(" ", 1)[0].rstrip(" ,.-") + "..."
    return (note + tail).strip()


def iso_date(value):
    if value:
        if not DATE_RE.match(value):
            raise SourceError(f"date {value} is not ISO 8601")
        return value
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def screenshots_from_dir(folder, repo, tag, min_colors):
    shots = []
    if not folder or not os.path.isdir(folder):
        return shots
    named = []
    for name in os.listdir(folder):
        match = SCREENSHOT_RE.match(name)
        if match:
            named.append((int(match.group(1)), name))
    for _, name in sorted(named):
        path = os.path.join(folder, name)
        width, height = png_size(path)
        if min_colors and screenshot_color_count(path) < min_colors:
            continue
        shots.append({
            "imageURL": f"https://github.com/{repo}/releases/download/{tag}/{name}",
            "width": width,
            "height": height,
        })
    return shots


def build_source(meta, repo, tag, commit, date, notes, previous=None, screenshots=None, icon_path=None):
    if not re.fullmatch(r"v\d+(\.\d+){0,3}", tag):
        raise SourceError(f"tag {tag} must look like v1.0.55")
    check_ipa(meta, version=tag[1:])
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""):
        raise SourceError("commit must be a full 40 character sha")
    if icon_path:
        width, height = png_size(icon_path)
        if width != height or width < 512:
            raise SourceError(f"icon must be square and at least 512 px, got {width}x{height}")
    version = {
        "version": meta["version"],
        "buildVersion": str(meta["buildVersion"]),
        "date": iso_date(date),
        "localizedDescription": notes or f"CineJoy {meta['version']}",
        "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/{IPA_NAME}",
        "size": meta["size"],
        "sha256": meta["sha256"],
        "minOSVersion": meta["minOSVersion"],
    }
    history = [version]
    old_app = {}
    if previous:
        apps = [a for a in previous.get("apps", []) if a.get("bundleIdentifier") == BUNDLE_ID]
        if apps:
            old_app = apps[0]
            for old in old_app.get("versions", []):
                if (old.get("version"), str(old.get("buildVersion"))) == (version["version"], version["buildVersion"]):
                    continue
                old = dict(old)
                if isinstance(old.get("localizedDescription"), str):
                    old["localizedDescription"] = SUPPORT_RE.sub(SUPPORT_NOTE, old["localizedDescription"])
                history.append(old)
    history = history[:MAX_VERSIONS]
    if screenshots is None:
        screenshots = old_app.get("screenshots", {}).get("iphone", []) if isinstance(old_app.get("screenshots"), dict) else []
    app = dict(APP_META)
    app["iconURL"] = f"https://raw.githubusercontent.com/{repo}/{commit}/{ICON_PATH}"
    if screenshots:
        app["screenshots"] = {"iphone": screenshots}
    app["versions"] = history
    app["version"] = version["version"]
    app["versionDate"] = version["date"]
    app["versionDescription"] = version["localizedDescription"]
    app["downloadURL"] = version["downloadURL"]
    app["size"] = version["size"]
    app["appPermissions"] = {"entitlements": meta["entitlements"], "privacy": meta["privacy"]}
    source = dict(SOURCE_META)
    source["iconURL"] = app["iconURL"]
    source["sourceURL"] = SOURCE_URL
    source["featuredApps"] = [BUNDLE_ID]
    source["apps"] = [app]
    source["news"] = []
    return source


def require(cond, problems, message):
    if not cond:
        problems.append(message)


def is_https(value):
    return isinstance(value, str) and value.startswith("https://") and " " not in value


def validate_source(source, ipa_meta=None, repo=None):
    problems = []
    require(isinstance(source, dict), problems, "source must be an object")
    if problems:
        raise SourceError(problems[0])
    require(isinstance(source.get("name"), str) and source["name"], problems, "source name is required")
    for key in ("iconURL", "website", "headerURL"):
        if key in source:
            require(is_https(source[key]), problems, f"source {key} must be https")
    if "tintColor" in source:
        require(HEX_RE.match(str(source["tintColor"])) is not None, problems, "source tintColor must be #RRGGBB")
    apps = source.get("apps")
    require(isinstance(apps, list) and apps, problems, "source needs at least one app")
    ids = [a.get("bundleIdentifier") for a in apps or [] if isinstance(a, dict)]
    require(len(ids) == len(set(ids)), problems, "bundle ids must be unique")
    for featured in source.get("featuredApps", []):
        require(featured in ids, problems, f"featured app {featured} is not in apps")
    for app in apps or []:
        name = app.get("bundleIdentifier")
        for key in ("name", "bundleIdentifier", "developerName", "localizedDescription", "iconURL"):
            require(isinstance(app.get(key), str) and app[key], problems, f"{name}: {key} is required")
        require(is_https(app.get("iconURL")), problems, f"{name}: iconURL must be https")
        require("marketplaceID" not in app, problems, f"{name}: marketplaceID breaks Feather and is only for notarized apps")
        if "category" in app:
            require(app["category"] in CATEGORIES, problems, f"{name}: unknown category {app['category']}")
        if "tintColor" in app:
            require(HEX_RE.match(str(app["tintColor"])) is not None, problems, f"{name}: tintColor must be #RRGGBB")
        perms = app.get("appPermissions")
        require(isinstance(perms, dict), problems, f"{name}: appPermissions is required")
        if isinstance(perms, dict):
            require(isinstance(perms.get("entitlements"), list) and all(isinstance(e, str) for e in perms.get("entitlements", [])), problems, f"{name}: entitlements must be a list of strings")
            require(isinstance(perms.get("privacy"), dict) and all(isinstance(v, str) for v in perms.get("privacy", {}).values()), problems, f"{name}: privacy must map keys to strings")
        shots = app.get("screenshots")
        if shots is not None:
            groups = shots.values() if isinstance(shots, dict) else [shots]
            if isinstance(shots, dict):
                require(set(shots) <= {"iphone", "ipad"}, problems, f"{name}: screenshots keys must be iphone or ipad")
            for group in groups:
                require(isinstance(group, list), problems, f"{name}: screenshots must be lists")
                for shot in group if isinstance(group, list) else []:
                    if isinstance(shot, dict):
                        require(is_https(shot.get("imageURL")), problems, f"{name}: screenshot imageURL must be https")
                        require(isinstance(shot.get("width"), int) and isinstance(shot.get("height"), int), problems, f"{name}: screenshot needs width and height")
                    else:
                        require(is_https(shot), problems, f"{name}: screenshot must be an https URL")
        versions = app.get("versions")
        require(isinstance(versions, list) and versions, problems, f"{name}: versions is required")
        seen = set()
        for v in versions or []:
            label = f"{name} {v.get('version')}"
            for key in ("version", "buildVersion", "date", "downloadURL"):
                require(isinstance(v.get(key), str) and v[key], problems, f"{label}: {key} must be a string")
            require(isinstance(v.get("size"), int) and not isinstance(v.get("size"), bool) and v["size"] > 0, problems, f"{label}: size must be a positive number")
            require(DATE_RE.match(str(v.get("date", ""))) is not None, problems, f"{label}: date must be ISO 8601")
            require(is_https(v.get("downloadURL")), problems, f"{label}: downloadURL must be https")
            if "sha256" in v:
                require(SHA_RE.match(str(v["sha256"])) is not None, problems, f"{label}: sha256 must be 64 lowercase hex")
            if "minOSVersion" in v:
                require(VERSION_RE.match(str(v["minOSVersion"])) is not None, problems, f"{label}: minOSVersion must be a version")
            key = (v.get("version"), v.get("buildVersion"))
            require(key not in seen, problems, f"{label}: duplicate version and build")
            seen.add(key)
            if repo and name == BUNDLE_ID:
                prefix = f"https://github.com/{repo}/releases/download/v{v.get('version')}/"
                require(str(v.get("downloadURL", "")).startswith(prefix), problems, f"{label}: downloadURL must be the GitHub release asset")
        if versions:
            top = versions[0]
            for key in ("version", "downloadURL", "size"):
                if key in app:
                    require(app[key] == top.get(key), problems, f"{name}: app {key} must match the newest version")
        if ipa_meta and name == ipa_meta["bundleIdentifier"] and versions:
            top = versions[0]
            require(top.get("version") == ipa_meta["version"], problems, f"{name}: version {top.get('version')} does not match IPA {ipa_meta['version']}")
            require(top.get("buildVersion") == str(ipa_meta["buildVersion"]), problems, f"{name}: buildVersion {top.get('buildVersion')} does not match IPA {ipa_meta['buildVersion']}")
            require(top.get("size") == ipa_meta["size"], problems, f"{name}: size {top.get('size')} does not match IPA {ipa_meta['size']}")
            require(top.get("sha256") == ipa_meta["sha256"], problems, f"{name}: sha256 does not match IPA")
            require(top.get("minOSVersion") == ipa_meta["minOSVersion"], problems, f"{name}: minOSVersion does not match IPA")
            if isinstance(perms, dict):
                missing_e = set(ipa_meta["entitlements"]) - set(perms.get("entitlements", []))
                missing_p = set(ipa_meta["privacy"]) - set(perms.get("privacy", {}))
                require(not missing_e, problems, f"{name}: entitlements missing {sorted(missing_e)}")
                require(not missing_p, problems, f"{name}: privacy missing {sorted(missing_p)}")
    if ipa_meta:
        require(ipa_meta["bundleIdentifier"] in ids, problems, f"IPA bundle {ipa_meta['bundleIdentifier']} is not in the source")
    if problems:
        raise SourceError("\n".join(problems))
    return True


def load_json(path):
    with open(path, "r", encoding="utf-8") as fh:
        return json.load(fh)


def write_json(path, data):
    text = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)


def main(argv):
    parser = argparse.ArgumentParser(prog="altstore_source")
    sub = parser.add_subparsers(dest="command", required=True)

    inspect = sub.add_parser("inspect")
    inspect.add_argument("ipa")
    inspect.add_argument("--expect-version")
    inspect.add_argument("--expect-build")
    inspect.add_argument("--expect-min-os")

    gen = sub.add_parser("generate")
    gen.add_argument("--ipa", required=True)
    gen.add_argument("--tag", required=True)
    gen.add_argument("--repo", required=True)
    gen.add_argument("--commit", required=True)
    gen.add_argument("--date")
    gen.add_argument("--notes")
    gen.add_argument("--previous")
    gen.add_argument("--icon")
    gen.add_argument("--screenshots-dir")
    gen.add_argument("--min-colors", type=int, default=1500)
    gen.add_argument("--out", required=True)

    val = sub.add_parser("validate")
    val.add_argument("source")
    val.add_argument("--ipa")
    val.add_argument("--repo")

    shot = sub.add_parser("check-screenshot")
    shot.add_argument("png")
    shot.add_argument("--min-colors", type=int, default=1500)

    args = parser.parse_args(argv)
    try:
        if args.command == "inspect":
            meta = read_ipa(args.ipa)
            check_ipa(meta, args.expect_version, args.expect_build, args.expect_min_os)
            print(json.dumps(meta, indent=2))
        elif args.command == "generate":
            meta = read_ipa(args.ipa)
            notes = ""
            if args.notes and os.path.exists(args.notes):
                with open(args.notes, "r", encoding="utf-8") as fh:
                    notes = plain_notes(fh.read())
            previous = load_json(args.previous) if args.previous and os.path.exists(args.previous) else None
            shots = screenshots_from_dir(args.screenshots_dir, args.repo, args.tag, args.min_colors) if args.screenshots_dir else None
            source = build_source(meta, args.repo, args.tag, args.commit, args.date, notes, previous, shots, args.icon)
            validate_source(source, meta, args.repo)
            write_json(args.out, source)
            print(json.dumps(source["apps"][0]["versions"][0], indent=2))
        elif args.command == "validate":
            source = load_json(args.source)
            meta = read_ipa(args.ipa) if args.ipa else None
            validate_source(source, meta, args.repo)
            print(f"{args.source} is a valid AltStore and Feather source")
        elif args.command == "check-screenshot":
            count = screenshot_color_count(args.png)
            print(count)
            if count < args.min_colors:
                return 1
    except SourceError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
