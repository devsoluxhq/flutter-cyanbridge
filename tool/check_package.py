#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check release versions and inline Markdown file targets without dependencies."""

import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit


VERSION_FIELDS = {
    "pubspec.yaml": r"^version:\s*(\S+)\s*$",
    "example/pubspec.yaml": r"^version:\s*(\S+)\s*$",
    "android/build.gradle.kts": r'^version\s*=\s*"([^"\n]+)"\s*$',
    "ios/flutter_cyanbridge.podspec": r"^\s*s\.version\s*=\s*'([^'\n]+)'\s*$",
}
INLINE_LINK = re.compile(
    r"\[[^\]\n]*\]\((<[^>\n]+>|[^\s)]+)(?:\s+\"[^\"]*\")?\)"
)


# Only authored documentation is checked; generated dependency trees are excluded.
def documents(root):
    return sorted(
        {
            *root.glob("*.md"),
            *(root / "doc").rglob("*.md"),
            root / "example/README.md",
        }
    )


def check(root):
    root = root.resolve()
    errors = []
    versions = {}
    for name, pattern in VERSION_FIELDS.items():
        try:
            values = re.findall(pattern, (root / name).read_text(), re.MULTILINE)
        except OSError as error:
            errors.append(f"{name}: {error.strerror}")
            continue
        if len(values) != 1:
            errors.append(f"{name}: expected exactly one version field")
        else:
            versions[name] = values[0]
    expected = versions.get("pubspec.yaml")
    for name, version in versions.items():
        if expected is not None and version != expected:
            errors.append(f"{name}: version {version} differs from package {expected}")

    links = 0
    for document in documents(root):
        name = document.relative_to(root)
        try:
            content = document.read_text()
        except OSError as error:
            errors.append(f"{name}: {error.strerror}")
            continue
        # Code samples may contain illustrative Markdown; ignore fenced blocks.
        fence = None
        for number, line in enumerate(content.splitlines(), 1):
            marker = re.match(r"^\s{0,3}(`{3,}|~{3,})", line)
            if marker:
                token = marker[1]
                if fence is None:
                    fence = token
                elif token[0] == fence[0] and len(token) >= len(fence):
                    fence = None
                continue
            if fence:
                continue
            for match in INLINE_LINK.finditer(line):
                target = urlsplit(match[1].strip("<>"))
                if target.scheme or target.netloc or not target.path:
                    continue
                path = (document.parent / unquote(target.path)).resolve()
                links += 1
                if not path.is_relative_to(root) or not path.exists():
                    errors.append(
                        f"{name}:{number}: missing or external local target {match[1]}"
                    )
    return errors, expected, links


def main():
    errors, version, links = check(Path(__file__).resolve().parent.parent)
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        return 1
    print(f"Package versions agree at {version}; {links} local Markdown targets exist.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
