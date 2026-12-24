"""Fail an Android artifact that ships starter inventory or misaligned ELF binaries."""

import hashlib
import json
import re
import struct
import sys
from pathlib import Path
from zipfile import ZipFile

PAGE_SIZE = 16384
APP_ASSET_DIR = re.compile(r"^(?:base/)?assets/flutter_assets/assets/(.+)$")
TYPOGRAPHY_ASSET_HASHES = {
    "fonts/JetBrainsMono-Regular.ttf": "a0bf60ef0f83c5ed4d7a75d45838548b1f6873372dfac88f71804491898d138f",
    "fonts/JetBrainsMono-Bold.ttf": "5590990c82e097397517f275f430af4546e1c45cff408bde4255dad142479dcb",
    "fonts/JetBrainsMono-ExtraBold.ttf": "8e501d3a6a883e83ea4f7852804fb0894cebdd67751bb1006b37a476cef34cd6",
    "fonts/LICENSE-JetBrainsMono.txt": "30f0c136e3c88e422d0791acd97238870f9054a9729bc34cf2ff0d4ed8cac4ad",
}
APP_ASSETS = {"data/content.json", *TYPOGRAPHY_ASSET_HASHES}
NATIVE = re.compile(r"^(?:base/)?lib/[^/]+/[^/]+\.so$")


def verify_elf(data, name):
    if not data.startswith(b"\x7fELF") or data[5:6] != b"\x01":
        raise ValueError(f"{name}: not a supported little-endian ELF")
    if data[4] == 1:
        header = "<16sHHIIIIIHHHHHH"
        program = "<IIIIIIII"
        offset, vaddr, align = 1, 2, 7
    elif data[4] == 2:
        header = "<16sHHIQQQIHHHHHH"
        program = "<IIQQQQQQ"
        offset, vaddr, align = 2, 3, 7
    else:
        raise ValueError(f"{name}: unknown ELF class")
    fields = struct.unpack_from(header, data)
    phoff, phsize, phcount = fields[5], fields[9], fields[10]
    if not phcount or phsize != struct.calcsize(program):
        raise ValueError(f"{name}: invalid ELF program-header table")
    saw_load = False
    for i in range(phcount):
        row = struct.unpack_from(program, data, phoff + i * phsize)
        if row[0] != 1:  # PT_LOAD
            continue
        saw_load = True
        if row[align] < PAGE_SIZE or (row[vaddr] - row[offset]) % PAGE_SIZE:
            raise ValueError(f"{name}: ELF load segment is not 16 KB aligned")
    if not saw_load:
        raise ValueError(f"{name}: no ELF load segment")


def verify_archive(path, *, debug=False):
    libraries = 0
    with ZipFile(path) as artifact:
        names = set(artifact.namelist())
        app_assets = {
            match.group(1)
            for name in names
            if (match := APP_ASSET_DIR.fullmatch(name)) and not name.endswith("/")
        }
        if not APP_ASSETS.issubset(app_assets):
            raise ValueError("missing required app content or typography asset")
        manifest_path = next(
            (name for name in (
                "assets/flutter_assets/FontManifest.json",
                "base/assets/flutter_assets/FontManifest.json",
            ) if name in names),
            None,
        )
        if manifest_path is None:
            raise ValueError("missing Flutter font manifest")
        manifest = json.loads(artifact.read(manifest_path))
        local_fonts = [entry for entry in manifest if entry.get("family") == "JetBrainsMono"]
        expected_fonts = {
            ("assets/fonts/JetBrainsMono-Regular.ttf", 400),
            ("assets/fonts/JetBrainsMono-Bold.ttf", 700),
            ("assets/fonts/JetBrainsMono-ExtraBold.ttf", 800),
        }
        if len(local_fonts) != 1 or {
            (font.get("asset"), font.get("weight")) for font in local_fonts[0].get("fonts", [])
        } != expected_fonts:
            raise ValueError("JetBrainsMono family or weights missing from Flutter font manifest")

        flutter_dirs = {
            name.rsplit("/", 1)[0]
            for name in names
            if NATIVE.fullmatch(name) and name.endswith("/libflutter.so")
        }
        if not flutter_dirs:
            raise ValueError("missing bundled Flutter engine")
        if debug:
            if "assets/flutter_assets/kernel_blob.bin" not in names:
                raise ValueError("missing debug Dart startup asset")
        else:
            native_dirs = {
                name.rsplit("/", 1)[0] for name in names if NATIVE.fullmatch(name)
            }
            incomplete = sorted(
                directory for directory in native_dirs
                if directory not in flutter_dirs or f"{directory}/libapp.so" not in names
            )
            if incomplete:
                raise ValueError(
                    "native ABI lacks a Flutter engine or compiled Dart application: "
                    + ", ".join(incomplete)
                )

        for entry in artifact.infolist():
            name = entry.filename
            app_asset = APP_ASSET_DIR.fullmatch(name)
            if app_asset and not entry.is_dir() and app_asset.group(1) not in APP_ASSETS:
                raise ValueError(f"{name}: app asset is not approved for distribution")
            if app_asset and app_asset.group(1) in TYPOGRAPHY_ASSET_HASHES:
                digest = hashlib.sha256(artifact.read(entry)).hexdigest()
                if digest != TYPOGRAPHY_ASSET_HASHES[app_asset.group(1)]:
                    raise ValueError(f"{name}: typography asset digest mismatch")
            lowered = name.casefold().split("/")
            if "initial_data" in lowered or lowered[-1] in (
                "armory.json",
                "current_components.zip",
                "key.properties",
            ) or lowered[-1].endswith((".jks", ".keystore", ".sqlite", ".db")):
                raise ValueError(f"{name}: private or starter data must not be packaged")
            if NATIVE.fullmatch(name):
                verify_elf(artifact.read(entry), name)
                libraries += 1
    if not libraries:
        raise ValueError("no packaged native libraries found")
    print(f"{Path(path).name}: {libraries} ELF libraries passed the 16 KB alignment check")


if __name__ == "__main__":
    arguments = sys.argv[1:]
    debug = arguments[:1] == ["--debug"]
    if debug:
        arguments = arguments[1:]
    if not arguments:
        sys.exit("Usage: verify_android_payload.py [--debug] APK_OR_AAB [...]")
    for candidate in arguments:
        try:
            verify_archive(candidate, debug=debug)
        except (ValueError, OSError, struct.error) as error:
            sys.exit(f"{Path(candidate).name}: {error}")
