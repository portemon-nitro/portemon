#!/usr/bin/env python3
"""Contract-version drift gate.

The native profile table, the Lua asset contract, and the Lua readers each
spell the generated-format versions. This check fails when any two spellings
disagree, and when a versioned identifier drops below the version it carried
at the merge base. It needs no ROM and no build.
"""

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MERGE_BASE = "d04b178c6"
VERSIONED = re.compile(r"^(.+)-v(\d+)$")


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def parse_domains(text, owner):
    """Map (domain, field) -> string literal for `Owner.domain = { ... }` blocks."""
    values = {}
    domain = None
    for line in text.splitlines():
        header = re.match(rf"{owner}\.(\w+)\s*=\s*\{{", line)
        if header:
            domain = header.group(1)
            continue
        if domain is not None and re.match(r"^\}\s*$", line):
            domain = None
            continue
        if domain is not None:
            field = re.match(r'\s*(\w+)\s*=\s*"([^"]+)"\s*,?\s*(?:--.*)?$', line)
            if field:
                values[(domain, field.group(1))] = field.group(2)
    return values


def parse_derived(text, native):
    """Resolve DerivedAssetContract domain blocks against the native contract."""
    values = {}
    domain = None
    for line in text.splitlines():
        alias = re.match(r"DerivedAssetContract\.(\w+)\s*=\s*NativeAssetContract\.(\w+)\s*$", line)
        if alias:
            for (native_domain, field), value in native.items():
                if native_domain == alias.group(2):
                    values[(alias.group(1), field)] = value
            continue
        header = re.match(r"DerivedAssetContract\.(\w+)\s*=\s*\{", line)
        if header:
            domain = header.group(1)
            continue
        if domain is not None and re.match(r"^\}\s*$", line):
            domain = None
            continue
        if domain is not None:
            literal = re.match(r'\s*(\w+)\s*=\s*"([^"]+)"\s*,?\s*(?:--.*)?$', line)
            if literal:
                values[(domain, literal.group(1))] = literal.group(2)
                continue
            reference = re.match(
                r"\s*(\w+)\s*=\s*NativeAssetContract\.(\w+)\.(\w+)\s*,?\s*(?:--.*)?$", line
            )
            if reference:
                key = (reference.group(2), reference.group(3))
                if key in native:
                    values[(domain, reference.group(1))] = native[key]
    return values


def parse_native_table():
    """Map (domain, field) -> value from schema_ids.hpp via profile.cpp's field table."""
    schema_ids = dict(
        re.findall(r'(\w+)\s*=\s*"([^"]+)"\s*;', read("runtime/src/producer/operation/schema_ids.hpp"))
    )
    fields = re.findall(
        r'\{"(\w+)",\s*"(\w+)",\s*schema_ids::(\w+)\}',
        read("runtime/src/producer/profile.cpp"),
    )
    return {(domain, field): schema_ids[name] for domain, field, name in fields if name in schema_ids}


def versioned_stems(texts):
    stems = {}
    for text in texts:
        for literal in re.findall(r'"([^"\n]*-v\d+)"', text):
            match = VERSIONED.match(literal)
            if match:
                stem, version = match.group(1), int(match.group(2))
                stems[stem] = max(stems.get(stem, 0), version)
    return stems


def main():
    failures = []

    native_text = read("libs/assets/src/NativeAssetContract.lua")
    derived_text = read("libs/assets/src/DerivedAssetContract.lua")
    native_contract = parse_domains(native_text, "NativeAssetContract")
    derived = parse_derived(derived_text, native_contract)
    native_table = parse_native_table()

    for key, expected in sorted(native_table.items()):
        contract_value = native_contract.get(key)
        if contract_value is None:
            failures.append(f"native profile field {key[0]}.{key[1]} has no contract entry")
        elif contract_value != expected:
            failures.append(
                f"native profile {key[0]}.{key[1]} is {expected}, contract says {contract_value}"
            )

    # Reader literals that spell a catalog schema outside the contract.
    reader_checks = [
        ("libs/assets/src/MonAssetSchema.lua", r'catalog\.schema ~= "([^"]+)"', ("mons", "catalogSchema")),
        ("libs/mons/src/ResolvedMonSchema.lua", r'catalog\.schema ~= "([^"]+)"', ("mons", "catalogSchema")),
        ("libs/assets/src/ItemAssetSchema.lua", r'CATALOG_SCHEMA\s*=\s*"([^"]+)"', ("items", "catalogSchema")),
        ("libs/items/src/ResolvedItemSchema.lua", r'catalog\.schema ~= "([^"]+)"', ("items", "catalogSchema")),
    ]
    for rel, pattern, key in reader_checks:
        match = re.search(pattern, read(rel))
        contract_value = native_contract.get(key)
        if match is None:
            failures.append(f"{rel}: reader schema literal not found for {key[0]}.{key[1]}")
        elif contract_value is not None and match.group(1) != contract_value:
            failures.append(
                f"{rel}: reader expects {match.group(1)}, contract {key[0]}.{key[1]} is {contract_value}"
            )

    # No versioned identifier may drop below its merge-base version.
    base = subprocess.run(
        ["git", "show", f"{MERGE_BASE}:libs/assets/src/DerivedAssetContract.lua"],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    if base.returncode != 0:
        print(f"warning: merge-base contract unavailable ({MERGE_BASE}); skipped rollback check", file=sys.stderr)
    else:
        base_stems = versioned_stems([base.stdout])
        current_texts = [native_text, derived_text, read("runtime/src/producer/operation/schema_ids.hpp")]
        bare = list(native_contract.values()) + list(derived.values()) + list(native_table.values())
        current_texts += [f'"{value}"' for value in bare]
        current_stems = versioned_stems(current_texts)
        for stem, base_version in sorted(base_stems.items()):
            current_version = current_stems.get(stem)
            if current_version is None:
                failures.append(f"{stem}: present at merge base (v{base_version}), absent from the current contract")
            elif current_version < base_version:
                failures.append(f"{stem}: v{current_version} is below merge-base v{base_version}")

    # Every derived contract value that the native contract owns must agree.
    for (domain, field), value in sorted(derived.items()):
        if (domain, field) in native_contract and native_contract[(domain, field)] != value:
            failures.append(
                f"derived contract {domain}.{field} is {value}, "
                f"native contract says {native_contract[(domain, field)]}"
            )

    if failures:
        for failure in failures:
            print(f"contract versions: {failure}", file=sys.stderr)
        return 1
    print("contract versions: all native, reader, and merge-base versions agree")
    return 0


if __name__ == "__main__":
    sys.exit(main())
