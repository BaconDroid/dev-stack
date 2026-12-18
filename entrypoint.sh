#!/bin/sh
# dev-stack entrypoint: seed git/gh auth from the environment, then start the
# Orca runtime in headless mode (docs/reference/headless-linux-server.md).
set -eu

export LANG=C.UTF-8
export LC_ALL=C.UTF-8
export PATH="/root/.opencode/bin:${PATH}"

# A stale OPENCODE_CONFIG (file deleted, or a template pointing at a path that
# never existed) makes every agent run fail on config load. Drop it with a
# warning instead of starting in a broken state; the base config still applies.
if [ -n "${OPENCODE_CONFIG:-}" ] && [ ! -r "${OPENCODE_CONFIG}" ]; then
    echo "dev-stack: OPENCODE_CONFIG=${OPENCODE_CONFIG} is not readable, ignoring it" >&2
    unset OPENCODE_CONFIG
fi

# Seed a provider key into opencode's credential store under its provider id.
# One atomic write per call, merged with jq so keys for other providers are kept.
# The secret is read from jq's own environment, never interpolated into a command
# line, and the file is left mode 600.
seed_provider_key() {
    provider_id="$1"
    env_name="$2"
    auth_file="${XDG_DATA_HOME:-/root/.local/share}/opencode/auth.json"
    mkdir -p "$(dirname "${auth_file}")"
    [ -s "${auth_file}" ] || echo '{}' > "${auth_file}"
    if jq --arg id "${provider_id}" --arg var "${env_name}" \
        '.[$id] = {type: "api", key: env[$var]}' "${auth_file}" > "${auth_file}.tmp"; then
        chmod 600 "${auth_file}.tmp"
        mv "${auth_file}.tmp" "${auth_file}"
    else
        rm -f "${auth_file}.tmp"
        echo "dev-stack: could not seed ${env_name} into ${auth_file}" >&2
    fi
}
# open-design (https://go.open-design.ai/), one provider id.
if [ -n "${OPEN_DESIGN_API_KEY:-}" ]; then
    seed_provider_key open-design OPEN_DESIGN_API_KEY
fi
# AIReiter (https://aireiter.com/coding-plan): one plan, one key, two provider
# ids - the OpenAI-compatible endpoint and the Anthropic Messages one - so both
# legs are seeded from the same variable.
if [ -n "${AIREITER_API_KEY:-}" ]; then
    seed_provider_key aireiter AIREITER_API_KEY
    seed_provider_key aireiter-anthropic AIREITER_API_KEY
fi
# QCode (https://qcode.cc/en/pricing), one key for every model family. The
# config declares two providers - `qcode` on the Anthropic Messages leg and
# `qcode-chat` on the OpenAI-compatible one - and both read the same variable,
# so both are seeded from it; seeding keeps the key beside the others for a
# config that stops doing so.
if [ -n "${QCODE_API_KEY:-}" ]; then
    seed_provider_key qcode QCODE_API_KEY
    seed_provider_key qcode-chat QCODE_API_KEY
fi
# Alibaba Cloud Model Studio Token Plan
# (https://www.alibabacloud.com/help/en/model-studio/token-plan-overview), one
# key for the whole plan. opencode ships the provider as `alibaba-token-plan`
# and reads ALIBABA_TOKEN_PLAN_API_KEY itself, so seeding only keeps the key
# beside the others for a config that drops that convention; the single id
# covers every leg the plan publishes - OpenAI-compatible, Responses and
# Anthropic Messages - so one entry authenticates all of them.
if [ -n "${ALIBABA_TOKEN_PLAN_API_KEY:-}" ]; then
    seed_provider_key alibaba-token-plan ALIBABA_TOKEN_PLAN_API_KEY
fi

# OpenCode Go and Command Code GOAT already authenticate through opencode's
# built-in provider definitions, which read OPENCODE_API_KEY and CMD_API_KEY from
# the environment. They are seeded as well so every subscription lives in the
# same store, and so a config override that drops the built-in convention still
# finds the key.
if [ -n "${OPENCODE_API_KEY:-}" ]; then
    seed_provider_key opencode-go OPENCODE_API_KEY
fi
if [ -n "${CMD_API_KEY:-}" ]; then
    seed_provider_key commandcode CMD_API_KEY
