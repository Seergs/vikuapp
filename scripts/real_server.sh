#!/usr/bin/env bash
# Starts and stops a disposable local Vikunja server for the real-server UI
# tests. Each start downloads (and caches) the pinned macOS binary for the
# profile, verifies its checksum, and runs it on loopback with a brand-new
# SQLite database, so no state survives between runs.
#
#   scripts/real_server.sh start <profile> [port]
#   scripts/real_server.sh stop <profile>
#
# Profiles and pinned versions live in .github/real-server-profiles.json.
# `start` prints `VIKU_REAL_SERVER_URL=...`, `VIKU_REAL_SERVER_VERSION=...` and
# `VIKU_REAL_SERVER_EXPECTS_API_V2=true|false` on stdout, ready to append to
# `$GITHUB_ENV`. Any failure to download, verify or boot the server exits with
# status 2, so CI can tell a provisioning problem apart from a test failure.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manifest="$repo_root/.github/real-server-profiles.json"
root="${VIKU_REAL_SERVER_ROOT:-$repo_root/DerivedData/RealServer}"

usage() {
  echo "usage: $0 start <profile> [port] | stop <profile>" >&2
  exit 64
}

fail() {
  echo "real server: $*" >&2
  exit 2
}

[[ $# -ge 2 ]] || usage
command="$1"
profile="$2"
[[ "$profile" =~ ^[a-z0-9-]+$ ]] || usage
state="$root/$profile"
pid_file="$state/server.pid"

stop_server() {
  if [[ -f "$pid_file" ]]; then
    local pid
    pid="$(cat "$pid_file")"
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid"
      for _ in $(seq 1 20); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.25
      done
      kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
  fi
  rm -rf "$state/data"
}

case "$command" in
  stop)
    stop_server
    exit 0
    ;;
  start)
    ;;
  *)
    usage
    ;;
esac

port="${3:-3456}"
[[ "$port" =~ ^[0-9]+$ ]] || usage

version="$(jq -er --arg p "$profile" '.[$p].version | strings' "$manifest")" ||
  fail "unknown profile '$profile' in $manifest"
expects_api_v2="$(jq -er --arg p "$profile" '.[$p].expectsAPIV2 | booleans | tostring' "$manifest")" ||
  fail "missing expectsAPIV2 for profile '$profile'"
case "$(uname -m)" in
  arm64) arch=arm64 ;;
  x86_64) arch=amd64 ;;
  *) fail "unsupported architecture $(uname -m)" ;;
esac
checksum="$(jq -er --arg p "$profile" --arg a "$arch" \
  '.[$p].sha256[$a] | strings | select(test("^[0-9a-f]{64}$"))' "$manifest")" ||
  fail "missing $arch checksum for profile '$profile'"

asset="vikunja-v$version-darwin-10.15-$arch"
archive="$root/cache/$asset-full.zip"
binary="$root/cache/$asset/$asset"

if [[ ! -x "$binary" ]]; then
  mkdir -p "$root/cache"
  if [[ ! -f "$archive" ]]; then
    curl --fail --silent --show-error --location --proto "=https" --proto-redir "=https" \
      --retry 2 --output "$archive.partial" \
      "https://github.com/go-vikunja/vikunja/releases/download/v$version/$asset-full.zip" ||
      fail "cannot download Vikunja $version"
    mv "$archive.partial" "$archive"
  fi
  if ! printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c - >/dev/null; then
    rm -f "$archive"
    fail "checksum mismatch for $asset"
  fi
  rm -rf "$root/cache/$asset"
  unzip -oq "$archive" -d "$root/cache/$asset" || fail "cannot unpack $asset"
  chmod +x "$binary"
fi

stop_server
mkdir -p "$state/data"
log="$state/server.log"
url="http://127.0.0.1:$port"
secret="$(openssl rand -hex 32)"

(
  cd "$state/data"
  VIKUNJA_SERVICE_ROOTPATH="$state/data" \
  VIKUNJA_SERVICE_INTERFACE="127.0.0.1:$port" \
  VIKUNJA_SERVICE_PUBLICURL="$url/" \
  VIKUNJA_SERVICE_SECRET="$secret" \
  VIKUNJA_SERVICE_JWTSECRET="$secret" \
  VIKUNJA_SERVICE_ENABLEREGISTRATION=true \
  VIKUNJA_DATABASE_TYPE=sqlite \
  VIKUNJA_DATABASE_PATH="$state/data/vikunja.db" \
  VIKUNJA_FILES_BASEPATH="$state/data/files" \
  nohup "$binary" >"$log" 2>&1 &
  echo $! >"$pid_file"
)

reported=""
for _ in $(seq 1 120); do
  if ! kill -0 "$(cat "$pid_file")" 2>/dev/null; then
    tail -n 20 "$log" >&2 || true
    fail "Vikunja $version exited during startup"
  fi
  if reported="$(curl --fail --silent --max-time 2 "$url/api/v1/info" | jq -er '.version')"; then
    break
  fi
  reported=""
  sleep 0.5
done

if [[ -z "$reported" ]]; then
  tail -n 20 "$log" >&2 || true
  stop_server
  fail "Vikunja $version did not become ready on $url"
fi
if [[ "${reported#v}" != "$version" ]]; then
  stop_server
  fail "expected Vikunja $version but the server reports $reported"
fi

echo "VIKU_REAL_SERVER_URL=$url"
echo "VIKU_REAL_SERVER_VERSION=$version"
echo "VIKU_REAL_SERVER_EXPECTS_API_V2=$expects_api_v2"
