"""Build the official declaration index, release assets and optional offline tree."""

import argparse
import hashlib
import io
import json
import re
import shutil
import stat
import time
import urllib.request
import zipfile
from pathlib import Path

ID = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}")
RESERVED = re.compile(r"(con|prn|aux|nul|com\d|lpt\d)(\.|$)", re.I)
CREDIT = re.compile(r"(readme|licen[cs]e|notice|copying)[.\w-]*", re.I)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def tree(files):
    return sha("".join(f"{sha(data)}  {name}\n" for name, data in sorted(files.items())).encode())


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + "\n").replace("\n", "\r\n").encode()


def version(value):
    if not re.fullmatch(r"\d{1,6}\.\d{1,6}\.\d{1,6}", value):
        raise ValueError(f"Invalid server version {value}")
    return tuple(map(int, value.split(".")))


def package_id(name):
    if not ID.fullmatch(name) or name.endswith(".") or RESERVED.match(name):
        raise ValueError(f"Invalid package or release name {name}")
    return name


def split_globals(config, files):
    path = "library/pl/init.lua"
    lines = files[path].decode("utf-8").splitlines(keepends=True)
    exports = [line for line in lines if re.fullmatch(r"(\w+) = require 'pl\.\1'", line.strip())]
    if len(exports) != 36:
        raise ValueError("Check the Penlight globals against the new declarations")
    files[path] = "".join(line for line in lines if line not in exports).encode()
    files["features/globals/pl-globals.lua"] = ("---@meta\n\n" + "".join(exports)).encode()
    config.setdefault("features", {})["globals"] = {
        "type": "boolean", "default": False, "library": ["features/globals"],
    }


def contents(path, item):
    if not (path / "library").is_dir():
        raise ValueError(f"Missing library directory in {path}")
    files = {"config.json": (path / "config.json").read_bytes()}
    for file in (path / "library").rglob("*"):
        if file.is_symlink():
            raise ValueError(f"Symbolic link in declarations: {file}")
        if file.is_file() and file.suffix.lower() == ".lua":
            files[file.relative_to(path).as_posix()] = file.read_bytes()
    if len(files) == 1:
        raise ValueError(f"No Lua declarations in {path}")
    if item and tree(files) != item["after"]:
        raise ValueError(f"Stale migration or content mismatch: {path.name}")
    config = json.loads(files["config.json"].decode("utf-8-sig"))
    settings = config.get("settings", {})
    dependencies = list(config.get("dependencies", []))
    for entry in settings.pop("Lua.workspace.library", []):
        match = re.fullmatch(r"\$\{addons\}/([^/]+)/library/?", entry)
        if match and match[1] not in dependencies:
            dependencies.append(match[1])
    if item and sorted(item["dependencies"]) != sorted(dependencies):
        raise ValueError(f"Unexpected dependencies for {path.name}")
    if dependencies:
        config["dependencies"] = sorted(map(package_id, dependencies))
    if path.name == "penlight" and "globals" not in config.get("features", {}):
        split_globals(config, files)
    for file in (path / "features").rglob("*.lua"):
        if file.is_symlink():
            raise ValueError(f"Symbolic link in declarations: {file}")
        files[file.relative_to(path).as_posix()] = file.read_bytes()
    for file in path.iterdir():
        if file.is_file() and CREDIT.fullmatch(file.name):
            files[file.name] = file.read_bytes()
    files["config.json"] = json_bytes(config)
    return config, files


def archive(files):
    if len(files) > 16384 or sum(map(len, files.values())) > 64 * 1024 ** 2:
        raise ValueError("Package exceeds extraction limits")
    stream = io.BytesIO()
    seen = set()
    with zipfile.ZipFile(stream, "w", allowZip64=False) as output:
        for name, data in sorted(files.items()):
            if (name.lower() in seen or len(data) > 16 * 1024 ** 2 or len(name.encode()) > 4096
                    or re.search(r'[\\\x00-\x1f:*?"<>|]', name)
                    or any(not part or part.endswith((".", " ")) or RESERVED.match(part) for part in name.split("/"))):
                raise ValueError(f"Invalid declaration member {name}")
            seen.add(name.lower())
            info = zipfile.ZipInfo(name)
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            output.writestr(info, data, zipfile.ZIP_DEFLATED, compresslevel=9)
    if stream.tell() > 32 * 1024 ** 2:
        raise ValueError("Package exceeds download limit")
    return stream.getvalue()