fi
# Secrets opencode does not manage (gh token, Gmail, the server password) live in
# one JSON file beside auth.json. Non-empty environment wins and rewrites the
# entry; empty or missing keeps what is stored, so a recreate with blank template
# fields never loses a key.
# GITLAB_TOKEN/GITLAB_INSTANCE_URL: names opencode's gitlab provider reads.
# GITLAB_HOST was never consumed by anything and is gone.
SECRETS_FILE="${XDG_DATA_HOME:-/root/.local/share}/opencode/dev-stack-secrets.json"
SECRET_NAMES="GITHUB_PERSONAL_ACCESS_TOKEN GITLAB_TOKEN GITLAB_INSTANCE_URL GMAIL_APP_PASSWORD GMAIL_OAUTH_CLIENT_JSON OPENCODE_SERVER_PASSWORD ORCA_PAIRING_ADDRESS UNIFI_API_KEY OPENCODE_API_KEY CMD_API_KEY"

seed_secret() {
    env_name="$1"
    value="$(printenv "${env_name}" 2>/dev/null || true)"
    [ -n "${value}" ] || return 0
    mkdir -p "$(dirname "${SECRETS_FILE}")"
    if ! jq -e . "${SECRETS_FILE}" >/dev/null 2>&1; then
        echo '{}' > "${SECRETS_FILE}"
    fi
    if jq --arg id "${env_name}" --arg var "${env_name}" \
        '.[$id] = env[$var]' "${SECRETS_FILE}" > "${SECRETS_FILE}.tmp"; then
        chmod 600 "${SECRETS_FILE}.tmp"
        mv "${SECRETS_FILE}.tmp" "${SECRETS_FILE}"
    else
        rm -f "${SECRETS_FILE}.tmp"
        echo "dev-stack: could not persist ${env_name}" >&2
    fi
}

# Container environment is frozen at creation, so the stored values have to be
# exported before anything forks, or only this shell would see them.
restore_secret() {
    env_name="$1"
    [ -s "${SECRETS_FILE}" ] || return 0
    [ -z "$(printenv "${env_name}" 2>/dev/null || true)" ] || return 0
    stored="$(jq -r --arg k "${env_name}" '.[$k] // empty' "${SECRETS_FILE}" 2>/dev/null || true)"
    [ -n "${stored}" ] || return 0
    export "${env_name}=${stored}"
}

for secret_name in ${SECRET_NAMES}; do
    seed_secret "${secret_name}"
    restore_secret "${secret_name}"
done

# # SSH: the identity stays on the host, mounted read-only at /host-ssh, while the
# container's own ~/.ssh is a writable volume, so known_hosts and config survive
# a recreate and no private key is ever copied into the container's storage.
if [ -d /host-ssh ]; then
    mkdir -p /root/.ssh
    chmod 700 /root/.ssh
    if [ ! -f /root/.ssh/config ]; then
        {
            echo "Host *"
            echo "    IdentitiesOnly yes"
            for candidate in /host-ssh/id_ed25519 /host-ssh/oc /host-ssh/unraidbackup_id_ed25519; do
                [ -f "${candidate}" ] && echo "    IdentityFile ${candidate}"
            done
        } > /root/.ssh/config
        chmod 600 /root/.ssh/config
    fi
    if [ ! -f /root/.ssh/known_hosts ] && [ -f /host-ssh/known_hosts ]; then
        cp /host-ssh/known_hosts /root/.ssh/known_hosts
        chmod 600 /root/.ssh/known_hosts
    fi
fi

# # `sh entrypoint.sh --seed-only` runs the credential seeding and stops: it exists
# so the seeding above can be exercised without starting the runtime.
if [ "${1:-}" = "--seed-only" ]; then
    exit 0
fi
# Git identity for commits made by the agents.
GIT_USER_NAME="${GIT_USER_NAME:-BaconDroid}"
GIT_USER_EMAIL="${GIT_USER_EMAIL:-11067111+BaconDroid@users.noreply.github.com}"
git config --global user.name "${GIT_USER_NAME}"
git config --global user.email "${GIT_USER_EMAIL}"

# Seed gh from the token and install git's credential helper (HTTPS clones).
if [ -n "${GITHUB_PERSONAL_ACCESS_TOKEN:-}" ]; then
    printf '%s' "${GITHUB_PERSONAL_ACCESS_TOKEN}" | gh auth login --with-token 2>/dev/null || true
    gh auth setup-git 2>/dev/null || true
fi

# Optional headless opencode server, for direct TUI/web attach on its own port.
if [ -n "${OPENCODE_SERVE_PORT:-}" ]; then
    opencode serve --port "${OPENCODE_SERVE_PORT}" --hostname 0.0.0.0 >/var/log/opencode-serve.log 2>&1 &
fi

