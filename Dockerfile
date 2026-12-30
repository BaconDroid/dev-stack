# dev-stack - dev tooling for coding agents.
#
# One Debian-stable image that ships the agent CLIs it spawns in worktrees:
# opencode, git, gh - plus the language toolchains those agents work in.
# Orca is NOT baked in: set ORCA_ENABLE=1 and the entrypoint downloads it (with
# the Electron runtime libs it needs) at first start, so the image stays ~1 GB
# smaller for the common case.
#
# Build:   ./build.sh            (resolves versions, then docker build)
# Runtime: add `--init` (Orca must not be PID 1).
FROM debian:13-slim

# Nothing here is pinned: versions.sh resolves the latest upstream release of
# each tool and build.sh / CI pass them as build args. Each RUN checks the one
# arg it consumes (`: "${X:?...}"`), so an opencode bump rebuilds the opencode
# layer only and a bare `docker build .` fails with a clear message.
ARG GH_VERSION
ARG OPENCODE_VERSION
ARG ORCA_VERSION
ARG RUST_VERSION
ARG ACTIONLINT_VERSION
ARG AIDOKU_CLI_REV
ARG STYLUA_VERSION
ARG SELENE_VERSION
ARG LUA_LS_VERSION
ARG UV_VERSION
ARG RUFF_VERSION
ARG BASEDPYRIGHT_VERSION

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    LIBGL_ALWAYS_SOFTWARE=1 \
    PATH=/root/.bun/bin:/root/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# The opencode installer (below) lands in /root/.opencode/bin; keep it first on PATH.
ENV PATH="/root/.opencode/bin:${PATH}"