def load(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def build(args):
    package_id(args.release)
    version(args.minimum)
    prior = load(args.previous) if args.previous else {}
    index = {"format": 1, "packages": prior.get("packages", {}), "descriptions": prior.get("descriptions", {})}
    items = {i["name"]: i for i in load(args.manifest)} if args.manifest else {
        d.name: None for d in args.source.iterdir() if (d / "config.json").is_file()
    }
    if not items or len(set(name.lower() for name in items)) != len(items):
        raise ValueError("Empty package set or duplicate names")
    args.output.mkdir(parents=True, exist_ok=True)
    for name, item in sorted(items.items()):
        package_id(name)
        config, files = contents(args.source / name, item)
        data = archive(files)
        history = index["packages"].setdefault(name, [])
        previous = history[-1] if history else {}
        content = tree(files)
        if previous.get("content") == content and previous["minimum"] == args.minimum:
            if sha(data) != previous["sha256"]:
                raise ValueError(f"Rebuild {name} with the same ZIP compressor as the prior release")
        else:
            if any(x["release"] == args.release for x in history):
                raise ValueError(f"Use a new release tag for changed package {name}")
            history.append({
                "revision": previous.get("revision", 0) + 1, "release": args.release,
                "minimum": args.minimum, "size": len(data), "sha256": sha(data),
                "content": content, "dependencies": config.get("dependencies", []),
            })
        title = config.get("name")
        if isinstance(title, str) and title != name:
            index["descriptions"][name] = " ".join(title.split())
        else:
            index["descriptions"].pop(name, None)
        (args.output / f"{name}.zip").write_bytes(data)
    for name, history in index["packages"].items():
        for record in history:
            if any(dep not in index["packages"] or name == dep for dep in record["dependencies"]):
                raise ValueError(f"Unknown declaration dependency for {name}")
    (args.output / "index.json").write_bytes(json_bytes(index))
    return index


def search_entry(name, path, descriptions):
    info = descriptions.get(name, {}).copy()
    symbols = set(info.pop("aliases", "").split())
    info["sha256"] = sha(path.read_bytes())
    with zipfile.ZipFile(path) as package:
        config = json.loads(package.read("config.json").decode("utf-8-sig"))
        info["features"] = config.get("features", {})
        if isinstance(config.get("description"), str):
            info["en"] = config["description"]
        if isinstance(config.get("tags"), list):
            info["tags"] = [tag for tag in config["tags"] if isinstance(tag, str)]
        for filename in package.namelist():
            if not filename.endswith(".lua"):
                continue
            source = package.read(filename).decode("utf-8-sig")
            module = filename.removeprefix("library/").removesuffix(".lua").removesuffix("/init").replace("/", ".")
            meta = re.search(r"^---@meta[ \t]+([\w.]+)[ \t]*\r?$", source, re.M)
            if meta:
                module = meta[1]
            export = re.search(r"^return[ \t]+([\w.]+)[ \t]*\r?$", source, re.M)
            if export or meta:
                symbols.add(module)
            for symbol in re.findall(r"^[ \t]*function[ \t]+([\w.:]+)\s*\(", source, re.M):
                if export and symbol.startswith(export[1] + ".") and not module.startswith("features."):
                    symbols.add(module + symbol[len(export[1]):])
                if not symbol.startswith(("m.", "M.")):
                    symbols.add(symbol)
            symbols.update(re.findall(r"^---@class[ \t]+([\w.]+)", source, re.M))
            for field in re.findall(r"^---@field[ \t]+(\w+)\??[ \t]+(?:async )?fun[(<]", source, re.M):
                symbols.add(module + "." + field if module == name else field)
    info["apis"] = " ".join(sorted(symbols, key=lambda symbol: (len(symbol), symbol)))
    return info


def download_archive(name, record):
    url = f"https://github.com/LuaLS/LLS-Addons/releases/download/{package_id(record['release'])}/{package_id(name)}.zip"
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                if not response.url.startswith("https://"):
                    raise ValueError(f"Invalid download URL for {name}")
                data = response.read(record["size"] + 1)
        except OSError:
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)
            continue
        if len(data) != record["size"] or sha(data) != record["sha256"]:
            raise ValueError(f"Invalid declaration archive for {name}")
        return data


def bundle(args, index):
    target = args.bundle
    current = version((target / "VERSION").read_text().strip().split("-")[0])
    folder = target / "addons"
    if folder.exists() and any(folder.iterdir()):
        raise ValueError(f"Use a clean bundle destination: {folder}")
    chosen = {}
    for name, history in sorted(index["packages"].items()):
        package_id(name)
        record = next((r for r in reversed(history) if version(r["minimum"]) <= current), None)
        if not record:
            continue
        path = args.output / f"{name}.zip"
        if not path.is_file() or sha(path.read_bytes()) != record["sha256"]:
            path = args.output / package_id(record["release"]) / f"{name}.zip"
        if not path.is_file() or sha(path.read_bytes()) != record["sha256"]:
            if not args.download:
                raise ValueError(f"Missing verified {name} from {record['release']} for target LuaLS")
            data = download_archive(name, record)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        chosen[name] = path
    folder.mkdir(exist_ok=True)
    for name, path in chosen.items():
        shutil.copyfile(path, folder / f"{name}.zip")
    (target / "script/addon").mkdir(parents=True, exist_ok=True)
    (target / "script/addon/index.json").write_bytes(json_bytes(index))
    descriptions = load(Path(__file__).with_name("addon-descriptions.json"))
    details = {name: search_entry(name, path, descriptions) for name, path in chosen.items()}
    (target / "script/addon/search.json").write_bytes(json_bytes(details))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Directory of expanded declaration packages")
    parser.add_argument("--manifest", type=Path, help="LLS-Addons migration manifest for content verification")
    parser.add_argument("--output", type=Path, required=True, help="Directory for index.json and per-package assets")
    parser.add_argument("--release", help="Immutable GitHub release tag for changed packages")
    parser.add_argument("--minimum", help="Minimum compatible LuaLS version for this set")
    parser.add_argument("--previous", type=Path, help="Previous release index with historical revisions")
    parser.add_argument("--bundle", type=Path, help="Staged LuaLS installation with a VERSION file")
    parser.add_argument("--download", action="store_true", help="Fetch missing official archives when bundling")
    args = parser.parse_args()
    if args.download and not args.bundle:
        parser.error("--download requires --bundle")
    if args.source:
        if not args.release or not args.minimum:
            parser.error("--source requires --release and --minimum")
        index = build(args)
    elif args.bundle:
        index = load(args.output / "index.json")
    else:
        parser.error("provide --source or --bundle")
    if args.bundle:
        bundle(args, index)
    print(f"{len(index['packages'])} packages in {args.output / 'index.json'}")


if __name__ == "__main__":
    main()