# opencode v2 authenticates from its own credential store, not from auth.json:
# a key written to auth.json alone answers "missing_api_key". Push every stored
# provider key into the store through the local API once the server answers.
# The key goes in the JSON body read by the CLI, never on its own command line.
sync_credential_store() {
    [ -n "${OPENCODE_SERVE_PORT:-}" ] || return 0
    auth_file="${XDG_DATA_HOME:-/root/.local/share}/opencode/auth.json"
    [ -s "${auth_file}" ] || return 0

    waited=0
    while [ "$waited" -lt 30 ]; do
        # /health answers unauthenticated; /api/* needs the server's own token.
        if curl -sf -o /dev/null "http://127.0.0.1:${OPENCODE_SERVE_PORT}/health" 2>/dev/null; then
            break
        fi
        sleep 1
        waited=$((waited + 1))
    done
    [ "$waited" -lt 30 ] || { echo "dev-stack: opencode API not reachable, credential sync skipped" >&2; return 0; }

    existing="$(opencode auth export 2>/dev/null | jq -r '.[].integrationID' 2>/dev/null | sort | tr '\n' ' ')"
    for provider_id in $(jq -r 'keys[]' "${auth_file}" 2>/dev/null); do
        key="$(jq -r --arg p "${provider_id}" '.[$p].key // empty' "${auth_file}")"
        [ -n "${key}" ] || continue
        case " ${existing} " in
            *" ${provider_id} "*) continue ;;
        esac
        body="$(mktemp)"; chmod 600 "${body}"
        jq -c -n --arg id "${provider_id}" --arg k "${key}" \
            '{integrationID:$id, label:$id, value:{type:"key", key:$k}, activate:true}' > "${body}"
        if opencode api post /api/credential --data "$(cat "${body}")" >/dev/null 2>&1; then
            echo "dev-stack: registered ${provider_id} in the credential store" >&2
        else
            echo "dev-stack: could not register ${provider_id}" >&2
        fi
        rm -f "${body}"
        unset key
    done
}
sync_credential_store

# Optional tooling, opt-in like ORCA_ENABLE. Everything that was once baked and
# is not needed to sit in the image now lives here, in one group per reason, so
# the lean image stays small without losing a capability outright. Each block is
# idempotent: a second start finds the tool and does nothing.
#   EXTRA_TOOLS=1           g++ cmake git-lfs gdb glab golang-go python3-poetry sqlfluff rsync pytest
#                           + hadolint, golangci-lint, sqlx-cli, cross, cargo-deny, flamegraph,
#                           mdbook-admonish, clang, mold, sshpass, mdbook, playwright + browsers
#   EXTRA_TOOLS_SOURCES=1   Dart SDK (Mangayomi) + nix-bin + remaining LSPs
is_on() {
    case "$1" in
        1|true|TRUE|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

if is_on "${EXTRA_TOOLS:-0}"; then
    set +e
    (
    rc=0
    warn() { echo "dev-stack: $*" >&2; rc=1; }
    if ! dpkg -s g++ cmake git-lfs gdb glab golang-go python3-poetry sqlfluff \
        rsync python3-pytest clang mold sshpass mdbook libssl-dev \
        >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS=1, installing g++ cmake git-lfs gdb glab golang-go poetry sqlfluff rsync pytest clang mold sshpass mdbook libssl-dev" >&2
        apt-get update || warn "apt-get update failed; continuing"
        apt-get install -y --no-install-recommends \
            g++ cmake git-lfs gdb glab golang-go python3-poetry sqlfluff \
            rsync python3-pytest clang mold sshpass mdbook libssl-dev \
            || warn "apt-get install failed; continuing"
        rm -rf /var/lib/apt/lists/*
        if [ ! -f /root/.sqlfluff ] && [ ! -f /root/.config/sqlfluff ]; then
            printf '%s\n' '[sqlfluff]' 'dialect = tsql' > /root/.sqlfluff \
                || warn "could not write ~/.sqlfluff; continuing"
        fi
    fi
    if ! command -v golangci-lint >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS=1, installing golangci-lint" >&2
        env GOBIN=/usr/local/bin go install \
            github.com/golangci/golangci-lint/v2/cmd/golangci-lint@latest \
            || warn "golangci-lint go install failed; continuing"
    fi
    # hadolint is not packaged in Debian, so its release tag is resolved here
    # instead of baked as a build arg: the image carries no version for a tool
    # it does not ship.
    if [ ! -x /usr/local/bin/hadolint ]; then
        hadolint_tag="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
            https://github.com/hadolint/hadolint/releases/latest)" || hadolint_tag=""
        case "${hadolint_tag##*/}" in
            v*)
                echo "dev-stack: fetching hadolint ${hadolint_tag##*/}" >&2
                if curl -fsSL -o /usr/local/bin/hadolint \
                    "https://github.com/hadolint/hadolint/releases/download/${hadolint_tag##*/}/hadolint-linux-x86_64"; then
                    chmod 0755 /usr/local/bin/hadolint || warn "could not chmod hadolint; continuing"
                else
                    warn "hadolint download failed; continuing"
                fi
                ;;
            *) warn "could not resolve the hadolint release tag; continuing" ;;
        esac
    fi
    for crate in sqlx-cli cross cargo-deny flamegraph mdbook-admonish; do
        case "$crate" in
            sqlx-cli)      bin=sqlx ;;
            flamegraph)    bin=cargo-flamegraph ;;
            *)             bin=$crate ;;
        esac
        if ! command -v "$bin" >/dev/null 2>&1; then
            echo "dev-stack: EXTRA_TOOLS=1, cargo install $crate" >&2
            cargo install "$crate" || warn "cargo install $crate failed; continuing"
        fi
    done
    if ! command -v playwright >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS=1, installing Playwright" >&2
        npm install -g playwright || warn "npm install -g playwright failed; continuing"
        rm -rf /root/.npm /tmp/node-compile-cache
    fi
    if ! ls /root/.cache/ms-playwright/chromium-* >/dev/null 2>&1 \
        || ! ls /root/.cache/ms-playwright/firefox-* >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS=1, downloading Playwright browsers (chromium, firefox)" >&2
        playwright install --with-deps chromium firefox \
            || warn "playwright browser install failed; continuing"
    fi
    exit "$rc"
    )
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
        echo "dev-stack: EXTRA_TOOLS=1 incomplete (rc=$rc); continuing without every optional tool" >&2
    fi
