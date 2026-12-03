#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manifest="$repo_root/.github/visual-baselines.json"
output_root="$repo_root/DerivedData/VisualBaselineUpdates"

usage() {
  cat <<'EOF'
Usage: scripts/update_visual_baselines.sh [--upload] [Suite[/testMethod] ...]
       scripts/update_visual_baselines.sh --activate CANDIDATE_DIRECTORY

Prepare a ZIP for manual upload, or use --upload to publish it to R2.
With no test selectors, record the whole snapshot suite.
After manual upload, --activate checks the public ZIP and updates the manifest.
Automatic upload uses AWS CLI credentials and VIKU_R2_BUCKET / VIKU_R2_ENDPOINT.
EOF
}

activate() {
  local candidate="$1"
  if ! cmp -s "$manifest" "$candidate/base-manifest.json"; then
    printf 'The baseline manifest changed since recording. Prepare a new update.\n' >&2
    return 1
  fi

  temp_manifest="$(mktemp "$repo_root/.github/.visual-baselines.XXXXXX")"
  install -m 644 "$candidate/visual-baselines.json" "$temp_manifest"
  "$repo_root/scripts/fetch_visual_baselines.sh" "$work_dir/published" "$temp_manifest"

  if ! mkdir "$output_root/activation.lock"; then
    printf 'Another baseline activation holds the lock. Try again.\n' >&2
    return 1
  fi
  activation_lock="$output_root/activation.lock"
  if ! cmp -s "$manifest" "$candidate/base-manifest.json"; then
    printf 'The baseline manifest changed during verification. Prepare a new update.\n' >&2
    return 1
  fi

  mv "$temp_manifest" "$manifest"
  printf 'Updated .github/visual-baselines.json. Include it in your PR.\n'
}

upload=false
candidate_to_activate=""
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --activate)
    if [[ $# != 2 || ! -d "$2" ]]; then
      usage >&2
      exit 2
    fi
    candidate_to_activate="$2"
    shift 2
    ;;
  --upload)
    command -v aws >/dev/null || { printf 'Install AWS CLI to use --upload.\n' >&2; exit 2; }
    : "${VIKU_R2_BUCKET:?Set VIKU_R2_BUCKET to the R2 bucket name}"
    : "${VIKU_R2_ENDPOINT:?Set VIKU_R2_ENDPOINT to the R2 S3 endpoint}"
    upload=true
    shift
    ;;
esac

test_selectors=()
for selector in "$@"; do
  if [[ ! "$selector" =~ ^[A-Za-z_][A-Za-z_0-9]*(/[A-Za-z_][A-Za-z_0-9]*)?$ ]]; then
    usage >&2
    exit 2
  fi
  test_selectors+=("-only-testing:VikuSnapshotTests/$selector")
done

mkdir -p "$output_root"
work_dir="$(mktemp -d "$output_root/.work.XXXXXX")"
temp_manifest=""
activation_lock=""
cleanup() {
  if [[ -n "$activation_lock" ]]; then rmdir "$activation_lock"; fi
  if [[ -n "$temp_manifest" ]]; then rm -f "$temp_manifest"; fi
  rm -rf "$work_dir"
}
trap cleanup EXIT

if [[ -n "$candidate_to_activate" ]]; then
  activate "$candidate_to_activate"
  exit 0
fi

xcode_version="$(xcodebuild -version)"
if [[ "${xcode_version%%$'\n'*}" != 'Xcode 26.2' ]]; then
  printf 'Select Xcode 26.2 (the CI version) before recording.\n' >&2
  exit 1
fi

base="$work_dir/base"
recorded="$work_dir/recorded"
merged="$work_dir/merged"
cp "$manifest" "$work_dir/base-manifest.json"
"$repo_root/scripts/fetch_visual_baselines.sh" "$base" "$work_dir/base-manifest.json"
mkdir -p "$recorded"

TEST_RUNNER_VIKU_RECORD_SNAPSHOTS=1 \
TEST_RUNNER_VIKU_SNAPSHOT_DIRECTORY="$recorded" \
xcodebuild test \
  -project "$repo_root/Viku.xcodeproj" \
  -scheme VikuSnapshotTests \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.2' \
  -testLanguage en \
  -testRegion US \
  -parallel-testing-enabled NO \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  ${test_selectors[@]+"${test_selectors[@]}"}

if [[ -z "$(find "$recorded" -type f -name '*.png' -print -quit)" ]]; then
  printf 'No snapshots were recorded. Check the test selectors.\n' >&2
  exit 1
fi

mkdir -p "$merged"
if [[ $# -gt 0 ]]; then
  cp -R "$base/." "$merged"
fi
cp -R "$recorded/." "$merged"
printf 'Snapshot changes:\n'
if (cd "$work_dir" && diff -qr base merged); then
  printf 'The snapshots match the published baseline. No ZIP is needed.\n'
  exit 0
else
  diff_status=$?
  if [[ "$diff_status" != 1 ]]; then
    exit "$diff_status"
  fi
fi

archive="$work_dir/baselines.zip"
(
  cd "$merged"
  TZ=UTC find . -type f -name '*.png' -exec touch -t 200001010000 {} +
  TZ=UTC find . -type f -name '*.png' -print | cut -c3- | LC_ALL=C sort |
    TZ=UTC zip -q -X "$archive" -@
)
checksum="$(shasum -a 256 "$archive" | cut -d ' ' -f 1)"
object_key="$checksum.zip"
base_url="$(jq -er '.url' "$work_dir/base-manifest.json")"
jq -n --arg url "${base_url%/*}/$object_key" --arg sha "$checksum" \
  '{url: $url, sha256: $sha}' > "$work_dir/visual-baselines.json"

candidate="$(mktemp -d "$output_root/update.XXXXXX")"
mv "$archive" "$candidate/$object_key"
mv "$work_dir/"{base-manifest,visual-baselines}.json "$candidate/"
mv "$recorded" "$candidate/recorded"
printf 'ZIP: %s\nSHA-256: %s\n' "$candidate/$object_key" "$checksum"
printf 'After upload, run: scripts/update_visual_baselines.sh --activate %q\n' "$candidate"

if [[ "$upload" == true ]]; then
  aws s3 cp "$candidate/$object_key" "s3://$VIKU_R2_BUCKET/$object_key" \
    --endpoint-url "$VIKU_R2_ENDPOINT" --region auto
  activate "$candidate"
fi
