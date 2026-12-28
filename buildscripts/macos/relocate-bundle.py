"""Make macdeployqt's output independent of the build machine."""

import subprocess
import sys
from pathlib import Path


SYSTEM = ("/System/Library/", "/usr/lib/")
MACHO = (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf")


def load_commands(binary):
    command = ""
    for line in subprocess.check_output(["otool", "-l", binary], text=True).splitlines():
        field, _, value = line.strip().partition(" ")
        if field == "cmd":
            command = value
        elif field in ("name", "path") and command:
            yield command, value.rsplit(" (offset ", 1)[0]
            command = ""


def embedded_path(reference, frameworks):
    parts = Path(reference).parts
    for index, part in enumerate(parts):
        if part.endswith(".framework"):
            return frameworks.joinpath(*parts[index:])
    return frameworks / parts[-1]


def relocate(contents):
    frameworks = contents / "Frameworks"
    for binary in contents.rglob("*"):
        if not binary.is_file() or binary.is_symlink():
            continue
        with binary.open("rb") as stream:
            if stream.read(4) not in MACHO:
                continue
        changes = []
        for command, path in load_commands(binary):
            if command == "LC_RPATH" and path.startswith("/"):
                changes += ["-delete_rpath", path]
            elif command == "LC_ID_DYLIB":
                changes += ["-id", "@executable_path/../" + str(binary.relative_to(contents))]
            elif command in ("LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB",
                             "LC_LOAD_UPWARD_DYLIB", "LC_LAZY_LOAD_DYLIB") and not path.startswith(SYSTEM):
                target = embedded_path(path, frameworks)
                if not target.is_file():
                    raise ValueError(f"{binary.name} requires {path}, missing from Frameworks")
                replacement = "@executable_path/../" + str(target.relative_to(contents))
                if path != replacement:
                    changes += ["-change", path, replacement]
        if changes:
            binary.chmod(binary.stat().st_mode | 0o200)
            subprocess.run(["install_name_tool", *changes, binary], check=True)


if __name__ == "__main__":
    relocate(Path(sys.argv[1]).resolve() / "Contents")