fi

# Dart serves Mangayomi sources written in Dart. Not packaged in Debian, so the
# SDK comes from its stable channel with the version resolved at install time.
# nix serves rakuyomi's KOReader harness: tools/run-koreader-with-plugin.sh ends
# in `nix run .#rakuyomi.koreader-with-plugin`. Its store lives on /nix, so mount
# a volume there or every recreate re-realises the flake.
if is_on "${EXTRA_TOOLS_SOURCES:-0}"; then
    set +e
    (
    rc=0
    warn() { echo "dev-stack: $*" >&2; rc=1; }
    if [ ! -x /opt/dart-sdk/bin/dart ]; then
        echo "dev-stack: EXTRA_TOOLS_SOURCES=1, installing the Dart SDK" >&2
        mkdir -p /opt/dart-sdk || warn "could not create /opt/dart-sdk; continuing"
        if curl -fsSL -o /tmp/dartsdk.zip \
            https://storage.googleapis.com/dart-archive/channels/stable/release/latest/sdk/dartsdk-linux-x64-release.zip \
            && unzip -q /tmp/dartsdk.zip -d /opt \
            && rm -f /tmp/dartsdk.zip \
            && ln -sf /opt/dart-sdk/bin/dart /usr/local/bin/dart; then
            :
        else
            warn "Dart SDK install failed; continuing"
        fi
    fi
    if ! command -v nix >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS_SOURCES=1, installing nix" >&2
        apt-get update || warn "apt-get update failed; continuing"
        apt-get install -y --no-install-recommends nix-bin || warn "nix-bin install failed; continuing"
        rm -rf /var/lib/apt/lists/*
        mkdir -p /nix/store /nix/var/nix /etc/nix || warn "could not create nix dirs; continuing"
        printf '%s\n' 'experimental-features = nix-command flakes' \
            'sandbox = false' > /etc/nix/nix.conf || warn "could not write /etc/nix/nix.conf; continuing"
    fi
    if ! command -v bash-language-server >/dev/null 2>&1; then
        echo "dev-stack: EXTRA_TOOLS_SOURCES=1, installing the missing LSPs" >&2
        npm install -g bash-language-server yaml-language-server \
            dockerfile-language-server-nodejs || warn "LSP npm install failed; continuing"
        rm -rf /root/.npm /tmp/node-compile-cache
    fi
    if [ ! -x /usr/local/bin/marksman ]; then
        echo "dev-stack: EXTRA_TOOLS_SOURCES=1, fetching marksman" >&2
        marksman_tag="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
            https://github.com/artempyanykh/marksman/releases/latest)" || marksman_tag=""
        case "${marksman_tag##*/}" in
            [0-9]*)
                if curl -fsSL -o /usr/local/bin/marksman \
                    "https://github.com/artempyanykh/marksman/releases/download/${marksman_tag##*/}/marksman-linux-x64"; then
                    chmod 0755 /usr/local/bin/marksman || warn "could not chmod marksman; continuing"
                else
                    warn "marksman download failed; continuing"
                fi
                ;;
            *) warn "could not resolve the marksman release tag; continuing" ;;
        esac
    fi
    exit "$rc"
    )
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
        echo "dev-stack: EXTRA_TOOLS_SOURCES=1 incomplete (rc=$rc); continuing without every optional tool" >&2
    fi
