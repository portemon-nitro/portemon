#!/usr/bin/env python3
"""Refuse an out-of-order release draft before it is published.

Compares one candidate version against the tags of existing releases using
strict semantic-version precedence with build metadata ignored. The candidate
must be strictly newer than every existing valid version; equal precedence,
even with different build metadata, is rejected so two drafts can never share
one precedence. Malformed tags are skipped without failing, but they never
excuse an older candidate. Only tags are read; no secrets are accepted here
and none are printed.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pack_love import validate_identity  # noqa: E402


def split_identifiers(section: str) -> list[int | str]:
    parts: list[int | str] = []
    for identifier in section.split("."):
        if re.fullmatch(r"[0-9]+", identifier):
            parts.append(int(identifier))
        else:
            parts.append(identifier)
    return parts


def precedence(version: str) -> tuple[int, int, int, tuple[tuple[int, int | str], ...]]:
    core, dash, prerelease = version.split("+", 1)[0].partition("-")
    major, minor, patch = (int(number) for number in core.split("."))
    if not dash:
        return (major, minor, patch, ((1,),))
    key = tuple((0, part) if isinstance(part, int) else (1, part) for part in split_identifiers(prerelease))
    return (major, minor, patch, ((0,),) + key)


def compare(new: str, existing: str) -> int:
    left, right = precedence(new), precedence(existing)
    return (left > right) - (left < right)


def blocking_tags(candidate: str, tags: list[str]) -> list[str]:
    blocks: list[str] = []
    for tag in tags:
        version = tag[1:] if tag.startswith("v") else tag
        try:
            validate_identity(version)
        except ValueError:
            continue
        if version == "dev":
            continue
        if compare(candidate, version) <= 0:
            blocks.append(tag)
    return blocks


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, help="candidate release version")
    parser.add_argument("--tag", action="append", default=[], help="existing release tag")
    args = parser.parse_args(argv)
    candidate = args.version
    try:
        validate_identity(candidate)
    except ValueError:
        print(f"release order: candidate is not a complete semantic version: {candidate}")
        return 2
    if candidate == "dev":
        print("release order: candidate must be a complete semantic version, not dev")
        return 2
    blocks = blocking_tags(candidate, args.tag)
    if blocks:
        ordered = ", ".join(sorted(set(blocks)))
        print(f"release order: candidate v{candidate} is not newer than: {ordered}")
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
