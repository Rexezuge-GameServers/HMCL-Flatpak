#!/usr/bin/env bash
# Check upstream HMCL for the latest stable release.
#
# When APPLY_UPSTREAM=1 (scheduled / manual runs) and upstream differs from
# the manifest, the manifest jar url+sha256 and the appdata release entry
# are rewritten in place. When APPLY_UPSTREAM=0 (push events) the manifest
# is treated as the source of truth and nothing is rewritten.
#
# Env overrides (mainly for testing):
#   MANIFEST          path to the flatpak manifest     (default: io.github.rexezuge.HMCL.yml)
#   APPDATA           path to the appstream file       (default: HMCL.appdata.xml)
#   UPSTREAM_REPO     GitHub owner/repo                (default: HMCL-dev/HMCL)
#   APPLY_UPSTREAM    1 = follow upstream, 0 = keep manifest as-is
#   KEEPALIVE_DAYS    push an empty keepalive commit if last commit is older (default: 30)
#   GH_TOKEN/GITHUB_TOKEN  optional, used for the GitHub API and release lookup
#
# Outputs (stdout passthrough + appended to $GITHUB_OUTPUT when set):
#   HMCL_VERSION, HMCL_URL, HMCL_SHA256, CHANGED, KEEPALIVE, RELEASE_EXISTS
set -euo pipefail

MANIFEST="${MANIFEST:-io.github.rexezuge.HMCL.yml}"
APPDATA="${APPDATA:-HMCL.appdata.xml}"
UPSTREAM_REPO="${UPSTREAM_REPO:-HMCL-dev/HMCL}"
APPLY_UPSTREAM="${APPLY_UPSTREAM:-1}"
KEEPALIVE_DAYS="${KEEPALIVE_DAYS:-30}"
TOKEN="${GH_TOKEN:-${GITHUB_TOKEN:-}}"

emit() {
  echo "$1=$2"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "$1=$2" >>"$GITHUB_OUTPUT"
  fi
}

manifest_field() {
  # $1 = manifest file; prints the jar url/sha256 currently pinned
  python3 - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
url = re.search(r"url:\s*(https://github\.com/\S+/releases/download/[^/\s]+/HMCL-[^/\s]+\.jar)", text)
sha = re.search(r"sha256:\s*([0-9a-f]{64})", text)
if not url or not sha:
    sys.exit("manifest: could not find HMCL jar url/sha256")
ver = re.search(r"HMCL-([0-9][^/\s]*)\.jar", url.group(1))
print(f"{ver.group(1)}\t{url.group(1)}\t{sha.group(1)}")
PY
}

IFS=$'\t' read -r CUR_VERSION CUR_URL CUR_SHA256 <<<"$(manifest_field "$MANIFEST")"

VERSION="$CUR_VERSION"
URL="$CUR_URL"
SHA256="$CUR_SHA256"
CHANGED=false

if [ "$APPLY_UPSTREAM" = "1" ]; then
  api="https://api.github.com/repos/${UPSTREAM_REPO}/releases/latest"
  if [ -n "$TOKEN" ]; then
    release_json="$(curl -fsSL -H "Authorization: Bearer ${TOKEN}" -H "Accept: application/vnd.github+json" "$api")"
  else
    release_json="$(curl -fsSL -H "Accept: application/vnd.github+json" "$api")"
  fi

  export RELEASE_JSON="$release_json"
  read -r UP_VERSION UP_URL <<<"$(python3 - "$UPSTREAM_REPO" <<'PY'
import json, os, sys
data = json.loads(os.environ["RELEASE_JSON"])
repo = sys.argv[1]
tag = data["tag_name"]
version = tag[1:] if tag.startswith("v") else tag
for asset in data.get("assets", []):
    if asset["name"] == f"HMCL-{version}.jar":
        print(f"{version}\t{asset['browser_download_url']}")
        break
else:
    sys.exit(f"no HMCL-{version}.jar asset in latest release of {repo}")
PY
)"

  tmp_jar="$(mktemp)"
  trap 'rm -f "$tmp_jar"' EXIT
  curl -fsSL -o "$tmp_jar" "$UP_URL"
  UP_SHA256="$(sha256sum "$tmp_jar" | awk '{print $1}')"

  VERSION="$UP_VERSION"
  URL="$UP_URL"
  SHA256="$UP_SHA256"

  if [ "$UP_VERSION" != "$CUR_VERSION" ] || [ "$UP_SHA256" != "$CUR_SHA256" ]; then
    CHANGED=true
    python3 - "$MANIFEST" "$URL" "$SHA256" <<'PY'
import re, sys
path, url, sha = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
text, n1 = re.subn(
    r"(url:\s*)https://github\.com/\S+/releases/download/[^/\s]+/HMCL-[^/\s]+\.jar",
    r"\g<1>" + url, text, count=1)
text, n2 = re.subn(r"(sha256:\s*)[0-9a-f]{64}", r"\g<1>" + sha, text, count=1)
if n1 != 1 or n2 != 1:
    sys.exit("manifest rewrite failed: expected exactly one jar url and sha256")
open(path, "w", encoding="utf-8").write(text)
PY
    python3 - "$APPDATA" "$VERSION" <<'PY'
import re, sys, datetime
path, version = sys.argv[1], sys.argv[2]
text = open(path, encoding="utf-8").read()
if f'version="{version}"' not in text:
    today = datetime.date.today().isoformat()
    entry = f'    <release date="{today}" version="{version}"/>\n'
    text, n = re.subn(r"(<releases>\n)", r"\g<1>" + entry, text, count=1)
    if n != 1:
        sys.exit("appdata rewrite failed: no <releases> block")
    open(path, "w", encoding="utf-8").write(text)
PY
    echo "Updated manifest to HMCL ${VERSION} (${SHA256})" >&2
  else
    echo "HMCL ${VERSION} already up to date" >&2
  fi
fi

# Keepalive: GitHub disables scheduled workflows after 60 days without repo
# activity. If nothing changed and the last commit is older than the
# threshold, the release job pushes one empty commit to reset the clock.
KEEPALIVE=false
if [ "$CHANGED" != "true" ] && git rev-parse --git-dir >/dev/null 2>&1; then
  last_ts="$(git log -1 --format=%ct 2>/dev/null || true)"
  if [ -n "$last_ts" ]; then
    now_ts="$(date -u +%s)"
    age_days=$(( (now_ts - last_ts) / 86400 ))
    if [ "$age_days" -ge "$KEEPALIVE_DAYS" ]; then
      KEEPALIVE=true
    fi
    echo "Last commit age: ${age_days}d (keepalive threshold: ${KEEPALIVE_DAYS}d)" >&2
  fi
fi

# Does a GitHub release already exist for the target version?
RELEASE_EXISTS=false
if [ -n "$TOKEN" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
  if curl -fsSL -o /dev/null -H "Authorization: Bearer ${TOKEN}" \
      "https://api.github.com/repos/${GITHUB_REPOSITORY}/releases/tags/v${VERSION}" 2>/dev/null; then
    RELEASE_EXISTS=true
  fi
fi

emit HMCL_VERSION "$VERSION"
emit HMCL_URL "$URL"
emit HMCL_SHA256 "$SHA256"
emit CHANGED "$CHANGED"
emit KEEPALIVE "$KEEPALIVE"
emit RELEASE_EXISTS "$RELEASE_EXISTS"
