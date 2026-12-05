#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="${1:-$repo_root/DerivedData/VisualBaselines}"
manifest="${2:-$repo_root/.github/visual-baselines.json}"
url="$(jq -er '.url | strings | select(startswith("https://"))' "$manifest")"
checksum="$(jq -er '.sha256 | strings | select(test("^[0-9a-f]{64}$"))' "$manifest")"

temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT
archive="$temp_dir/baselines.zip"

curl --fail --silent --show-error --location --proto "=https" --proto-redir "=https" \
  --retry 2 --output "$archive" "$url"
printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c -

mkdir -p "$destination"
unzip -oq "$archive" -d "$destination"
