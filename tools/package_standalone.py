"""Build the self-contained PW4 runtime from the published kindlehf component archive."""

import argparse
import gzip
import hashlib
import io
from pathlib import Path
import tarfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
RUNTIME_SHA256 = "3343a916d12f36c01b59df1f65bd83ff5616e6c2a4dfbe919e7fa1400b8b1bbb"
RUNTIME_VERSION = "v2026.07.1"
RUNTIME = (
    "COPYING",
    "luajit",
    "ffi/blitbuffer.lua",
    "ffi/framebuffer.lua",
    "ffi/framebuffer_linux.lua",
    "ffi/framebuffer_mxcfb.lua",
    "ffi/freetype.lua",
    "ffi/freetype_h.lua",
    "ffi/linux_fb_h.lua",
    "ffi/linux_input_h.lua",
    "ffi/loadlib.lua",
    "ffi/lru.lua",
    "ffi/mxcfb_kindle_h.lua",
    "ffi/posix.lua",
    "ffi/posix_h.lua",
    "ffi/serpent.lua",
    "ffi/sha2.lua",
    "ffi/utf8proc.lua",
    "ffi/utf8proc_h.lua",
    "ffi/util.lua",
    "frontend/ui/widget/widget.lua",
    "frontend/ui/widget/eventlistener.lua",
    "frontend/ui/widget/container/widgetcontainer.lua",
    "frontend/ui/widget/container/centercontainer.lua",
    "frontend/ui/widget/container/framecontainer.lua",
    "frontend/ui/widget/container/leftcontainer.lua",
    "frontend/ui/widget/container/rightcontainer.lua",
    "frontend/ui/widget/horizontalgroup.lua",
    "frontend/ui/widget/horizontalspan.lua",
    "frontend/ui/widget/verticalgroup.lua",
    "frontend/ui/widget/verticalspan.lua",
    "frontend/ui/widget/linewidget.lua",
    "frontend/ui/widget/overlapgroup.lua",
    "frontend/ui/widget/textwidget.lua",
    "frontend/ui/font.lua",
    "frontend/ui/bidi.lua",
    "frontend/ui/language.lua",
    "frontend/ui/rendertext.lua",
    "frontend/ui/size.lua",
    "frontend/ui/geometry.lua",
    "frontend/ui/time.lua",
    "frontend/cache.lua",
    "frontend/dbg.lua",
    "frontend/logger.lua",
    "frontend/optmath.lua",
    "frontend/util.lua",
    "common/rapidjson.so",
    "common/libopenlipclua.so",
    "libs/libblitbuffer.so",
    "libs/libkoreader-lfs.so",
    "libs/libkoreader-xtext.so",
    "libs/libfreetype.so.6",
    "libs/libharfbuzz.so.0",
    "libs/libfribidi.so.0",
    "libs/libunibreak.so.7",
    "libs/libutf8proc.so.3",
    "libs/libstdc++.so.6",
    "libs/libpng16.so.16",
    "libs/libz.so.1",
    "fonts/noto/LICENSE",
    "fonts/noto/NotoSans-Regular.ttf",
    "fonts/noto/NotoSans-Bold.ttf",
    "fonts/noto/NotoSansCJKsc-Regular.otf",
    "fonts/noto/NotoSans*UI-*.ttf",
    "fonts/nerdfonts/LICENSE",
    "fonts/nerdfonts/symbols.ttf",
)


def add(archive, name, data, executable=False):
    info = tarfile.TarInfo(name)
    info.size = len(data)
    info.mode = 0o755 if executable else 0o644
    archive.addfile(info, io.BytesIO(data))


def package(components, out):
    from fnmatch import fnmatchcase
    with components.open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != RUNTIME_SHA256:
            raise ValueError(f"expected the official kindlehf {RUNTIME_VERSION} archive")
        source.seek(0)
        with zipfile.ZipFile(source) as component_zip, out.open("wb") as output, \
                gzip.GzipFile(filename="", fileobj=output, mode="wb", mtime=0) as compressed, \
                tarfile.open(fileobj=compressed, mode="w") as archive:
            checksums = []

            def payload(name, data, executable=False):
                add(archive, name, data, executable)
                checksums.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")

            names = [name.removeprefix("koreader/") for name in component_zip.namelist()
                     if name.startswith("koreader/") and not name.endswith("/")]
            selected = sorted({name for pattern in RUNTIME for name in names if fnmatchcase(name, pattern)})
            for pattern in RUNTIME:
                if not any(fnmatchcase(name, pattern) for name in selected):
                    raise ValueError(f"missing runtime component: {pattern}")
            for name in selected:
                payload(f"walldash/runtime/{name}", component_zip.read("koreader/" + name), name == "luajit")
            for path in sorted((ROOT / "standalone").glob("*.lua")):
                payload("walldash/runtime/app/" + path.name, path.read_bytes())
            payload("walldash/launch.sh", (ROOT / "standalone/launch.sh").read_bytes(), True)
            payload("documents/WallDash.sh", (ROOT / "standalone/WallDash.sh").read_bytes(), True)
            payload("walldash/LICENSE", (ROOT / "LICENSE").read_bytes())
            payload("walldash/THIRD_PARTY",
                ("Rendering components, fonts and LuaJIT are from the KOReader kindlehf "
                 f"{RUNTIME_VERSION} release. Source: https://github.com/koreader/koreader/"
                 f"tree/{RUNTIME_VERSION}; see runtime/COPYING and bundled font licenses.\n").encode())
            add(archive, "walldash/SHA256SUMS", "".join(checksums).encode())
    print(f"{out} ({out.stat().st_size:,} bytes, {len(selected)} upstream files)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("components", type=Path, help=f"official kindlehf {RUNTIME_VERSION} zip")
    parser.add_argument("output", type=Path, help="output tar.gz")
    args = parser.parse_args()
    package(args.components, args.output)


if __name__ == "__main__":
    main()
