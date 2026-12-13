"""Run with python3 -I docs/examples/WorkspaceSyncProbe.py on a Mac with venv.

An offline experiment. Both workspaces use this Mac's Python, different virtual
environments, and a small dependency we author below. No iOS, CloudKit or VM.
Only these test fixtures are run. Never import or run arbitrary synced content.
"""
import base64
import hashlib
import io
import json
import platform
import subprocess
import tempfile
import venv
import zipfile
from pathlib import Path


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False).encode()


def make_wheel():
    """Generate one pure Python wheel locally. No package registry required."""
    info = "lesson_tools-1.0.dist-info"
    files = {
        "lesson_tools.py": b"def count_words(line):\n    return len(line.split())\n",
        info + "/METADATA": b"Metadata-Version: 2.1\nName: lesson-tools\nVersion: 1.0\n",
        info + "/WHEEL": b"Wheel-Version: 1.0\nGenerator: probe\nRoot-Is-Purelib: true\nTag: py3-none-any\n",
    }
    record = info + "/RECORD"
    rows = []
    for name, data in files.items():
        sha = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
        rows.append(f"{name},sha256={sha},{len(data)}\n")
    files[record] = ("".join(rows) + record + ",,\n").encode()
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        for name, data in files.items():
            archive.writestr(zipfile.ZipInfo(name), data)
    return buffer.getvalue()


WHEEL = "deps/lesson_tools-1.0-py3-none-any.whl"
RUNTIME = encode({"interpreter": platform.python_implementation(),
                  "version": platform.python_version(), "profile": "lesson-1"})
CODE = b"""from pathlib import Path
import json
from lesson_tools import count_words
state = Path("checkpoint.json")
counts = json.loads(state.read_text())
lines = json.loads(Path("lines.json").read_text())
if len(counts) < len(lines):
    counts.append(count_words(lines[len(counts)]))
    tmp = state.with_suffix(".tmp")
    tmp.write_text(json.dumps(counts))
    tmp.replace(state)
print(json.dumps(counts))
"""
wheel = make_wheel()
fixtures = {
    WHEEL: wheel, "runtime.json": RUNTIME, "src/lesson.py": CODE,
    "requirements.lock": f"lesson-tools==1.0 --hash=sha256:{digest(wheel)}\n".encode(),
    "lines.json": encode(["Focus on one thing.", "Try again."]),
    "checkpoint.json": encode([]),
}


def materialize(directory, files):
    # Use the test's exact allowlist, never a path supplied by a remote manifest.
    directory.mkdir()
    for name in fixtures:
        target = directory / name
        target.parent.mkdir(exist_ok=True)
        target.write_bytes(files[name])


def run_step(directory):
    # This demonstration only executes the bundled test program and dependency.
    for name in fixtures.keys() - {"checkpoint.json"}:
        if (directory / name).read_bytes() != fixtures[name]:
            raise ValueError("untrusted fixture")
    env = directory / ".venv"
    venv.EnvBuilder(with_pip=True).create(env)
    python = str(env / "bin/python")
    subprocess.run([python, "-I", "-B", "-m", "pip", "--isolated",
                    "--disable-pip-version-check", "--no-cache-dir", "install",
                    "--quiet", "--no-index", "--no-deps", "--require-hashes",
                    "--find-links", "deps", "-r", "requirements.lock"],
                   cwd=directory, check=True)
    result = subprocess.check_output([python, "-I", "-B", "src/lesson.py"], cwd=directory)
    return json.loads(result)


class Versions:
    """In-memory immutable objects plus a conditional current-version update."""
    def __init__(self):
        self.objects = {}
        self.head = None

    def publish(self, directory, parent):
        changes = []
        manifest = {}
        for name in fixtures:
            data = (directory / name).read_bytes()
            key = digest(data)
            manifest[name] = key
            if key not in self.objects:
                self.objects[key] = data
                changes.append(name)
        version = encode({"parent": parent, "files": manifest})
        key = digest(version)
        self.objects[key] = version
        if self.head != parent:
            return key, changes, False  # Keep the version as a separate branch.
        self.head = key
        return key, changes, True

    def read(self, key):
        data = self.objects.get(key)
        if data is None or digest(data) != key:
            raise ValueError("missing or damaged object")
        return data

    def restore(self, version, directory, runtime=RUNTIME):
        manifest = json.loads(self.read(version))["files"]
        if manifest.keys() != fixtures.keys():
            raise ValueError("unexpected paths")
        files = {name: self.read(key) for name, key in manifest.items()}
        if files["runtime.json"] != runtime:
            raise ValueError("runtime unavailable")
        materialize(directory, files)


def verify():
    with tempfile.TemporaryDirectory(prefix="workspace-continuity-") as tmp:
        a, b = Path(tmp) / "A", Path(tmp) / "B"
        store = Versions()
        materialize(a, fixtures)
        (a / ".env").write_text("DUMMY=excluded")
        first_result = run_step(a)
        v1, changed, published = store.publish(a, None)
        assert first_result == [4] and published and set(changed) == fixtures.keys()
        print(f"PASS · A 完成第 1 句，快照包含 {len(changed)} 个文件")

        for reason in ("missing or damaged object", "runtime unavailable"):
            if reason.startswith("missing"):
                store.objects[digest(wheel)] = b"incomplete"
            try:
                store.restore(v1, b, runtime=RUNTIME if reason.startswith("missing") else b"other")
            except ValueError as error:
                assert str(error) == reason and not b.exists()
            else:
                raise AssertionError(reason)
            store.objects[digest(wheel)] = wheel
        print("PASS · 内容损坏或运行时不匹配时不会启用残缺环境")

        store.restore(v1, b)
        assert not (b / ".venv").exists() and not (b / ".env").exists()
        second_result = run_step(b)
        v2, changed, published = store.publish(b, v1)
        assert second_result == [4, 2] and published and changed == ["checkpoint.json"]
        print("PASS · B 离线重建依赖，从第 2 句继续，仅增加 1 个内容对象和新版清单")

        (a / "lines.json").write_bytes(encode(["Focus on one thing.", "Read aloud."]))
        branch, _, published = store.publish(a, v1)
        assert not published and store.head == v2 and branch != v2
        for version, last_line in [(v2, "Try again."), (branch, "Read aloud.")]:
            copy = Path(tmp) / version
            store.restore(version, copy)
            assert json.loads((copy / "lines.json").read_bytes())[-1] == last_line
        print("PASS · A 的离线修改未覆盖 B，两份版本均可恢复")


if __name__ == "__main__":
    verify()