# Base tooling: git, search, shells, archives. The Electron/X11 stack Orca needs
# is deliberately absent (see ORCA_ENABLE in entrypoint.sh) - it is installed at
# runtime only when someone asks for Orca, saving ~255 MB in the default image.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ca-certificates curl file jq tar git \
      tmux ripgrep fd-find openssh-client tzdata unzip zip less procps; \
    ln -sf /usr/bin/fdfind /usr/local/bin/fd; \
    rm -rf /var/lib/apt/lists/*

# YAML + shell tooling (issue #9): yq pairs with jq and pulls python3-yaml, which
# satisfies `import yaml` without touching pip (PEP 668 blocks system installs);
# shellcheck covers the entrypoint and CI scripts.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends yq shellcheck; \
    rm -rf /var/lib/apt/lists/*; \
    yq --version; \
    shellcheck --version | head -1

# Language toolchains. C is mandatory for cargo (its default linker is `cc`);
# pkg-config + fontconfig/freetype headers mirror rakuyomi's CI so `cargo check`
# also passes on native -sys crates. Lua mirrors rakuyomi's luacheck CI recipe
# (lua5.1 + luarocks) and runs the KOReader plugin specs under LuaJIT (the
# specs use `goto`, which Lua 5.1 cannot parse - hence busted is re-pointed).
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      gcc make libc6-dev dpkg-dev pkg-config \
      libfontconfig1-dev libfreetype6-dev \
      python3 python3-venv python3-pip \
      luajit lua5.1 liblua5.1-0-dev luarocks; \
    luarocks install luacheck; \
    luarocks install busted; \
    sed -i 's|/usr/bin/lua5.1|/usr/bin/luajit|' /usr/local/bin/busted; \
    grep -q '/usr/bin/luajit' /usr/local/bin/busted; \
    rm -rf /var/lib/apt/lists/*; \
    cc --version; \
    luacheck --version; \
    luajit -v; \
    busted --version

# Remaining declared tools: fish, zsh, sqlite3, shfmt.
# git-lfs and cmake are NOT baked: neither is used by the workspace (no
# .gitattributes with filter=lfs, no crate depends on the `cmake` crate in
# aidoku-cli's tree), and both are opt-in at runtime - EXTRA_TOOLS=1 in
# entrypoint.sh installs them on first start.
# xvfb/fluxbox (332 MB of X server dependencies) and ffmpeg (511 MB) stay out:
# rakuyomi's e2e script needs them, but only when it runs - see README for the
# on-demand lines. No Go either: nothing in the workspace builds it.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      fish zsh sqlite3 shfmt; \
    rm -rf /var/lib/apt/lists/*; \
    fish --version; \
    zsh --version; \
    command -v sqlite3; \
    command -v shfmt

# Lua companions (roadmap #1): stylua (format), selene (lint),
# lua-language-server (LSP). Specs still run under LuaJIT (see above).
RUN set -eux; \
    : "${STYLUA_VERSION:?empty build arg; run ./build.sh, which resolves versions}" \
      "${SELENE_VERSION:?empty build arg; run ./build.sh, which resolves versions}" \
      "${LUA_LS_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/stylua.zip \
      "https://github.com/JohnnyMorganz/StyLua/releases/download/v${STYLUA_VERSION}/stylua-linux-x86_64.zip"; \
    unzip -q /tmp/stylua.zip -d /tmp/stylua; \
    install -m 0755 /tmp/stylua/stylua /usr/local/bin/stylua; \
    curl -fsSL -o /tmp/selene.zip \
      "https://github.com/Kampfkarren/selene/releases/download/${SELENE_VERSION}/selene-${SELENE_VERSION}-linux.zip"; \
    unzip -q /tmp/selene.zip -d /tmp/selene; \
    install -m 0755 /tmp/selene/selene /usr/local/bin/selene; \
    curl -fsSL -o /tmp/luals.tar.gz \
      "https://github.com/LuaLS/lua-language-server/releases/download/${LUA_LS_VERSION}/lua-language-server-${LUA_LS_VERSION}-linux-x64.tar.gz"; \
    mkdir -p /opt/lua-language-server; \
    tar -xzf /tmp/luals.tar.gz -C /opt/lua-language-server; \
    ln -sf /opt/lua-language-server/bin/lua-language-server /usr/local/bin/lua-language-server; \
    rm -rf /tmp/stylua.zip /tmp/stylua /tmp/selene.zip /tmp/selene /tmp/luals.tar.gz; \
    stylua --version; \
    selene --version; \
    lua-language-server --version

# Rust via rustup, latest stable. Baked into the image (not a volume): a container
# recreate must keep cargo/rustc/rustfmt/clippy/rust-analyzer on PATH.
# Targets: host plus wasm32-unknown-unknown, which the Aidoku sources in
# Community-maintained-Aidoku-sources build for (their build.yaml/pr.yaml install
# exactly that one). rakuyomi itself needs none of the rest here: e-reader and
# desktop builds go through `cross` (Docker carries the toolchain), Android needs
# the NDK, and the macOS target only exists on a Mac.
RUN set -eux; \
    : "${RUST_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y \
        --default-toolchain "${RUST_VERSION}" \
        --profile minimal \
        -c rustfmt -c clippy -c rust-analyzer; \
    /root/.cargo/bin/rustc --version; \
    /root/.cargo/bin/cargo --version; \
    /root/.cargo/bin/rustup target add wasm32-unknown-unknown

ENV PATH="/root/.cargo/bin:${PATH}"

# Aidoku CLI: builds and packages the Aidoku sources (the same
# `cargo install --git ... aidoku-cli` their CI action runs, pinned to the
# revision versions.sh resolved). No test-runner: it needs libssl and is only
# used by the sources' own CI.
RUN set -eux; \
    : "${AIDOKU_CLI_REV:?empty build arg; run ./build.sh, which resolves versions}"; \
    cargo install --git https://github.com/Aidoku/aidoku-rs \
      --rev "${AIDOKU_CLI_REV}" aidoku-cli; \
    rm -rf /root/.cargo/registry /root/.cargo/git; \
    aidoku --help >/dev/null

# GitHub CLI from its release tarball (version from versions.sh). No glab: the
# workspace has no GitLab remote and no .gitlab-ci.yml anywhere.
RUN set -eux; \
    : "${GH_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/gh.tar.gz \
      "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz"; \
    tar -xzf /tmp/gh.tar.gz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh; \
    rm -rf /tmp/gh.tar.gz "/tmp/gh_${GH_VERSION}_linux_amd64"

# actionlint: GitHub Actions workflow validation (not packaged in Debian), from
# its GitHub release like gh.
RUN set -eux; \
    : "${ACTIONLINT_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/actionlint.tar.gz \
      "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_amd64.tar.gz"; \
    tar -xzf /tmp/actionlint.tar.gz -C /tmp; \
    install -m 0755 /tmp/actionlint /usr/local/bin/actionlint; \
    rm -rf /tmp/actionlint.tar.gz /tmp/actionlint; \
    actionlint --version

# Node.js LTS (many agent tools depend on it). No global @biomejs/biome: the
# only project with a biome.json carries its own copy in devDependencies.
RUN set -eux; \
    curl -fsSL https://deb.nodesource.com/setup_24.x | bash -; \
    apt-get install -y --no-install-recommends nodejs; \
    rm -rf /var/lib/apt/lists/*; \
    node --version; \
    npm --version; \
    npm install -g typescript typescript-language-server prettier \
      "basedpyright@${BASEDPYRIGHT_VERSION}"; \
    corepack enable; \
    rm -rf /root/.npm /tmp/node-compile-cache; \
    basedpyright --version

# bun (fast JS runtime / package manager). The installer lands in /root/.bun/bin,
# which is on PATH above.
RUN set -eux; \
    curl -fsSL https://bun.sh/install | bash; \
    /root/.bun/bin/bun --version; \
    rm -rf /root/.bun/install/cache /tmp/bun-*.zip /tmp/.bun-*.so

# uv + ruff (roadmap #1): Python lint/format. No sqlfluff: no SQL project in the
# workspace. glab (no GitLab remote), poetry (no pyproject) and gdb (no caller)
# were dropped for their own reasons, not this one.
# uv comes from its release tarball so its version is pinned like every other
# tool; UV_TOOL_BIN_DIR points the tool shims at /usr/local/bin so nothing depends
# on ~/.local/bin being on PATH. basedpyright goes through npm instead of uv: the
# npm package is 27 MB against 274 MB for the uv tool, which bundles its own Node.
RUN set -eux; \
    : "${UV_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/uv.tar.gz \
      "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz"; \
    mkdir -p /tmp/uvbin; \
    tar -xzf /tmp/uv.tar.gz -C /tmp/uvbin; \
    find /tmp/uvbin -type f \( -name uv -o -name uvx \) \
      -exec install -m 0755 {} /usr/local/bin/ \; ; \
    rm -rf /tmp/uv.tar.gz /tmp/uvbin; \
    uv --version; \
    uvx --version

RUN set -eux; \
    : "${RUFF_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    env UV_TOOL_BIN_DIR=/usr/local/bin UV_NO_CACHE=1 uv tool install --python python3 "ruff==${RUFF_VERSION}"; \
    rm -rf /root/.cache/uv; \
    ruff --version

# opencode CLI. The official installer lands in /root/.opencode/bin, which is on
# PATH above and is one of the install dirs Orca scans for agents.
RUN set -eux; \
    : "${OPENCODE_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL https://opencode.ai/v2/install | bash -s -- --version "${OPENCODE_VERSION}"; \
    opencode --version

# Orca is fetched at runtime (entrypoint.sh, ORCA_ENABLE=1): the AppImage is
# 273 MB and drags the Electron/X11 stack with it, so neither is baked. Only the
# version is recorded here so the runtime download is reproducible.

# Login shells: Debian's /etc/profile rewrites PATH from scratch, which drops the
# install dirs set above, so `opencode` is not found in an interactive `bash -l`
# (Orca's remote terminals spawn login shells). Restore them for every shell.
RUN printf '%s\n' \
      'case ":$PATH:" in *":/root/.opencode/bin:"*) ;; *) PATH="/root/.opencode/bin:/root/.bun/bin:/root/.cargo/bin:/root/go/bin:$PATH" ;; esac' \
      'export PATH' > /etc/profile.d/10-dev-stack-path.sh \
    && chmod 0644 /etc/profile.d/10-dev-stack-path.sh

COPY entrypoint.sh /usr/local/bin/dev-stack-entrypoint
RUN chmod 0755 /usr/local/bin/dev-stack-entrypoint
COPY opencode-cookie-shim.mjs /usr/local/bin/opencode-cookie-shim.mjs
RUN chmod 0644 /usr/local/bin/opencode-cookie-shim.mjs

# Exposed at runtime so a deployed container can be compared with its client.
# Declared last: an ENV changes the config of every later RUN, which would put
# a version bump back on the cache path of the whole toolchain.
ENV ORCA_VERSION=${ORCA_VERSION} \
    OPENCODE_VERSION=${OPENCODE_VERSION} \
    AIDOKU_CLI_REV=${AIDOKU_CLI_REV} \
    TZ=Canada/Eastern

# orca serve (WebSocket 6768) and the optional headless opencode server (4096).
EXPOSE 6768 4096
ENTRYPOINT ["/usr/local/bin/dev-stack-entrypoint"]
