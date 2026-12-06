"""Exercise the interactive build display with a real terminal and a slow compiler."""
import errno
import fcntl
import os
from pathlib import Path
import pty
import re
import shutil
import struct
import subprocess
import tempfile
import termios


VENUS = Path(__file__).resolve().parents[1] / "venus"


def terminal_command(project, env, command, columns=72):
    master, slave = pty.openpty()
    try:
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, columns, 0, 0))
        child = subprocess.Popen(command, cwd=project, env=env,
                                 stdout=slave, stderr=slave)
    finally:
        os.close(slave)
    chunks = []
    try:
        while True:
            try:
                data = os.read(master, 8192)
            except OSError as error:
                if error.errno == errno.EIO:
                    break
                raise
            if not data:
                break
            chunks.append(data)
    finally:
        os.close(master)
    return child.wait(), b"".join(chunks)


def terminal_build(project, env, *args, columns=72):
    return terminal_command(project, env, [VENUS, "build", *args], columns)


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    env = dict(os.environ, TERM="xterm", NO_COLOR="", PATH=f"{VENUS.parent}:{os.environ['PATH']}")
    code, output = terminal_command(root, env, ["venus", "new", "eous"])
    assert code == 0 and b"\x1b[1;96m" in output, output
    assert b"Application" in output and b"v0.0.1" in output and b"src/main.vita" in output
    assert output.endswith(b"  cd eous\r\n  venus run\r\n"), output

    main = root / "eous/src/main.vita"
    main.write_text("// existing source\n")
    code, output = terminal_command(root, env, ["venus", "new", "eous"])
    assert code == 1 and b"\x1b[1;93m" in output and b"Already exists" in output, output
    assert b"venus.toml" in output and output.endswith(b"  cd eous\r\n  venus check\r\n"), output
    assert main.read_text() == "// existing source\n"
    code, output = terminal_command(root, dict(env, NO_COLOR="1"), ["venus", "new", "eous"])
    assert code == 1 and b"\x1b" not in output, output

    (root / "folder").mkdir()
    (root / "taken").write_text("keep")
    for name, detail in [("folder", b"directory is already in use"), ("taken", b"file uses this name")]:
        result = subprocess.run([VENUS, "new", name], cwd=root, capture_output=True, env=env)
        assert result.returncode == 1 and not result.stdout
        assert detail in result.stderr and b"venus check" not in result.stderr and b"\x1b" not in result.stderr
    assert (root / "taken").read_text() == "keep"

    (root / "Dev's Space").mkdir()
    code, output = terminal_command(root, dict(env, NO_COLOR="1"),
                                    [VENUS, "new", "--lib", "Dev's Space/math"])
    assert code == 0 and b"\x1b" not in output and b"src/lib.vita" in output, output
    commands = output.decode().splitlines()[-2:]
    assert commands[-1].endswith(" check"), commands
    subprocess.run(["sh", "-ec", "\n".join(commands)], cwd=root, env=env, check=True)

    result = subprocess.run([VENUS, "new", "plain"], cwd=root, capture_output=True, check=True)
    assert result.stdout == b"Created plain\n" and not result.stderr


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    compiler = root / "compiler"
    compiler.write_text('#!/bin/sh\nsleep "${FRAME_DELAY:-0.26}"\nif [ -n "$FAIL" ]; then\n'
                        '  printf "compiler error\\n  source location\\n" >&2\n  exit 9\nfi\n')
    compiler.chmod(0o755)
    env = dict(os.environ, TERM="xterm", LC_ALL="C.UTF-8", NO_COLOR="1", VITAC=str(compiler))
    for name in ["alpha", "beta"]:
        project = root / name
        (project / "src").mkdir(parents=True)
        (project / "src/lib.vita").write_text("@fn value() -> i32 { 1 }\n")
        version = 'version = "1.2.3"\n' if name == "alpha" else ""
        (project / "venus.toml").write_text(
            f'[project]\nname = "{name}"\n{version}[lib]\nsource_dir = "src"\n')
    (root / "venus.toml").write_text('[workspace.members]\nalpha = "alpha"\nbeta = "beta"\n')

    code, output = terminal_build(root, dict(env, FRAME_DELAY="1.2"))
    assert code == 0, output
    prefix = "Orbiting  " + "alpha".ljust(12) + "  "
    frames = re.findall(re.escape(prefix) + "(.)" + "┄" * 16 + "  0/2", output.decode())
    assert "".join(frames[:9]) == "🌑🌒🌓🌔🌕🌖🌗🌘🌑", frames
    # Adjacent idle frames overwrite the same row without first clearing it.
    start = (prefix + "🌑" + "┄" * 16 + "  0/2").encode()
    following = (prefix + "🌒").encode()
    assert start + b"\x1b[K\r" + following in output, output
    halfway = "Orbiting  " + "beta".ljust(12) + "  " + "━" * 8 + "🌑" + "┄" * 8 + "  1/2"
    assert halfway.encode() in output, output
    duration = re.search(rb"Ready debug .*2/2 targets .*?([0-9.]+)(ms|s)\r\n", output)
    assert duration and float(duration[1]) * (1 if duration[2] == b"ms" else 1000) >= 500, output
    code, ascii_output = terminal_build(root, dict(env, LC_ALL="C"), "alpha")
    assert code == 0 and b"| Orbiting  alpha" in ascii_output and b"/ Orbiting  alpha" in ascii_output, ascii_output
    assert b"Ready debug" in output and b"2/2 targets" in output, output
    assert b".o" not in output and b"\x1b[36m" not in output, output

    code, output = terminal_build(root / "alpha", env, "--release", columns=20)
    assert code == 0 and b"alpha" in output and b"  0/1" not in output and b"Ready release" in output, output

    code, output = terminal_build(root, dict(env, FAIL="1"), "beta")
    assert code == 9 and b"compiler error\r\n  source location\r\n" in output, output
    assert b"Ready" not in output, output

    result = subprocess.run([VENUS, "build"], cwd=root, env=env, check=True, capture_output=True)
    assert result.stdout.splitlines() == [
        os.fsencode(root / "build/debug" / f"{name}.o") for name in ["alpha", "beta"]]
    assert not result.stderr, result.stderr

    code, output = terminal_build(root, dict(env, TERM="dumb"), "beta")
    assert code == 0 and b"beta.o" in output and b"\x1b" not in output, output

    # A real compiler reports work per unit. Completed lines survive subsequent frames.
    real = dict(env, VITAC=os.environ.get("VITAC", ""))
    code, cold = terminal_build(root, real)
    assert code == 0, cold
    assert cold.index(b"Built alpha v1.2.3 (alpha)\r\n") < cold.index(b"Orbiting  beta") < cold.index(b"Built beta (beta)\r\n"), cold
    code, warm = terminal_build(root, real)
    assert code == 0 and b"Built " not in warm, warm
    assert b"Steady alpha v1.2.3 (alpha)\r\n" in warm and b"Steady beta (beta)\r\n" in warm, warm
    (root / "beta/src/lib.vita").write_text("@fn value() -> i32 { 2 }\n")
    code, changed = terminal_build(root, real)
    assert code == 0 and b"Steady alpha v1.2.3 (alpha)\r\n" in changed and b"Built beta (beta)\r\n" in changed, changed

    code, single = terminal_build(root / "alpha", real, "--release")
    assert code == 0 and b"Built alpha v1.2.3 (alpha)" in single, single

    assert b"  1/1" in single, single
    assert re.search(rb"(?:^|\r|\x1b\[2K)   Built alpha", single), single
    assert re.search(rb"(?:^|\n|\r|\x1b\[2K)   Ready release", single), single

    # This application has multiple compiler units inside its only Venus target.
    app = root / "orbit"
    subprocess.run([VENUS, "new", app], env=real, check=True, capture_output=True)
    with (app / "venus.toml").open("a") as manifest:
        manifest.write('\n[dependencies]\nalpha = "../alpha"\n')
    (app / "src/main.vita").write_text("#alpha; fn main() { print(alpha::value()); }")
    # Hold the linker long enough for the relay to sample the penultimate step.
    bin_dir = root / "tools"
    bin_dir.mkdir()
    clang = bin_dir / "clang"
    clang.write_text('#!/bin/sh\ncase " $* " in *" -o "*"artifact"*) sleep 0.3; '
                     'if [ -n "$FAIL_LINK" ]; then exit 8; fi;; esac\nexec "$REAL_CLANG" "$@"\n')
    clang.chmod(0o755)
    delayed = dict(real, PATH=f"{bin_dir}:{real['PATH']}", REAL_CLANG=shutil.which("clang"))
    code, built = terminal_build(app, delayed)
    counts = [(int(d), int(t)) for d, t in re.findall(rb"  (\d+)/(\d+)\x1b", built)]
    assert code == 0 and counts, built
    total = counts[-1][1]
    assert total > 1 and counts[-1] == (total, total), built
    assert all(t == total for _, t in counts) and [d for d, _ in counts] == sorted(d for d, _ in counts), built
    assert (total - 1, total) in counts, built
    code, hit = terminal_build(app, delayed)
    assert code == 0 and b"Steady " in hit and f"  {total}/{total}".encode() in hit, hit

    (app / "build/debug/orbit").unlink()
    code, failed = terminal_build(app, dict(delayed, FAIL_LINK="1"))
    assert code != 0 and b"Ready" not in failed and f"  {total}/{total}".encode() not in failed, failed

    code, shared = terminal_build(root / "alpha/src", real)
    assert code == 0 and b"Steady alpha v1.2.3 (alpha)" in shared, shared
    assert not (root / "alpha/build").exists()

    # Color only the status word, including when vitac writes through the progress pipe.
    colored = dict(real, NO_COLOR="")
    (root / "alpha/src/lib.vita").write_text("@fn value() -> i32 { 3 }\n")
    (root / "build/debug/beta.o").unlink()
    code, palette = terminal_build(root, colored)
    assert code == 0, palette
    assert b"\x1b[1;92mBuilt\x1b[0m alpha v1.2.3 (alpha)" in palette, palette
    assert b"\x1b[1;93mReused\x1b[0m beta (beta)" in palette, palette
    assert b"\x1b[1;92mReady\x1b[0m debug" in palette, palette
    # Strip terminal controls and measure the first content column in mixed-status output.
    for log in (changed, palette, built):
        plain = re.sub(rb"\x1b\[[0-9;]*[A-Za-z]", b"", log)
        rows = re.findall(rb"(?:^|[\r\n])( +(Built|Reused|Steady|Linked|Ready) +)(?=\S)", plain)
        assert len({status for _, status in rows}) >= 3, rows
        assert {len(prefix) for prefix, _ in rows} == {9}, rows
    code, cached = terminal_build(root, colored)
    assert code == 0 and b"\x1b[1;96mSteady\x1b[0m alpha" in cached, cached
    assert not re.search(rb"\x1b\[[0-9;]+m", cold + warm), (cold, warm)

    # A child may complete a unit long before its target finishes linking.
    compiler.write_text('#!/bin/sh\nprintf "    Built dep" >&2\nsleep 0.18\n'
                        'printf "endency\\n" >&2\nsleep 0.27\n')
    code, resumed = terminal_build(root / "alpha", env)
    assert code == 0, resumed
    after_log = resumed.split(b"Built dependency\r\n", 1)[1]
    assert after_log.index(b"Orbiting") < after_log.index(b"Ready"), resumed

    code, cleaned = terminal_command(root / "alpha", colored, [VENUS, "clean"])
    assert code == 0 and "\x1b[1;92m✦ Cleaned\x1b[0m ../build/".encode() in cleaned, cleaned
    assert re.search(r"  debug · release · (?:\d+ms|\d+\.\d{2}s)\r\n", cleaned.decode()), cleaned
    code, empty = terminal_command(root, real, [VENUS, "clean"])
    assert code == 0 and empty.decode().splitlines() == ["✦ Already clean"], empty

print("Venus terminal progress tests passed")
