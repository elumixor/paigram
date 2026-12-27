"""Recompile the private switcher with its fixture into an isolated background app."""
import os
import plistlib
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def build_commands(log):
    # Use a trusted local Xcode build log. Each build has different module maps,
    # search paths, libraries and linker response files.
    swift = link = None
    with log.open() as stream:
        for line in stream:
            if "builtin-SwiftDriver -- " in line and "-module-name Telegram " in line:
                swift = shlex.split(line.split("builtin-SwiftDriver -- ", 1)[1])
            if "/clang " in line and "-dynamiclib" in line and "Telegram.debug.dylib" in line:
                link = shlex.split(line)
    if not swift or not link:
        sys.exit("Provide a full local Paigram build log including Swift compilation and linking.")
    return swift, link


def compile_fixture(args, work):
    file_list = Path(next(t[1:] for t in args if t.startswith("@") and t.endswith("Telegram.SwiftFileList")))
    files = file_list.read_text().splitlines()
    source = next(t for t in files if t.endswith("/QuickSwitcherModalController.swift"))
    primary = work / Path(source).name
    primary.write_text(Path(source).read_text() + "\n" + Path(__file__).with_name("QuickSwitcher.swift").read_text())
    files[files.index(source)] = str(primary)
    (work / "files").write_text("\n".join(files) + "\n")
    obj = primary.with_suffix(".o")
    command = ["xcrun", "swiftc", "-frontend", "-c", "-primary-file", primary, "-filelist", work / "files", "-o", obj]
    flags = iter(args[1:])
    for flag in flags:
        if flag in ("-module-name", "-enable-experimental-feature", "-sdk", "-target", "-swift-version",
                    "-I", "-F", "-Xcc", "-import-objc-header", "-module-cache-path"):
            command.extend([flag, next(flags)])
        elif flag.startswith(("-D", "-I", "-F", "-Onone", "-enforce-exclusivity", "-enable-bare-slash-regex")):
            command.append(flag)
    subprocess.run(command, check=True)
    return obj


def run_fixture(args, obj, work):
    # Redirect all link outputs. Leave the installed app and its build products untouched.
    original = Path(args[args.index("-o") + 1])
    contents = work / "Check.app/Contents"
    mac = contents / "MacOS"
    mac.mkdir(parents=True)
    for folder in ("Resources", "Frameworks"):
        (contents / folder).symlink_to(original.parent.parent / folder)
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": "check", "CFBundleIdentifier": "com.elumixor.pg.check", "LSBackgroundOnly": True
    }))
    library = mac / original.name
    args[args.index("-o") + 1] = library
    for opt in ("-object_path_lto", "-dependency_info"):
        if opt in args:
            args[args.index(opt) + 2] = work / opt[1:]
    index = args.index("-filelist") + 1
    objects = Path(args[index]).read_text().splitlines()
    target = next(t for t in objects if t.endswith("/" + obj.name))
    objects[objects.index(target)] = str(obj)
    args[index] = work / "link"
    args[index].write_text("\n".join(objects) + "\n")
    subprocess.run(["xcrun", "clang", *args[1:]], check=True)
    (work / "check.c").write_text("extern void pg_check(void); int main(void) { pg_check(); return 0; }")
    subprocess.run(["xcrun", "clang", work / "check.c", library, "-Wl,-rpath,@executable_path",
                    "-Wl,-rpath,@executable_path/../Frameworks", "-o", mac / "check"], check=True)
    subprocess.run([mac / "check"], check=True, cwd=work)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: mac/dev.sh switcher <trusted local Xcode build log> <output directory>")
    compiler, linker = build_commands(Path(sys.argv[1]))
    output = Path(sys.argv[2]).resolve()
    os.chdir(os.environ.get("PAIGRAM_MAC_CHECKOUT", "../../paigram-mac"))
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        run_fixture(linker, compile_fixture(compiler, work), work)
        output.mkdir(exist_ok=True, parents=True)
        for name in ("menu.png", "scrolled.png"):
            shutil.copyfile(work / name, output / name)
