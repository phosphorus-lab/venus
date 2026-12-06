"""Check how Venus selects vitac from isolated toolchains."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def compiler(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text('#!/bin/sh\nprintf "%s\\n" "$0" > "$TRACE"\nexit 23\n')
    path.chmod(0o755)
    return path


with tempfile.TemporaryDirectory() as temp:
    work = Path(temp)
    venus = work / "venus"
    venus.mkdir()
    shutil.copy2(ROOT / "venus", venus / "venus")
    (venus / "venus.toml").write_text('[project]\nname = "test"\n[target.test]\nentry = "main.vita"\n')
    (venus / "main.vita").write_text('fn main() {}')
    tools = work / "bin"
    tools.mkdir()
    trace = work / "trace"
    env = dict(os.environ, PATH=str(tools), VITAC="", TRACE=str(trace))

    def expect(expected):
        trace.unlink(missing_ok=True)
        result = subprocess.run([venus / "venus", "check"], cwd=venus, env=env, capture_output=True, text=True)
        assert result.returncode == 23, result.stderr
        assert (venus / trace.read_text().strip()).resolve() == expected, (expected, trace.read_text())

    target = work / "vita" / "target"
    debug = compiler(target / "debug/vitac")
    expect(debug)
    release = compiler(target / "release/vitac")
    expect(release)
    release.chmod(0o644)
    expect(debug)
    release.chmod(0o755)
    debug.unlink()
    expect(release)
    installed = compiler(tools / "vitac")
    expect(installed)
    override = compiler(work / "explicit compiler")
    env["VITAC"] = str(override)
    expect(override)
