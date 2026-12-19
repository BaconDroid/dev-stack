#!/bin/sh
# Prints KEY=VALUE for each baked tool, resolved to its latest upstream release.
# build.sh and CI turn each line into a --build-arg. Export PIN_<NAME> to pin one.
set -eu

# Never let a stalled connection burn the CI job: curl's default connect
# timeout is 300 s. Retry transient failures, fail fast per attempt.
curl_retry() {
    curl -fsSL --connect-timeout 10 --max-time 30 --retry 3 --retry-delay 2 "$@"
}

github_tag() {
    url=$(curl_retry -I -o /dev/null -w '%{url_effective}' \
        "https://github.com/$1/releases/latest")
    printf '%s' "${url##*/}"
}

emit() {
    [ -n "$2" ] || { echo "versions.sh: $1 resolved to nothing" >&2; exit 1; }
    pinned=$(printenv "PIN_$1" || true)
    printf '%s=%s\n' "$1" "${pinned:-$2}"
}

emit GH_VERSION "$(github_tag cli/cli | sed 's/^v//')"

# Pinned to the last release whose Web UI authenticates with the
# opencode_session cookie (2.6.0 dropped the cookie: --pin 2.5.1). Track the
# upstream fix before lifting this; PIN_OPENCODE_VERSION overrides.
export PIN_OPENCODE_VERSION="${PIN_OPENCODE_VERSION:-2.5.1}"

emit OPENCODE_VERSION "$(
    curl_retry https://opencode.ai/update/api/latest/cli/npm \
        | sed -n 's/.*"version":"\([^"]*\)".*/\1/p'
)"

# api.github.com is rate limited per IP, and CI runners share IPs, so the
# unauthenticated call returned 403 and the whole build failed. Use the token CI
# already has; fall back to the plain call for a local run.
github_api() {
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        curl_retry -H "Authorization: Bearer ${GITHUB_TOKEN}" "$1"
    else
        curl_retry "$1"
    fi
}

emit ORCA_VERSION "$(github_tag stablyai/orca)"
emit AIDOKU_CLI_REV "$(github_api 'https://api.github.com/repos/Aidoku/aidoku-rs/commits?per_page=1' | grep -m1 '"sha"' | cut -d'"' -f4)"

emit RUST_VERSION "$(
    curl_retry https://static.rust-lang.org/dist/channel-rust-stable.toml \
        | awk '/^\[pkg\.rustc\]/{getline; print}' \
        | sed -n 's/^version = "\([0-9][0-9.]*\).*/\1/p'
)"

emit ACTIONLINT_VERSION "$(github_tag rhysd/actionlint | sed 's/^v//')"
emit STYLUA_VERSION "$(github_tag JohnnyMorganz/StyLua | sed 's/^v//')"
emit SELENE_VERSION "$(github_tag Kampfkarren/selene | sed 's/^v//')"
emit LUA_LS_VERSION "$(github_tag LuaLS/lua-language-server | sed 's/^v//')"
emit UV_VERSION "$(github_tag astral-sh/uv | sed 's/^v//')"
emit RUFF_VERSION "$(github_tag astral-sh/ruff | sed 's/^v//')"
emit BASEDPYRIGHT_VERSION "$(github_tag detachhead/basedpyright | sed 's/^v//')"
