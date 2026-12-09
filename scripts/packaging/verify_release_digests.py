#!/usr/bin/env python3
"""Post-draft uploaded-asset digest gate for the release workflow.

After the draft prerelease is created, every file staged for upload must
already be present on the release with state ``uploaded`` and with a byte
size and ``sha256:<hex>`` digest matching the local bytes. Required
platform assets must all be present; the experimental iOS asset is only
checked when it was staged. Anything missing or mismatched fails the draft
job without publishing anything. GitHub sometimes populates the digest a
moment after upload, so absent digests retry a bounded number of times;
hard mismatches fail at once.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path


REQUIRED_SUFFIXES = (
    "-windows-x86_64.zip",
    "-macos-universal.zip",
    "-linux-x86_64.AppImage",
    "-android.apk",
)
OPTIONAL_SUFFIXES = ("-ios-arm64.ipa",)
PRODUCT_PREFIX = "portemon-nitro-v"


def expected_names(version: str) -> tuple[set[str], set[str]]:
    """Return (required, optional) uploaded asset names for one version."""
    required = {f"{PRODUCT_PREFIX}{version}{suffix}" for suffix in REQUIRED_SUFFIXES}
    optional = {f"{PRODUCT_PREFIX}{version}{suffix}" for suffix in OPTIONAL_SUFFIXES}
    return required, optional


def local_facts(dist: Path) -> dict[str, tuple[int, str]]:
    """Map staged file names to (size, lowercase sha256) facts."""
    facts: dict[str, tuple[int, str]] = {}
    for member in sorted(dist.iterdir()):
        if not member.is_file():
            raise SystemExit(f"verify digests: staged path is not a file: {member}")
        payload = member.read_bytes()
        facts[member.name] = (len(payload), hashlib.sha256(payload).hexdigest())
    return facts


def fetch_assets(repo: str, tag: str) -> list[dict]:
    """Return the uploaded release asset rows for one tag."""
    result = subprocess.run(
        ["gh", "api", f"repos/{repo}/releases/tags/{tag}"],
        check=False,
        capture_output=True,
        text=True,
        timeout=60,
    )
    if result.returncode != 0:
        raise SystemExit(f"verify digests: release lookup failed for {tag}: {result.stderr.strip()}")
    try:
        release = json.loads(result.stdout)
    except json.JSONDecodeError as failure:
        raise SystemExit(f"verify digests: release lookup returned invalid JSON: {failure}") from failure
    assets = release.get("assets")
    if not isinstance(assets, list):
        raise SystemExit(f"verify digests: release {tag} carries no asset table")
    return assets


def check_once(facts: dict[str, tuple[int, str]], assets: list[dict]) -> tuple[list[str], bool]:
    """Compare staged facts against uploaded rows.

    Returns (failures, retryable): failures is empty on success, retryable
    is true only when every mismatch is an absent digest that may populate.
    """
    by_name: dict[str, dict] = {}
    for asset in assets:
        if isinstance(asset, dict) and isinstance(asset.get("name"), str):
            by_name.setdefault(asset["name"], asset)
    failures: list[str] = []
    retryable = False
    for name, (size, sha256) in facts.items():
        asset = by_name.get(name)
        if asset is None:
            failures.append(f"uploaded asset is missing: {name}")
            continue
        if asset.get("state") != "uploaded":
            failures.append(f"uploaded asset is not ready: {name}")
            continue
        if asset.get("size") != size:
            failures.append(f"uploaded asset size differs: {name}")
            continue
        digest = asset.get("digest")
        if not isinstance(digest, str) or not digest:
            failures.append(f"uploaded asset digest is not populated yet: {name}")
            retryable = True
            continue
        if digest != f"sha256:{sha256}":
            failures.append(f"uploaded asset digest differs: {name}")
            continue
    return failures, retryable


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Validate uploaded draft asset digests against staged files.")
    parser.add_argument("--tag", required=True, help="release tag such as v0.1.0-alpha.1")
    parser.add_argument("--dist", required=True, help="directory holding the staged upload files")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""))
    parser.add_argument("--attempts", type=int, default=6)
    parser.add_argument("--wait-seconds", type=int, default=10)
    arguments = parser.parse_args(argv)
    if not arguments.repo:
        print("verify digests: repository is unknown (set --repo or GITHUB_REPOSITORY)", file=sys.stderr)
        return 1
    version = arguments.tag[1:] if arguments.tag.startswith("v") else arguments.tag
    dist = Path(arguments.dist)
    if not dist.is_dir():
        print(f"verify digests: staged directory is missing: {dist}", file=sys.stderr)
        return 1
    facts = local_facts(dist)
    required, _ = expected_names(version)
    staged = set(facts)
    missing = sorted(required - staged)
    if missing:
        print(f"verify digests: required platform asset is not staged: {missing[0]}", file=sys.stderr)
        return 1
    attempts = max(1, arguments.attempts)
    wait = max(0, arguments.wait_seconds)
    failures: list[str] = []
    for attempt in range(1, attempts + 1):
        assets = fetch_assets(arguments.repo, arguments.tag)
        failures, retryable = check_once(facts, assets)
        if not failures:
            print(f"verify digests: {len(facts)} uploaded assets match their staged bytes")
            return 0
        if retryable and attempt < attempts:
            time.sleep(wait)
            continue
        break
    for failure in failures:
        print(f"verify digests: {failure}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
