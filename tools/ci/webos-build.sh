#!/usr/bin/env bash
# Builds the LG TV (webOS) IPK in CI (.forgejo/workflows/webos.yml, .github/workflows/webos.yml).
#
# Env: FLUTTER_WEBOS_COMMIT, WEBOS_NDK_URL, WEBOS_NDK_SHA256, NODE_VERSION, ARES_CLI_VERSION,
# and WEBOS_NDK_LICENSE=accepted. LG's NDK installer shows LG's SDK License Agreement and
# asks; this script answers yes for you, so it only runs once the repository's owner has
# read that agreement and set the variable (see WEBOS.md).
#
# Everything installs under $HOME and is reused when it is already there (a prebuilt image,
# or a runner that keeps its home), so a job mostly just builds.
set -euo pipefail
: "${FLUTTER_WEBOS_COMMIT:?}" "${WEBOS_NDK_URL:?}" "${WEBOS_NDK_SHA256:?}" "${NODE_VERSION:?}" "${ARES_CLI_VERSION:?}"

if [ "${WEBOS_NDK_LICENSE:-}" != accepted ]; then
  echo "::error::LG's webOS NDK comes with LG's SDK License Agreement. Read it (WEBOS.md says where), then set the repository variable WEBOS_NDK_LICENSE to 'accepted'."
  exit 1
fi

root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Retries a network command a few times: one dropped DNS lookup shouldn't fail the job.
retry() {
  local n
  for n in 1 2 3; do
    "$@" && return 0
    [ "$n" -lt 3 ] && { echo "Attempt $n failed: $*; retrying in 10 s."; sleep 10; }
  done
  return 1
}

echo "== webOS NDK"
ndk="$HOME/starfish-sdk"
env_file="$(ls "$ndk"/environment-setup-* 2>/dev/null | head -n 1 || true)"
if [ -n "$env_file" ] && [ "$(cat "$ndk/.liquiflux-ci-sha256" 2>/dev/null)" = "$WEBOS_NDK_SHA256" ]; then
  echo "webOS NDK already installed."
else
  retry curl -fsSL "$WEBOS_NDK_URL" -o "$work/ndk.sh"
  sha="$(sha256sum "$work/ndk.sh" | cut -d' ' -f1)"
  if [ "$sha" != "$WEBOS_NDK_SHA256" ]; then
    echo "::error::The webOS NDK installer changed (got $sha, expected $WEBOS_NDK_SHA256)."
    exit 1
  fi
  rm -rf "$ndk"
  # -y accepts LG's SDK License Agreement (see the check above).
  sh "$work/ndk.sh" -y -d "$ndk"
  rm "$work/ndk.sh"
  printf '%s\n' "$WEBOS_NDK_SHA256" > "$ndk/.liquiflux-ci-sha256"
  env_file="$(ls "$ndk"/environment-setup-* | head -n 1)"
fi
export WEBOS_FLUTTER_NDK_ENV="$env_file"

echo "== Node $NODE_VERSION and the webOS CLI (ares) $ARES_CLI_VERSION"
# ares wants Node 14 to 16, older than a runner image's own.
node_dir="$HOME/node-v$NODE_VERSION-linux-x64"
if [ ! -x "$node_dir/bin/node" ]; then
  retry curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-x64.tar.xz" -o "$work/node.tar.xz"
  tar -xJf "$work/node.tar.xz" -C "$HOME"
fi
export PATH="$node_dir/bin:$PATH"
if [ "$(ares --version 2>/dev/null | grep -o '[0-9][0-9.]*' | head -n 1)" != "$ARES_CLI_VERSION" ]; then
  # --ignore-scripts: the only install script that matters is ssh2's optional native speed-up
  # (cpu-features), which ran under the runner image's newer Node and failed; ssh2 works without it.
  retry npm install -g --no-audit --no-fund --ignore-scripts "@webos-tools/cli@$ARES_CLI_VERSION"
fi
ares --version

echo "== flutter-webos"
fw="$HOME/flutter-webos"
if [ "$(git -C "$fw" rev-parse HEAD 2>/dev/null)" = "$FLUTTER_WEBOS_COMMIT" ]; then
  echo "flutter-webos already at $FLUTTER_WEBOS_COMMIT."
else
  [ -d "$fw/.git" ] || retry git clone -q https://github.com/lg-flutter-webos/flutter-webos.git "$fw"
  git -C "$fw" cat-file -e "$FLUTTER_WEBOS_COMMIT^{commit}" 2>/dev/null \
    || retry git -C "$fw" fetch -q origin
  git -C "$fw" checkout -q --detach "$FLUTTER_WEBOS_COMMIT"
fi
export PATH="$fw/bin:$PATH"
# The first call clones Flutter and downloads the Dart SDK; precache fetches LG's engine.
# Each has a time limit: run 145 sat for 15 minutes on a download that had stopped.
retry timeout 600 flutter-webos --version
retry timeout 900 flutter-webos precache
flutter-webos doctor -v || true

"$root/tools/build-webos.sh"
