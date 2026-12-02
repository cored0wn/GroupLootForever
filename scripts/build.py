#!/usr/bin/env python3
"""Builds the addon zips of a release tag, one per build target.

    python3 scripts/build.py --tag v0.4.0 --out dist            every target
    python3 scripts/build.py --tag v0.4.0+wotlk.1 --out dist    only wotlk

The core (GroupLootForever.lua and the rest of the repo) is the same for every target.
A target is a folder targets/<name>/ with
  target.json   {"name": ..., "interface": "<TOC interface number>", "default": true|false}
  patches/      *.patch, applied in name order to the package with `git apply -p1`
                (paths as in the repo, a/GroupLootForever.lua), for what must differ
                for that target and does not belong in the core.
The build takes everything from the tag, so a tag is self-contained.

Tags: vX.Y.Z is a core release and builds every target at X.Y.Z. vX.Y.Z+<target>.<n> is
the n-th rebuild of one target (semver build metadata: same precedence as X.Y.Z); it is
refused unless the only files changed since vX.Y.Z are in targets/<target>/.

Zips: GroupLootForever-<version>[-<target>[.<n>]].zip, the default target without a suffix
(so the zip of the Forever target keeps the name release.ps1 gives it), each with the
folder GroupLootForever/ at the top.
"""
import argparse
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import zipfile

ADDON = "GroupLootForever"
TAG_RE = re.compile(r"^v(\d+\.\d+\.\d+)(?:\+([a-z0-9]+)\.(\d+))?$")
# In the repo, not in the package.
EXCLUDE = (".gitattributes", ".githooks/", ".github/", "AGENTS.md", "docs/", "release.ps1",
           "scripts/", "targets/", "tests/")
ROOT = pathlib.Path(__file__).resolve().parent.parent


class BuildError(Exception):
    pass


def parse_tag(tag):
    """(core version, target or None, revision or None)."""
    m = TAG_RE.match(tag)
    if not m:
        raise BuildError(f"tag {tag!r} is not vX.Y.Z or vX.Y.Z+<target>.<n>")
    core, target, rev = m.groups()
    return core, target, (int(rev) if rev else None)


def git(root, *args, text=True):
    p = subprocess.run(["git", "-C", str(root), *args], capture_output=True)
    if p.returncode:
        raise BuildError(f"git {' '.join(args)}: {p.stderr.decode(errors='replace').strip()}")
    return p.stdout.decode() if text else p.stdout


def tree(root, ref):
    """{path: bytes} of every file at `ref`."""
    names = git(root, "ls-tree", "-r", "-z", "--name-only", ref).split("\0")
    return {n: git(root, "show", f"{ref}:{n}", text=False) for n in names if n}


def load_targets(files):
    out = {}
    for path, data in files.items():
        m = re.fullmatch(r"targets/([^/]+)/target\.json", path)
        if m:
            cfg = json.loads(data)
            if cfg.get("name") != m.group(1):
                raise BuildError(f"{path}: name must be {m.group(1)!r}")
            if not re.fullmatch(r"\d+", str(cfg.get("interface", ""))):
                raise BuildError(f"{path}: interface must be a number")
            out[cfg["name"]] = cfg
    if not out:
        raise BuildError("no targets/<name>/target.json in the tag")
    return out


def zip_name(core, target, rev, default):
    name = f"{ADDON}-{core}"
    if target != default or rev:
        name += f"-{target}"
        if rev:
            name += f".{rev}"
    return name + ".zip"


def check_only_target_changed(root, core, tag, target):
    """A rebuild of one target may change nothing but targets/<target>/ since vX.Y.Z."""
    base = f"v{core}"
    try:
        git(root, "rev-parse", "--verify", "-q", f"refs/tags/{base}^{{commit}}")
    except BuildError:
        raise BuildError(f"{tag}: the core release tag {base} does not exist") from None
    changed = [n for n in git(root, "diff", "--name-only", base, f"refs/tags/{tag}").split("\n") if n]
    other = [n for n in changed if not n.startswith(f"targets/{target}/")]
    if other:
        raise BuildError(f"{tag} changes files outside targets/{target}/ since {base}: "
                         + ", ".join(other) + f". Release a new core version instead.")


def apply_patches(pkg, target, files):
    patches = sorted(p for p in files if re.fullmatch(rf"targets/{target}/patches/[^/]+\.patch", p))
    for p in patches:
        patch_file = pkg.parent / pathlib.Path(p).name
        patch_file.write_bytes(files[p])
        r = subprocess.run(["git", "apply", "-p1", "--whitespace=nowarn", str(patch_file)],
                           cwd=pkg, capture_output=True)
        if r.returncode:
            raise BuildError(f"{p} does not apply: {r.stderr.decode(errors='replace').strip()}")
    return patches


def set_toc(pkg, interface, version):
    toc = pkg / f"{ADDON}.toc"
    text = toc.read_text(encoding="utf-8")
    for key, value in (("Interface", interface), ("Version", version)):
        text, n = re.subn(rf"(?m)^## {key}:.*$", f"## {key}: {value}", text)
        if n != 1:
            raise BuildError(f"{toc.name} needs exactly one '## {key}:' line")
    toc.write_text(text, encoding="utf-8")


def write_zip(pkg, dest):
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(p for p in pkg.rglob("*") if p.is_file()):
            info = zipfile.ZipInfo(f"{ADDON}/{f.relative_to(pkg).as_posix()}", (2020, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, f.read_bytes())


def build(root, tag, out):
    root, out = pathlib.Path(root), pathlib.Path(out)
    core, only, rev = parse_tag(tag)
    files = tree(root, f"refs/tags/{tag}")
    targets = load_targets(files)
    if only:
        if only not in targets:
            raise BuildError(f"{tag}: no target {only!r} (have {', '.join(sorted(targets))})")
        check_only_target_changed(root, core, tag, only)
    default = next((n for n, c in targets.items() if c.get("default")), None)
    version = core + (f"+{only}.{rev}" if only else "")
    out.mkdir(parents=True, exist_ok=True)
    built = []
    for name in ([only] if only else sorted(targets)):
        with tempfile.TemporaryDirectory() as tmp:
            pkg = pathlib.Path(tmp) / ADDON
            for path, data in files.items():
                if not path.startswith(EXCLUDE) and path not in EXCLUDE:
                    (pkg / path).parent.mkdir(parents=True, exist_ok=True)
                    (pkg / path).write_bytes(data)
            patches = apply_patches(pkg, name, files)
            set_toc(pkg, targets[name]["interface"], version)
            dest = out / zip_name(core, name, rev, default)
            write_zip(pkg, dest)
        built.append(dest)
        print(f"{dest.name}: target {name}, Interface {targets[name]['interface']}, "
              f"version {version}, {len(patches)} patch(es)")
    return built


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--out", default="dist")
    ap.add_argument("--root", default=str(ROOT))
    a = ap.parse_args()
    try:
        build(a.root, a.tag, a.out)
    except BuildError as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
