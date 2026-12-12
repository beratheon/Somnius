#!/usr/bin/env python3
import sys
import os
import json
import subprocess

REPO = "beratheon/Somnius"
VERSION = "1.0.2"
TAG = f"v{VERSION}"
NAME = f"Somnius {VERSION}"
BODY = r"""## Somnius 1.0.2

Changes in this update:

- **Rust core & playback**: Moved stream scoring, bandwidth matching, and catalog logic into a shared Rust core (`somnius-core`). Added live internet speed adaptation so Play avoids files too heavy for the current connection, plus stream prewarming.
- **Audio fix**: Fixed audio pitch wobble caused by PAL speedup correction being enabled by default.
- **Setup & profiles**: Redesigned setup and profile switching. Step 3 now lists community add-ons individually with install buttons and requires at least one add-on before continuing.
- **Sources & Continue Watching**: Removed the broken Sources button next to Play on the detail page (Sources stays inside the player). Fixed the two-click X button on Continue Watching cards.
- **Letterboxd sync**: Added username auto-sync on launch plus full `.zip` / folder / `.csv` import. Synced watched titles, ratings, likes, and watchlist items directly into Watchlist, Watched, and poster badges.
- **Catalogs & Discover**: Added live auto-updated personal rows, draggable catalog sorting in Settings, a current-season screening shelf, Watchlist Roulette, Director Study, and Unseen Canon tracking.
- **Posters & speed**: Switched all posters to `btttr.cc` IMDb posters with local ID caching, removed the top-right star overlay, added a muted film-tone poster filter with hover bloom, and sped up hero logo/image loading.

### Install (macOS 12.0+, Apple Silicon & Intel)
1. Download `Somnius-1.0.2.dmg` or `Somnius-1.0.2.pkg`.
2. Open the DMG and drag `Somnius.app` into `Applications`.
3. On first launch, right-click `Somnius.app` and click **Open**.
"""


def gh_api(token, method, url, payload=None):
    cmd = [
        "curl", "-sS", "-X", method,
        "-H", f"Authorization: Bearer {token}",
        "-H", "Accept: application/vnd.github+json",
        "-H", "X-GitHub-Api-Version: 2022-11-28",
        "-H", "User-Agent: Somnius-Release-Publisher",
        "-w", "\n%{http_code}",
        url,
    ]
    if payload is not None:
        cmd.extend(["-H", "Content-Type: application/json", "-d", json.dumps(payload)])
    out = subprocess.check_output(cmd).decode("utf-8", "replace")
    body, code = out.rsplit("\n", 1)
    return int(code.strip()), (json.loads(body) if body.strip() else {})


def gh_upload(token, url, file_path, mime_type):
    cmd = [
        "curl", "-sS", "-X", "POST",
        "-H", f"Authorization: Bearer {token}",
        "-H", "Accept: application/vnd.github+json",
        "-H", "X-GitHub-Api-Version: 2022-11-28",
        "-H", "User-Agent: Somnius-Release-Publisher",
        "-H", f"Content-Type: {mime_type}",
        "--data-binary", f"@{file_path}",
        "-w", "\n%{http_code}",
        url,
    ]
    out = subprocess.check_output(cmd).decode("utf-8", "replace")
    body, code = out.rsplit("\n", 1)
    return int(code.strip()), (json.loads(body) if body.strip() else {})


def main():
    token = os.environ.get("GITHUB_TOKEN") or (sys.argv[1] if len(sys.argv) > 1 else None)
    if not token:
        home_token = os.path.expanduser("~/.somnius_token")
        if os.path.exists(home_token):
            with open(home_token, "r") as f:
                token = f.read().strip()
    if not token:
        print("Error: No GitHub token provided.")
        sys.exit(1)

    token = token.strip()

    # 0. Enforce Auto-Update System & appcast.xml Integrity
    print("Validating Auto-Update System & appcast.xml...")
    with open("appcast.xml", "r") as f:
        appcast_content = f.read()
    if VERSION not in appcast_content:
        print(f"FATAL: appcast.xml is missing release entry for {TAG}!")
        sys.exit(1)
    if "<!-- <item>" in appcast_content or "<!--\n    <item>" in appcast_content:
        print("FATAL: appcast.xml item is commented out!")
        sys.exit(1)
    print("Auto-Update feed validated.")

    # 1. Push code and tag to GitHub
    print(f"Pushing main and tag {TAG} to GitHub...")
    remote_url = f"https://x-access-token:{token}@github.com/{REPO}.git"
    subprocess.run(["git", "push", remote_url, "main"], check=True)
    subprocess.run(["git", "tag", "-fa", TAG, "-m", f"Somnius {TAG}"], check=True)
    subprocess.run(["git", "push", "-f", remote_url, TAG], check=True)
    print(f"Pushed main and {TAG}.")

    # 2. Create or update GitHub Release
    print(f"Publishing GitHub Release {TAG}...")
    payload = {
        "tag_name": TAG,
        "target_commitish": "main",
        "name": NAME,
        "body": BODY,
        "draft": False,
        "prerelease": False,
        "make_latest": "true",
    }
    code, release_data = gh_api(token, "POST", f"https://api.github.com/repos/{REPO}/releases", payload)
    if code == 422:
        code, release_data = gh_api(token, "GET", f"https://api.github.com/repos/{REPO}/releases/tags/{TAG}")
        if code != 200:
            print(f"Failed to fetch existing release: HTTP {code}")
            sys.exit(1)
        code, release_data = gh_api(
            token,
            "PATCH",
            f"https://api.github.com/repos/{REPO}/releases/{release_data['id']}",
            {"name": NAME, "body": BODY, "draft": False, "prerelease": False, "make_latest": "true"},
        )
    if code not in (200, 201):
        print(f"Failed to create/update release: HTTP {code} {release_data}")
        sys.exit(1)

    release_id = release_data["id"]
    upload_url_template = release_data.get("upload_url", "").split("{")[0]
    if not upload_url_template:
        upload_url_template = f"https://uploads.github.com/repos/{REPO}/releases/{release_id}/assets"

    # 3. Upload DMG, PKG, ZIP
    assets = [
        (f"Somnius-{VERSION}.dmg", f"build_output/Somnius-{VERSION}.dmg", "application/x-apple-diskimage"),
        (f"Somnius-{VERSION}.pkg", f"build_output/Somnius-{VERSION}.pkg", "application/octet-stream"),
        (f"Somnius-{VERSION}-macOS.zip", f"build_output/Somnius-{VERSION}-macOS.zip", "application/zip"),
    ]
    existing_assets = {a["name"]: a["id"] for a in release_data.get("assets", [])}

    for asset_name, asset_path, mime_type in assets:
        if not os.path.exists(asset_path):
            print(f"Missing asset {asset_path}, aborting.")
            sys.exit(1)
        if asset_name in existing_assets:
            gh_api(token, "DELETE", f"https://api.github.com/repos/{REPO}/releases/assets/{existing_assets[asset_name]}")
        size_mb = os.path.getsize(asset_path) / (1024 * 1024)
        print(f"Uploading {asset_name} ({size_mb:.1f} MB)...")
        up_code, up_res = gh_upload(token, f"{upload_url_template}?name={asset_name}", asset_path, mime_type)
        if up_code not in (200, 201):
            print(f"Upload failed for {asset_name}: HTTP {up_code} {up_res}")
            sys.exit(1)
        print(f"Uploaded {asset_name}: {up_res.get('browser_download_url')}")

    print(f"Release live: {release_data.get('html_url')}")


if __name__ == "__main__":
    main()
