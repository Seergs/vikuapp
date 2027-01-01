#!/usr/bin/env python3
"""Finds user-facing string literals in a Swift module that aren't resolved
through that module's own String Catalog.

Three kinds of call are checked when their first argument is a literal:

  - SwiftUI views and modifiers that take a title (`Text("…")`,
    `Toggle("…")`, `.navigationTitle("…")`, see LOCALIZED_CALLS).
  - `String(localized: "…")`, wherever it appears.
  - `.show("…")`, the toast API. It takes a plain `String`, so a literal there
    is never translated, whatever the catalog holds.

The first two are localized only when they pass `bundle: .module` AND the
literal is a key in the module's `Localizable.xcstrings`. Anything else is
reported:

  - no `bundle: .module` in the call: the string resolves against the app
    bundle, so the package's catalog is never consulted. Not required with
    `--main-bundle`, for the app target, where that bundle is the right one.
  - the key is missing from the module's catalog: the string silently renders
    in English, even if a sibling module's catalog has it.

This scans whole files, so a literal on the line after `Text(` is still seen.
It can't follow a literal that reaches the UI through a variable, a ternary,
or a custom function; those need a review.

Usage: check_package_literals.py [--main-bundle] <Sources dir> [Localizable.xcstrings]
Prints one `path:line: reason: literal` per offending call. No catalog argument
(or a missing file) means every call with a literal is checked against an
empty key set.
"""
import json
import os
import re
import sys

LOCALIZED_CALLS = (
    "Button", "ContentUnavailableView", "DatePicker", "DisclosureGroup", "GroupBox",
    "Label", "LabeledContent", "Link", "Menu", "NavigationLink", "Picker",
    "ProgressView", "Section", "SecureField", "Stepper", "Text", "TextField", "Toggle",
)
LOCALIZED_MODIFIERS = (
    "accessibilityHint", "accessibilityLabel", "accessibilityValue", "alert",
    "confirmationDialog", "help", "navigationTitle",
)
CALL_RE = re.compile(
    r'(?P<toast>\.show)\(\s*(?=")'
    r'|\bString\(\s*localized:\s*(?=")'
    rf'|(?:\b(?:{"|".join(LOCALIZED_CALLS)})|\.(?:{"|".join(LOCALIZED_MODIFIERS)}))\(\s*(?=")'
)
BUNDLE_RE = re.compile(r'bundle:\s*\.module')
# Format specifiers (%@, %lld, %d, %1$@, ...) collapse to one token so an
# Int-interpolated call site matches its catalog key regardless of specifier.
FORMAT_RE = re.compile(r'%(?:\d+\$)?l*[@dfsu]')
ESCAPES = {"n": "\n", "t": "\t"}


def read_string(text: str, start: int) -> tuple[str, int]:
    """Returns the string literal opening at `start` as a catalog key, with
    each interpolation replaced by `%@`, and the index just past it."""
    key = []
    index = start + 1
    while index < len(text) and text[index] != '"':
        if text[index] != "\\":
            key.append(text[index])
            index += 1
        elif text.startswith("\\(", index):
            key.append("%@")
            index = find_call_close(text, index + 1) + 1
        else:
            escaped = text[index + 1:index + 2]
            key.append(ESCAPES.get(escaped, escaped))
            index += 2
    return "".join(key), index + 1


def find_call_close(text: str, open_index: int) -> int:
    """Index of the `)` matching the `(` at `open_index`, skipping strings."""
    depth = 0
    index = open_index
    while index < len(text):
        char = text[index]
        if char == '"':
            _, index = read_string(text, index)
            continue
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index
        index += 1
    return len(text)


def load_keys(catalog_path: str | None) -> set[str]:
    if not catalog_path or not os.path.exists(catalog_path):
        return set()
    with open(catalog_path, encoding="utf-8") as f:
        strings = json.load(f).get("strings", {})
    return {FORMAT_RE.sub("%@", key) for key in strings}


def is_commented(text: str, index: int) -> bool:
    line_start = text.rfind("\n", 0, index) + 1
    return text[line_start:index].lstrip().startswith("//")


def scan_text(text: str, keys: set[str], needs_bundle: bool = True):
    for match in CALL_RE.finditer(text):
        if is_commented(text, match.start()):
            continue
        literal, _ = read_string(text, match.end())
        if not literal:
            continue
        line = text.count("\n", 0, match.start()) + 1
        open_index = text.index("(", match.start())
        args = text[open_index:find_call_close(text, open_index)]
        if match["toast"]:
            yield line, "toast literal is never localized", literal
        elif needs_bundle and not BUNDLE_RE.search(args):
            yield line, "no bundle: .module", literal
        elif FORMAT_RE.sub("%@", literal) not in keys:
            yield line, "key missing from catalog", literal


def main() -> None:
    args = sys.argv[1:]
    needs_bundle = "--main-bundle" not in args
    paths = [arg for arg in args if arg != "--main-bundle"]
    keys = load_keys(paths[1] if len(paths) > 1 else None)
    for dirpath, _, filenames in os.walk(paths[0]):
        for filename in sorted(filenames):
            if not filename.endswith(".swift"):
                continue
            path = os.path.join(dirpath, filename)
            with open(path, encoding="utf-8") as f:
                text = f.read()
            for line, reason, literal in scan_text(text, keys, needs_bundle):
                print(f"{path}:{line}: {reason}: {literal!r}")


if __name__ == "__main__":
    main()
