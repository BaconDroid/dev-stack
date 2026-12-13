# dev-stack - dev tooling for coding agents.
#
# One Debian-stable image that runs the Orca headless runtime (`orca serve`) and
# ships the agent CLIs it spawns in worktrees: opencode, git, gh, glab.
# Nothing is installed at runtime; every tool is baked at its latest release.
#
# Build:   ./build.sh            (resolves versions, then docker build)
# Runtime: add `--init` (Orca must not be PID 1).
FROM debian:13-slim

# Nothing here is pinned: versions.sh resolves the latest upstream release of
# each tool and build.sh / CI pass them as build args. Each RUN checks the one
# arg it consumes (`: "${X:?...}"`), so an opencode bump rebuilds the opencode
# layer only and a bare `docker build .` fails with a clear message.
ARG GH_VERSION
ARG GLAB_VERSION
ARG OPENCODE_VERSION
ARG ORCA_VERSION
ARG RUST_VERSION
ARG GOLANGCI_LINT_VERSION
ARG ACTIONLINT_VERSION
ARG STYLUA_VERSION
ARG SELENE_VERSION
ARG LUA_LS_VERSION
ARG UV_VERSION
ARG RUFF_VERSION
ARG BASEDPYRIGHT_VERSION
ARG SQLFLUFF_VERSION

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    LIBGL_ALWAYS_SOFTWARE=1 \
    PATH=/root/.bun/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# The opencode installer (below) lands in /root/.opencode/bin; keep it first on PATH.
ENV PATH="/root/.opencode/bin:${PATH}"

