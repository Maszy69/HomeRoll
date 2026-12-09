"""Verify the archive layout and metadata of the pinned HomeRoll baseline."""

import argparse
import plistlib
from pathlib import PurePosixPath
from zipfile import ZipFile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_ipa(path, ai=False):
    with ZipFile(path) as archive:
        corrupt_entry = archive.testzip()
        require(corrupt_entry is None, f"Corrupt ZIP entry: {corrupt_entry}")
        names = archive.namelist()
        entries = set(names)
        require(len(names) == len(entries), "Duplicate ZIP entries")
        for name in entries:
            parts = PurePosixPath(name).parts
            require(parts and parts[0] == "Payload" and ".." not in parts,
                    f"Unexpected archive path: {name}")
            require(not name.endswith("/embedded.mobileprovision"),
                    f"Unexpected provisioning profile: {name}")
            require(not any(part.endswith((".mlmodel", ".mlpackage", ".mlmodelc"))
                            for part in parts),
                    f"Unexpected model in the reference IPA: {name}")

        app = "Payload/HomeRoll.app"
        identifier_prefix = "org.homeroll.ai" if ai else "org.homeroll.app"
        build = "37" if ai else "36"
        bundles = {
            app: (identifier_prefix, "APPL"),
            f"{app}/PlugIns/FotosShare.appex": (f"{identifier_prefix}.share", "XPC!"),
            f"{app}/PlugIns/FotosWidget.appex": (f"{identifier_prefix}.widget", "XPC!"),
        }
        require(not ai or f"{app}/SemanticModel.json" in entries, "Missing pinned model manifest")
        for bundle, (identifier, package_type) in bundles.items():
            info = plistlib.loads(archive.read(f"{bundle}/Info.plist"))
            require(info.get("CFBundleIdentifier") == identifier, f"Wrong identifier: {bundle}")
            require(info.get("CFBundlePackageType") == package_type, f"Wrong package type: {bundle}")
            require(info.get("CFBundleShortVersionString") == "1.0.35", f"Wrong version: {bundle}")
            require(info.get("CFBundleVersion") == build, f"Wrong build number: {bundle}")
            require(info.get("MinimumOSVersion") == "26.0", f"Wrong minimum iOS: {bundle}")
            require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"],
                    f"Expected an iPhoneOS bundle: {bundle}")
            executable = info.get("CFBundleExecutable")
            require(executable and f"{bundle}/{executable}" in entries, f"Missing executable: {bundle}")
            require(f"{bundle}/_CodeSignature/CodeResources" in entries, f"Missing signature: {bundle}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ai", action="store_true")
    parser.add_argument("ipa")
    args = parser.parse_args()
    verify_ipa(args.ipa, ai=args.ai)
    print("HomeRoll archive layout and bundle metadata verified.")