fi

# Orca is opt-in: ORCA_ENABLE=1 downloads the AppImage and its Electron stack on
# first start; mount ORCA_CACHE_DIR on a volume to reuse the download.
case "${ORCA_ENABLE:-0}" in
    1|true|TRUE|yes|on) ;;
    *)
        echo "dev-stack: Orca disabled (ORCA_ENABLE=${ORCA_ENABLE:-0}); set ORCA_ENABLE=1 to install and run it" >&2
        exec sleep infinity
        ;;
esac

[ -n "${ORCA_VERSION:-}" ] || { echo "dev-stack: ORCA_VERSION is not set, cannot fetch Orca" >&2; exit 1; }

set -- xvfb fluxbox ffmpeg \
    libgtk-3-0t64 libnss3 libatk1.0-0t64 libatk-bridge2.0-0t64 libgbm1 libasound2t64 \
    libxtst6 libcups2t64 libdrm2 libxkbcommon0 libpango-1.0-0 libcairo2 libatspi2.0-0t64 \
    libxcomposite1 libxdamage1 libxfixes3 libxrandr2 libxrender1 libx11-xcb1 \
    libxcb-dri3-0 libxss1
if ! dpkg -s "$@" >/dev/null 2>&1; then
    echo "dev-stack: installing the Orca runtime libraries" >&2
    apt-get update
    apt-get install -y --no-install-recommends "$@"
    rm -rf /var/lib/apt/lists/*
fi

ORCA_CACHE="${ORCA_CACHE_DIR:-/root/.cache/orca}"
ORCA_HOME="${ORCA_INSTALL_DIR:-/opt/orca}"
APPIMAGE="${ORCA_CACHE}/orca-linux.AppImage"
mkdir -p "${ORCA_CACHE}"
if [ ! -x "${APPIMAGE}" ]; then
    echo "dev-stack: downloading Orca ${ORCA_VERSION}" >&2
    curl -fL -o "${APPIMAGE}.tmp" \
        "https://github.com/stablyai/orca/releases/download/${ORCA_VERSION}/orca-linux.AppImage"
    chmod 0755 "${APPIMAGE}.tmp"
    mv "${APPIMAGE}.tmp" "${APPIMAGE}"
fi
if [ ! -x "${ORCA_HOME}/squashfs-root/AppRun" ]; then
    echo "dev-stack: extracting Orca (no FUSE needed)" >&2
    mkdir -p "${ORCA_HOME}"
    (cd "${ORCA_HOME}" && "${APPIMAGE}" --appimage-extract >/dev/null)
    chmod -R a+rX "${ORCA_HOME}/squashfs-root"
fi

# Orca's state dir is a volume: persisting it keeps the E2EE keypair, the runtime
# id and the paired-device tokens across recreations - without it every new
# container is a new server identity and clients have to pair again.
#
# The flip side: transient runtime artifacts also survive the restart. A
# SingletonLock, a unix socket and a pid file left behind by a killed process
# make the next start wait on a dead endpoint, so drop them before serving.
# Identity files (orca-e2ee-keypair.json, orca-devices.json, *.token) are never
# touched here.
d="${ORCA_CONFIG_DIR:-/root/.config/orca}"
rm -f "$d"/Singleton* "$d"/o-*.sock "$d"/daemon/*.pid "$d"/daemon/*.sock 2>/dev/null || true

# Build the `serve` argv.
set -- serve --port "${ORCA_PORT:-6768}"
if [ -n "${ORCA_PAIRING_ADDRESS:-}" ]; then
    set -- "$@" --pairing-address "${ORCA_PAIRING_ADDRESS}"
fi
# Electron refuses to start as root with its sandbox enabled (headless doc).
if [ "$(id -u)" = "0" ]; then
    set -- --no-sandbox "$@"
fi

exec "${ORCA_HOME}/squashfs-root/AppRun" "$@"
