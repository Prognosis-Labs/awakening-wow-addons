"""Upload a RaidRelay zip to CurseForge. Run by .github/workflows/release.yml.

Environment:
  CF_API_TOKEN         CurseForge API token (repo secret). Required.
  CF_PROJECT_ID        CurseForge project ID (1835280 = Awakening RaidRelay).
  VERSION              RaidRelay version, e.g. 2.9.0.
  INTERFACE            The .toc Interface line, e.g. "16001, 16002".
  CF_GAME_VERSION_IDS  Optional comma-separated game version IDs; skips the lookup.
"""
import json
import os
import subprocess
import sys
import urllib.request
import uuid

API = "https://wow.curseforge.com/api"


def fail(msg):
    print(f"::error::{msg}")
    sys.exit(1)


def get(path, token):
    req = urllib.request.Request(API + path, headers={"X-Api-Token": token})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def interface_to_names(interface):
    """16001 -> 1.60.1, 11507 -> 1.15.7."""
    names = set()
    for part in interface.replace(" ", "").split(","):
        if part.isdigit() and len(part) == 5:
            n = int(part)
            names.add(f"{n // 10000}.{(n // 100) % 100}.{n % 100}")
    return names


def game_version_ids(token, interface):
    fixed = os.environ.get("CF_GAME_VERSION_IDS", "").strip()
    if fixed:
        return [int(x) for x in fixed.split(",") if x.strip()]
    types = get("/game/version-types", token)
    forever = [t for t in types if "forever" in (t.get("name", "") + " " + t.get("slug", "")).lower()]
    if not forever:
        print("CurseForge version types:", json.dumps(types, indent=1))
        fail("No WoW Forever version type on CurseForge. Set the repo variable CF_GAME_VERSION_IDS.")
    type_ids = {t["id"] for t in forever}
    versions = [v for v in get("/game/versions", token) if v.get("gameVersionTypeID") in type_ids]
    if not versions:
        fail("CurseForge lists no WoW Forever game versions. Set the repo variable CF_GAME_VERSION_IDS.")
    wanted = interface_to_names(interface)
    picked = [v for v in versions if v.get("name") in wanted]
    if not picked:  # the .toc names a client CurseForge doesn't list yet: use the newest one it has
        picked = [max(versions, key=lambda v: v["id"])]
    print("Game versions:", ", ".join(f'{v["name"]} ({v["id"]})' for v in picked))
    return [v["id"] for v in picked]


def changelog():
    try:
        msg = subprocess.run(["git", "log", "-1", "--format=%B", "--", "RaidRelay"],
                             capture_output=True, text=True, check=True).stdout
    except Exception:
        msg = ""
    lines = [l for l in msg.splitlines()
             if l.strip() and not l.startswith(("Co-Authored-By:", "Claude-Session:"))]
    return "\n".join(lines) or f"RaidRelay {os.environ.get('VERSION', '')}"


def main():
    zip_path = sys.argv[1]
    token = os.environ.get("CF_API_TOKEN", "").strip()
    if not token:
        fail("The CURSEFORGE_API_TOKEN repo secret isn't set, so nothing was uploaded to CurseForge.")
    version = os.environ["VERSION"]
    project = os.environ.get("CF_PROJECT_ID", "1835280")
    metadata = {
        "changelog": changelog(),
        "changelogType": "text",
        "displayName": f"RaidRelay {version}",
        "gameVersions": game_version_ids(token, os.environ.get("INTERFACE", "")),
        "releaseType": "release",
    }
    boundary = uuid.uuid4().hex
    with open(zip_path, "rb") as f:
        data = f.read()
    body = (
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"metadata\"\r\n"
        f"Content-Type: application/json\r\n\r\n{json.dumps(metadata)}\r\n"
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{os.path.basename(zip_path)}\"\r\n"
        f"Content-Type: application/zip\r\n\r\n"
    ).encode() + data + f"\r\n--{boundary}--\r\n".encode()
    req = urllib.request.Request(
        f"{API}/projects/{project}/upload-file", data=body, method="POST",
        headers={"X-Api-Token": token, "Content-Type": f"multipart/form-data; boundary={boundary}"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            print("Uploaded to CurseForge:", r.read().decode())
    except urllib.error.HTTPError as e:
        fail(f"CurseForge refused the upload ({e.code}): {e.read().decode()[:500]}")


if __name__ == "__main__":
    main()
