"""Build a static AltStore Classic directory from an unsigned Cloudora IPA."""
import argparse
import datetime
import json
import plistlib
import re
import shutil
import zipfile
from pathlib import Path
from urllib.parse import urlsplit


def generate(folder, ipa, base, download=None, previous=None, label=None, notes=None):
    base = base.rstrip("/")
    for value in (base, download or base):
        u = urlsplit(value)
        if u.scheme != "https" or not u.hostname or u.username or u.password or u.fragment or u.query:
            raise ValueError("Expected an absolute HTTPS URL without credentials or query")
    with zipfile.ZipFile(ipa) as z:
        prefix = "Payload/Cloudora.app/"
        info = plistlib.loads(z.read(prefix + "Info.plist"))
        if info["CFBundleIdentifier"] != "pl.torvin.cloudora" or info["MinimumOSVersion"] != "15.0":
            raise ValueError("Unexpected application")
        if z.getinfo(prefix + "Cloudora").file_size == 0:
            raise ValueError("Missing executable")
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Use a three-part marketing version")
    label = label or version
    if label not in {version, version + "-alpha"}:
        raise ValueError("Release tag differs from bundle version")
    name = f"Cloudora-{label}.ipa"
    dest = folder / "apps" / name
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.resolve() != ipa.resolve():
        shutil.copyfile(ipa, dest)
    source = folder / "apps.json"
    data = json.loads((previous or source).read_text(encoding="utf-8"))
    data.update(iconURL=base + "/icon.png", tintColor="6366F1", sourceURL=base + "/apps.json")
    versions = next((a["versions"] for a in data["apps"] if a["bundleIdentifier"] == "pl.torvin.cloudora"), [])
    versions = [v for v in versions if v.get("marketingVersion", v["version"]) != label]
    latest = dict(version=version, marketingVersion=label, buildVersion=str(info["CFBundleVersion"]),
                  date=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                  size=ipa.stat().st_size, minOSVersion=info["MinimumOSVersion"],
                  downloadURL=download or base + "/apps/" + name,
                  localizedDescription=notes or "Cloudora Modern " + label)
    versions.insert(0, latest)
    privacy = {k: v for k, v in info.items() if k.startswith("NS") and k.endswith("UsageDescription")}
    data["apps"] = [dict(name="Cloudora Modern", bundleIdentifier=info["CFBundleIdentifier"],
        developerName="Torvinek", subtitle="Your own Nextcloud on iOS",
        localizedDescription="Browse your files and photos, share links and keep selected files offline.",
        screenshotURLs=[base + "/screenshots/" + f.name for f in sorted((folder/"screenshots").glob("*.png"))],
        iconURL=base + "/icons/cloudora.png", tintColor="6366F1", versions=versions,
        appPermissions=dict(entitlements=[], privacy=privacy),
        version=version, versionDate=latest["date"], versionDescription=latest["localizedDescription"],
        downloadURL=latest["downloadURL"], size=latest["size"])]
    source.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("ipa", type=Path)
    p.add_argument("--base", required=True, help="HTTPS root of the static source")
    p.add_argument("--download", help="Optional absolute IPA URL")
    p.add_argument("--folder", type=Path, default=Path("repository"))
    p.add_argument("--previous", type=Path)
    p.add_argument("--label")
    p.add_argument("--notes")
    args = p.parse_args()
    generate(args.folder, args.ipa, args.base, args.download, args.previous, args.label, args.notes)