# Electron + Xvfb runtime for Orca, plus git tooling.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ca-certificates curl file jq tar xvfb git \
      tmux ripgrep fd-find openssh-client tzdata unzip zip less procps \
      libgtk-3-0t64 libnss3 libatk1.0-0t64 libatk-bridge2.0-0t64 libgbm1 libasound2t64 \
      libxtst6 libcups2t64 libdrm2 libxkbcommon0 libpango-1.0-0 libcairo2 libatspi2.0-0t64 \
      libxcomposite1 libxdamage1 libxfixes3 libxrandr2 libxrender1 libx11-xcb1 \
      libxcb-dri3-0 libxss1; \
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
      build-essential pkg-config libfontconfig1-dev libfreetype6-dev \
      python3 python3-venv python3-pip python3-poetry \
      luajit lua5.1 liblua5.1-0-dev luarocks; \
    luarocks install luacheck; \
    luarocks install busted; \
    sed -i 's|/usr/bin/lua5.1|/usr/bin/luajit|' /usr/local/bin/busted; \
    grep -q '/usr/bin/luajit' /usr/local/bin/busted; \
    rm -rf /var/lib/apt/lists/*; \
    cc --version; \
    poetry --version; \
    luacheck --version; \
    luajit -v; \
    busted --version

# Remaining declared tools: git-lfs, Go, cmake, fish, zsh, gdb.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      git-lfs golang-go cmake fish zsh gdb; \
    rm -rf /var/lib/apt/lists/*; \
    git lfs version; \
    go version; \
    cmake --version; \
    fish --version; \
    zsh --version; \
    gdb --version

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
RUN set -eux; \
    : "${RUST_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y \
        --default-toolchain "${RUST_VERSION}" \
        --profile minimal \
        -c rustfmt -c clippy -c rust-analyzer; \
    /root/.cargo/bin/rustc --version; \
    /root/.cargo/bin/cargo --version
ENV PATH="/root/.cargo/bin:${PATH}"

# GitHub CLI + GitLab CLI from their release tarballs (version from versions.sh).
RUN set -eux; \
    : "${GH_VERSION:?empty build arg; run ./build.sh, which resolves versions}" \
      "${GLAB_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/gh.tar.gz \
      "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz"; \
    tar -xzf /tmp/gh.tar.gz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh; \
    curl -fsSL -o /tmp/glab.tar.gz \
      "https://gitlab.com/gitlab-org/cli/-/releases/v${GLAB_VERSION}/downloads/glab_${GLAB_VERSION}_linux_amd64.tar.gz"; \
    tar -xzf /tmp/glab.tar.gz -C /tmp bin/glab; \
    install -m 0755 /tmp/bin/glab /usr/local/bin/glab; \
    rm -rf /tmp/gh.tar.gz /tmp/glab.tar.gz "/tmp/gh_${GH_VERSION}_linux_amd64" /tmp/bin

# golangci-lint from its GitHub release (not packaged in Debian).
RUN set -eux; \
    : "${GOLANGCI_LINT_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/golangci.tar.gz \
      "https://github.com/golangci/golangci-lint/releases/download/v${GOLANGCI_LINT_VERSION}/golangci-lint-${GOLANGCI_LINT_VERSION}-linux-amd64.tar.gz"; \
    tar -xzf /tmp/golangci.tar.gz -C /tmp; \
    install -m 0755 "/tmp/golangci-lint-${GOLANGCI_LINT_VERSION}-linux-amd64/golangci-lint" /usr/local/bin/golangci-lint; \
    rm -rf /tmp/golangci.tar.gz "/tmp/golangci-lint-${GOLANGCI_LINT_VERSION}-linux-amd64"; \
    golangci-lint --version

# actionlint: GitHub Actions workflow validation (not packaged in Debian), from
# its GitHub release like gh/glab/golangci-lint.
RUN set -eux; \
    : "${ACTIONLINT_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/actionlint.tar.gz \
      "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_amd64.tar.gz"; \
    tar -xzf /tmp/actionlint.tar.gz -C /tmp; \
    install -m 0755 /tmp/actionlint /usr/local/bin/actionlint; \
    rm -rf /tmp/actionlint.tar.gz /tmp/actionlint; \
    actionlint --version

# Node.js LTS (many agent tools depend on it).
RUN set -eux; \
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash -; \
    apt-get install -y --no-install-recommends nodejs; \
    rm -rf /var/lib/apt/lists/*; \
    node --version; \
    npm --version; \
    npm install -g typescript typescript-language-server @biomejs/biome prettier \
      "basedpyright@${BASEDPYRIGHT_VERSION}"; \
    basedpyright --version

# bun (fast JS runtime / package manager). The installer lands in /root/.bun/bin,
# which is on PATH above.
RUN set -eux; \
    curl -fsSL https://bun.sh/install | bash; \
    /root/.bun/bin/bun --version

# uv + Python tools (roadmap #1): ruff (lint/format) and sqlfluff (SQL).
# uv comes from its release tarball so its version is pinned like every other
# tool; UV_TOOL_BIN_DIR points the tool shims at /usr/local/bin so nothing depends
# on ~/.local/bin being on PATH. basedpyright goes through npm instead of uv: the
# npm package is 27 MB against274 MB for the uv tool, which bundles its own Node.
RUN set -eux; \
    : "${UV_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL -o /tmp/uv.tar.gz \
      "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz"; \
    mkdir -p /tmp/uvbin; \
    tar -xzf /tmp/uv.tar.gz -C /tmp/uvbin; \
    find /tmp/uvbin -type f -name uv -exec install -m 0755 {} /usr/local/bin/uv \; ; \
    rm -rf /tmp/uv.tar.gz /tmp/uvbin; \
    uv --version

RUN set -eux; \
    : "${RUFF_VERSION:?empty build arg; run ./build.sh, which resolves versions}" \
      "${SQLFLUFF_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    env UV_TOOL_BIN_DIR=/usr/local/bin UV_NO_CACHE=1 uv tool install --python python3 "ruff==${RUFF_VERSION}"; \
    env UV_TOOL_BIN_DIR=/usr/local/bin UV_NO_CACHE=1 uv tool install --python python3 "sqlfluff==${SQLFLUFF_VERSION}"; \
    rm -rf /root/.cache/uv; \
    ruff --version; \
    sqlfluff --version

# opencode CLI. The official installer lands in /root/.opencode/bin, which is on
# PATH above and is one of the install dirs Orca scans for agents.
RUN set -eux; \
    : "${OPENCODE_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    curl -fsSL https://opencode.ai/v2/install | bash -s -- --version "${OPENCODE_VERSION}"; \
    opencode --version

# Orca runtime: extract the AppImage so no FUSE device is needed in Docker.
RUN set -eux; \
    : "${ORCA_VERSION:?empty build arg; run ./build.sh, which resolves versions}"; \
    mkdir -p /opt/orca; \
    curl -fL -o /opt/orca/orca-linux.AppImage \
      "https://github.com/stablyai/orca/releases/download/${ORCA_VERSION}/orca-linux.AppImage"; \
    chmod 0755 /opt/orca/orca-linux.AppImage; \
    cd /opt/orca; \
    ./orca-linux.AppImage --appimage-extract >/dev/null; \
    rm -f /opt/orca/orca-linux.AppImage; \
    chmod -R a+rX /opt/orca/squashfs-root

# Login shells: Debian's /etc/profile rewrites PATH from scratch, which drops the
# install dirs set above, so `opencode` is not found in an interactive `bash -l`
# (Orca's remote terminals spawn login shells). Restore them for every shell.
RUN printf '%s\n' \
      'case ":$PATH:" in *":/root/.opencode/bin:"*) ;; *) PATH="/root/.opencode/bin:/root/.bun/bin:/root/.cargo/bin:$PATH" ;; esac' \
      'export PATH' > /etc/profile.d/10-dev-stack-path.sh \
    && chmod 0644 /etc/profile.d/10-dev-stack-path.sh

COPY entrypoint.sh /usr/local/bin/dev-stack-entrypoint
RUN chmod 0755 /usr/local/bin/dev-stack-entrypoint

# Exposed at runtime so a deployed container can be compared with its client.
# Declared last: an ENV changes the config of every later RUN, which would put
# a version bump back on the cache path of the whole toolchain.
ENV ORCA_VERSION=${ORCA_VERSION} \
    OPENCODE_VERSION=${OPENCODE_VERSION}

# orca serve (WebSocket 6768) and the optional headless opencode server (4096).
EXPOSE 6768 4096
ENTRYPOINT ["/usr/local/bin/dev-stack-entrypoint"]
