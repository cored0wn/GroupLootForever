# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Tests scripts/build.py on a throwaway git repo made from this working tree, with real tags.
Run: uv run tests/test_build.py [-v]
"""
import importlib.util
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERBOSE = "-v" in sys.argv
spec = importlib.util.spec_from_file_location("build", ROOT / "scripts" / "build.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

SKIP = {".git", "dist", "__pycache__", ".venv"}


def git(repo, *args):
    subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t",
                    "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", *args],
                   check=True, capture_output=True)


def make_repo():
    """This working tree, committed and tagged v1.0.0, in a temp dir."""
    tmp = pathlib.Path(tempfile.mkdtemp())
    for p in ROOT.rglob("*"):
        rel = p.relative_to(ROOT)
        if p.is_file() and not SKIP.intersection(rel.parts):
            (tmp / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(p, tmp / rel)
    git(tmp, "init", "-q")
    git(tmp, "add", "-A")
    git(tmp, "commit", "-q", "-m", "core")
    git(tmp, "tag", "v1.0.0")
    return tmp


def commit_tag(repo, tag, **files):
    for path, text in files.items():
        f = repo / path.replace("__", "/")
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text, encoding="utf-8")
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "--allow-empty", "-m", tag)
    git(repo, "tag", tag)


def add_line_patch(repo, path, added, after=()):
    """A patch that adds `added` after line 1 of `path`, with the context git diff would give.
    `after`: lines a previous patch already added behind line 1."""
    lines = (repo / path).read_text(encoding="utf-8").splitlines()
    head, tail = lines[0], lines[1:4]
    before = [head, *after]
    body = "".join(f" {l}\n" for l in before) + f"+{added}\n" + "".join(f" {l}\n" for l in tail)
    return (f"--- a/{path}\n+++ b/{path}\n@@ -1,{len(before) + len(tail)} "
            f"+1,{len(before) + len(tail) + 1} @@\n" + body)


def names_of(paths):
    return sorted(p.name for p in paths)


def zip_files(z):
    with zipfile.ZipFile(z) as f:
        return {n: f.read(n).decode("utf-8", "replace") for n in f.namelist()}


def raises(fn, text):
    try:
        fn()
    except build.BuildError as e:
        assert text in str(e), str(e)
        return
    raise AssertionError("no BuildError")


CASES = []


def case(name):
    def deco(fn):
        CASES.append((name, fn))
        return fn
    return deco


@case("tags: core, target rebuild, and what is not a version")
def _():
    assert build.parse_tag("v1.2.3") == ("1.2.3", None, None)
    assert build.parse_tag("v1.2.3+wotlk.4") == ("1.2.3", "wotlk", 4)
    for bad in ("1.2.3", "v1.2", "v1.2.3-wotlk.1", "v1.2.3+wotlk", "v1.2.3+WotLK.1", "v1.2.3+wotlk.1.2"):
        raises(lambda: build.parse_tag(bad), "is not")


@case("zip names: the default target keeps the plain name release.ps1 gives it")
def _():
    n = build.zip_name
    assert n("1.0.0", "forever", None, "forever") == "GroupLootForever-1.0.0.zip"
    assert n("1.0.0", "wotlk", None, "forever") == "GroupLootForever-1.0.0-wotlk.zip"
    assert n("1.0.0", "wotlk", 2, "forever") == "GroupLootForever-1.0.0-wotlk.2.zip"
    assert n("1.0.0", "forever", 1, "forever") == "GroupLootForever-1.0.0-forever.1.zip"


@case("a core tag builds every target: own Interface, the tag's version, the same core")
def _():
    repo = make_repo()
    out = repo / "dist"
    built = build.build(repo, "v1.0.0", out)
    assert names_of(built) == ["GroupLootForever-1.0.0-wotlk.zip", "GroupLootForever-1.0.0.zip"], built
    f = zip_files(out / "GroupLootForever-1.0.0.zip")
    w = zip_files(out / "GroupLootForever-1.0.0-wotlk.zip")
    assert "## Interface: 16001" in f["GroupLootForever/GroupLootForever.toc"]
    assert "## Interface: 30300" in w["GroupLootForever/GroupLootForever.toc"]
    for z in (f, w):
        assert "## Version: 1.0.0\n" in z["GroupLootForever/GroupLootForever.toc"]
    assert f["GroupLootForever/GroupLootForever.lua"] == w["GroupLootForever/GroupLootForever.lua"]
    assert (ROOT / "GroupLootForever.lua").read_text(encoding="utf-8") == f["GroupLootForever/GroupLootForever.lua"]


@case("the package has the addon only: no tests, scripts, targets, workflows, docs")
def _():
    repo = make_repo()
    build.build(repo, "v1.0.0", repo / "dist")
    for z in (repo / "dist").glob("*.zip"):
        bad = [n for n in zip_files(z) if not n.startswith("GroupLootForever/")
               or any(s in n for s in ("tests/", "scripts/", "targets/", ".github", "docs/", "AGENTS", "release.ps1"))]
        assert not bad, bad
        assert "GroupLootForever/GroupLootForever.lua" in zip_files(z)
        assert "GroupLootForever/Media/icon.tga" in zip_files(z)


@case("a target patch is applied to that target's zip only, in name order")
def _():
    repo = make_repo()
    first = (repo / "GroupLootForever.lua").read_text(encoding="utf-8").splitlines()[0]
    patch = add_line_patch(repo, "GroupLootForever.lua", "-- wotlk patch 1")
    patch2 = add_line_patch(repo, "GroupLootForever.lua", "-- wotlk patch 2", after=["-- wotlk patch 1"])
    commit_tag(repo, "v1.1.0", **{"targets__wotlk__patches__0002-b.patch": patch2,
                                  "targets__wotlk__patches__0001-a.patch": patch})
    out = repo / "dist"
    build.build(repo, "v1.1.0", out)
    w = zip_files(out / "GroupLootForever-1.1.0-wotlk.zip")["GroupLootForever/GroupLootForever.lua"]
    f = zip_files(out / "GroupLootForever-1.1.0.zip")["GroupLootForever/GroupLootForever.lua"]
    assert w.splitlines()[:3] == [first, "-- wotlk patch 1", "-- wotlk patch 2"], w.splitlines()[:3]
    assert "wotlk patch" not in f


@case("a patch that does not apply fails the build, naming the patch")
def _():
    repo = make_repo()
    commit_tag(repo, "v1.1.0", **{"targets__wotlk__patches__0001-bad.patch":
        "--- a/GroupLootForever.lua\n+++ b/GroupLootForever.lua\n@@ -1 +1 @@\n-nothing like it\n+x\n"})
    raises(lambda: build.build(repo, "v1.1.0", repo / "dist"), "0001-bad.patch does not apply")


@case("a rebuild of one target: only that zip, version with build metadata")
def _():
    repo = make_repo()
    commit_tag(repo, "v1.0.0+wotlk.1", **{"targets__wotlk__patches__0001-x.patch":
        add_line_patch(repo, "README.md", "wotlk")})
    out = repo / "dist"
    built = build.build(repo, "v1.0.0+wotlk.1", out)
    assert names_of(built) == ["GroupLootForever-1.0.0-wotlk.1.zip"], built
    z = zip_files(built[0])
    assert "## Version: 1.0.0+wotlk.1\n" in z["GroupLootForever/GroupLootForever.toc"]
    assert "## Interface: 30300" in z["GroupLootForever/GroupLootForever.toc"]
    assert z["GroupLootForever/README.md"].splitlines()[1] == "wotlk"


@case("a rebuild that changes the core, or another target, is refused")
def _():
    repo = make_repo()
    commit_tag(repo, "v1.0.0+wotlk.1", **{"GroupLootForever.lua": "-- changed\n"})
    raises(lambda: build.build(repo, "v1.0.0+wotlk.1", repo / "dist"), "outside targets/wotlk/")
    repo = make_repo()
    commit_tag(repo, "v1.0.0+wotlk.1", **{"targets__forever__target.json":
        '{"name": "forever", "interface": "16002", "default": true}'})
    raises(lambda: build.build(repo, "v1.0.0+wotlk.1", repo / "dist"), "targets/forever/target.json")


@case("a rebuild without its core tag, for an unknown target, or a repo without targets: refused")
def _():
    repo = make_repo()
    raises(lambda: build.build(repo, "v1.0.0+wotlk.1", repo / "dist"), "v1.0.0+wotlk.1")  # no such tag
    commit_tag(repo, "v2.0.0+wotlk.1")
    raises(lambda: build.build(repo, "v2.0.0+wotlk.1", repo / "dist"), "core release tag v2.0.0 does not exist")
    commit_tag(repo, "v1.0.0+vanilla.1")
    raises(lambda: build.build(repo, "v1.0.0+vanilla.1", repo / "dist"), "no target 'vanilla'")


@case("a target.json whose name or interface is wrong is refused")
def _():
    repo = make_repo()
    commit_tag(repo, "v1.1.0", **{"targets__wotlk__target.json": '{"name": "other", "interface": "30300"}'})
    raises(lambda: build.build(repo, "v1.1.0", repo / "dist"), "name must be 'wotlk'")
    commit_tag(repo, "v1.2.0", **{"targets__wotlk__target.json": '{"name": "wotlk", "interface": "x"}'})
    raises(lambda: build.build(repo, "v1.2.0", repo / "dist"), "interface must be a number")


@case("building twice gives the same bytes")
def _():
    repo = make_repo()
    a = build.build(repo, "v1.0.0", repo / "a")
    b = build.build(repo, "v1.0.0", repo / "b")
    assert [p.read_bytes() for p in a] == [p.read_bytes() for p in b]


failed = 0
for name, fn in CASES:
    try:
        fn()
        if VERBOSE:
            print("ok  ", name)
    except Exception as e:  # noqa: BLE001
        failed += 1
        print("FAIL", name, "-", repr(e))
print("ALL OK" if not failed else f"{failed} FAILED")
sys.exit(1 if failed else 0)
