# dev-stack

Docker image bundling dev tooling for coding agents, on **Debian stable**:

- **[Orca](https://github.com/stablyai/orca)** - headless agent development
  environment (`orca serve`). **Optional**: it is not baked into the image
  (273 MB AppImage + 255 MB Electron stack). Set `ORCA_ENABLE=1` and it is
  downloaded on first start.
- **[opencode](https://opencode.ai)** CLI.
- `git`, **GitHub CLI** (`gh`).
- **Node.js 22 LTS** + `npm`, and **bun** - JS runtimes and package managers.
- **TypeScript tooling**, global: `tsc` (`typescript`),
  `typescript-language-server` (LSP) and `prettier` (format). No global
  `@biomejs/biome`: the only project with a `biome.json` carries its own copy in
  `devDependencies`. The split is Biome for JS/TS/JSON/CSS (zero-config, per
  project) and Prettier for Markdown / HTML / YAML.
- **Language toolchains:** C (`gcc`/`make`/`pkg-config`, so `cargo check` /
  `cargo test` / `clippy` can link), Rust via rustup (latest stable `RUST_VERSION`:
  `cargo`, `rustc`, `rustfmt`, `clippy`, `rust-analyzer`),
  Python 3 (`pip`, `venv`) + `uv`/`uvx` with `ruff` and
  `basedpyright`, Lua, plus the `wasm32-unknown-unknown` Rust target the Aidoku
  sources are compiled for. rakuyomi itself builds for the host; ARM musl
  e-readers go via `cross` (in `EXTRA_TOOLS`), Android via `cargo-ndk` (not
  installed anywhere, NDK not included).
  (`luajit`, `luacheck` installed exactly as rakuyomi's CI does, `busted`
  running the plugin specs under LuaJIT, plus `stylua`, `selene` and
  `lua-language-server`).
- `fish`, `zsh`, `sqlite3`, `shfmt`.
- **Aidoku CLI** (`aidoku`) - builds and packages the Aidoku sources, at the
  revision `versions.sh` resolved (same `cargo install --git` their CI runs).
- `tmux`, `ripgrep` (`rg`), `fd-find`, `openssh-client` (git over SSH), `tzdata`,
  `jq`, `yq` (with `python3-yaml`, so `import yaml` works), `shellcheck`,
  `actionlint`, `curl`, `unzip`/`zip`, `less`, `procps`.

`xvfb`, `fluxbox` and `ffmpeg` ride with `ORCA_ENABLE=1`: Orca spawns `Xvfb`
itself and rakuyomi's `ci/run-e2e-tests.sh` needs all three. Without Orca, run
them for one session instead:

```sh
apt-get update && apt-get install -y --no-install-recommends xvfb fluxbox ffmpeg
```

Everything in the bullets above is baked at build time; the tools listed under
`EXTRA_TOOLS` / `EXTRA_TOOLS_SOURCES` below are runtime opt-in instead. The
`Dockerfile` pins no versions:
`versions.sh` resolves the latest upstream release of each tool (`gh`,
opencode, Rust stable, actionlint, stylua, selene, lua-language-server,
uv, ruff, basedpyright, Orca) and `build.sh` / CI pass them in as build
args. Orca's version is resolved too - not to bake it, but so the runtime
download in `entrypoint.sh` targets a known release.

## KOReader, its plugins, and rakuyomi

The image carries what that toolchain needs, every version resolved at build
time (nothing is pinned in the repository):

- **Lua 5.1 / LuaJIT** with `luarocks`, plus `luacheck` and `busted` wired the
  way rakuyomi's CI does (the specs use `goto`, so busted runs under LuaJIT)
- **`stylua`** (format), **`selene`** (lint), **`lua-language-server`** (LSP)
- **Rust** (rustup, clippy, rustfmt, rust-analyzer) for the rakuyomi backend,
  with the C toolchain and fontconfig/freetype headers its `-sys` crates need
- **Node 24 LTS / bun** for the JavaScript source formats those readers consume
- `zip` / `unzip` to package a `.koplugin`, `git` / `gh` for the PR flow

Not baked yet (tracked on issue #1): Swift for Aidoku sources, Kotlin for
Tachiyomi/Keiyoushi, Dart for Mangayomi.

## Image

Published to GHCR by GitHub Actions on every push to `main`, every `v*` tag, and
twice a day at 08:30 and 16:30 EST (13:30 and 21:30 UTC), so a scheduled build
picks up new upstream releases even when nothing changes here:

```
ghcr.io/bacondroid/dev-stack:latest
ghcr.io/bacondroid/dev-stack:sha-<short>
ghcr.io/bacondroid/dev-stack:nightly-<YYYYMMDD-HHmm>
```

The cron is expressed in UTC, so during US daylight saving the runs land at
09:30 and 17:30 local instead. `nightly-` tags carry the time of day, because
two builds a day would otherwise overwrite the same date tag.

To pin one tool for a single build, export `PIN_` plus its name:

```sh
./build.sh                          # every tool at its latest release
PIN_ORCA_VERSION=v1.4.278 ./build.sh
```

`OPENCODE_VERSION` resolves the current release in `versions.sh` (`2.6.7` when last checked). OpenCode 2.6+ dropped the cookie the old Web UI used; the cookie shim remains available opt-in with `OPENCODE_COOKIE_SHIM_ENABLE=1`, and is off by default. `PIN_OPENCODE_VERSION` overrides the resolved version.

The variables are `PIN_GH_VERSION`, `PIN_OPENCODE_VERSION`, `PIN_ORCA_VERSION`,
`PIN_RUST_VERSION`, `PIN_ACTIONLINT_VERSION`,
`PIN_STYLUA_VERSION`,
`PIN_SELENE_VERSION`, `PIN_LUA_LS_VERSION`, `PIN_UV_VERSION`,
`PIN_RUFF_VERSION`, `PIN_BASEDPYRIGHT_VERSION`.

## Optional tooling

Two switches install extra tooling on first start, the same runtime-opt-in
shape as Orca below. Nothing is installed when they are unset, and each block is
idempotent: a second start finds the tool present and does nothing. A failed
optional install prints a warning and continues; the next start retries what is
still missing.

| Variable | Installs | Cost |
|---|---|---|
| `EXTRA_TOOLS=1` | `g++`, `cmake`, `git-lfs`, `gdb`, `glab`, `golang-go` + `golangci-lint` (`go install`), `python3-poetry`, `sqlfluff` (+ a `~/.sqlfluff` seed with `dialect = tsql` if none exists), `rsync`, `pytest`, `sshpass`, `mdbook`, `libssl-dev` (needed by `sqlx-cli`'s `native-tls` feature), `sqlx-cli` + `cross` + `cargo-deny` + `flamegraph` + `mdbook-admonish` (cargo install) | ~274 MB apt download plus the cargo installs |
| `EXTRA_TOOLS_SOURCES=1` | Dart SDK (official archive, version resolved at install), `nix-bin`, `bash-language-server`, `yaml-language-server`, `dockerfile-language-server-nodejs` | Dart ~255 MB download / ~715 MB unpacked, nix ~38 MB download, LSPs ~3.4 MB npm |

They are opt-in rather than baked because the workspace does not need them at
rest: no crate reaches the `cmake` crate, no `.gitattributes` uses `filter=lfs`,
no project ships a `go.mod` or a `pyproject.toml`, and the only C++ in the
dependency tree is `freetype-sys`, whose `cpp(true)` path is skipped while
`libfreetype6-dev` is installed. `glab` is absent because opencode's gitlab
provider reads `GITLAB_TOKEN` from the environment directly.

`EXTRA_TOOLS` also covers the tools only the other repositories call:
`sshpass` (rakuyomi's `remote-ssh` script), `mdbook` + `mdbook-admonish` (docs), `sqlx-cli` (`cargo sqlx prepare`),
`cross` (build.yml), `cargo-deny` (test-checker's audit) and `flamegraph`. The
cargo installs resolve at install time and compile on first start, so expect a
few minutes the first time. Everything `EXTRA_TOOLS` installs lives in the
container layer (`/usr/local/bin`, `/root/.cargo/bin`): recreates re-pay the
cargo compile and the downloads. Only `/nix` gets a volume in the Unraid
template.

`EXTRA_TOOLS_SOURCES` covers rakuyomi's other source formats's tooling and its
test harness, plus the LSPs the image does not bake. rakuyomi interprets every
format itself (Aidoku through the `aidoku` crate, Tachiyomi/Keiyoushi through
`dexvm`, LNReader and Mangayomi-JS through `rquickjs`, Mangayomi-Dart through
`d4rt_rs`), so no runtime kit is needed to *use* them; only Mangayomi sources
written in Dart need the SDK. nix exists because
`tools/run-koreader-with-plugin.sh` ends in `nix run`, and the image ships no
nix: mount a volume on `/nix` or every recreate re-realises the flake. The LSPs
(`bash-language-server`, `yaml-language-server`,
`dockerfile-language-server-nodejs`) are the remaining ones the
roadmap lists; the baked set is `lua-language-server`,
`typescript-language-server`, `basedpyright` and `rust-analyzer`.

The e2e tooling is not a separate switch: `xvfb`, `fluxbox` and `ffmpeg` are
installed with Orca, since Orca spawns `Xvfb` itself when `DISPLAY` is unset
(verified in its `app.asar`) and rakuyomi's `ci/run-e2e-tests.sh` reuses the same
three. Orca alone needs `xvfb`; the e2e script adds `fluxbox` and uses `ffmpeg`
only to record a demo video, so it works without the recording.

## Orca (optional)

Orca is 273 MB of AppImage plus a 255 MB Electron/X11 stack, so it is not in
the image. The entrypoint installs both on first start when `ORCA_ENABLE=1`,
and does nothing otherwise:

```sh
docker run -d --name dev-stack --init \
  -e ORCA_ENABLE=1 \
  -e ORCA_PAIRING_ADDRESS=<LAN-or-Tailscale-IP> \
  -p 6768:6768 \
  -v devstack-config:/root/.config \
  -v "$PWD":/workspace \
  ghcr.io/bacondroid/dev-stack:latest
```

- With `ORCA_ENABLE` unset (or `0`) the container runs `sleep infinity`: it is
  a normal dev container for `docker exec`, with no Orca and no download.
- With `ORCA_ENABLE=1` the first start downloads the AppImage, `apt-get`
  installs the Electron libraries, extracts the AppImage (no FUSE needed) and
  serves as before. Three separate costs, and they survive differently:
  - everything lives under `ORCA_CONFIG_DIR` (`/root/.config/orca`): state at
    the top, the 273 MB AppImage in `cache/`, the extracted tree in `install/`.
    Mount `/root/.config` (one volume covering opencode, Orca and snip) and all
    three are paid once. `ORCA_CACHE_DIR` / `ORCA_INSTALL_DIR` still override.
  - The Electron libraries are an `apt-get` layer cost. They come back on every
    recreate unless the container is committed, so the first start after a
    recreate always runs `apt-get` again.
- `ORCA_VERSION` is baked into the image so the download targets the release
  `versions.sh` resolved at build time; `PIN_ORCA_VERSION` overrides it.

## Run

```sh
docker run -d --name dev-stack --init \
  -e ORCA_ENABLE=1 \
  -p 6768:6768 \
  -e ORCA_PAIRING_ADDRESS=<LAN-or-Tailscale-IP> \
  -e GIT_USER_NAME=you -e GIT_USER_EMAIL=you@example.com \
  -e GITHUB_PERSONAL_ACCESS_TOKEN=... \
  -e OPEN_DESIGN_API_KEY=... \
  -e QCODE_API_KEY=... \
  -e ALIBABA_TOKEN_PLAN_API_KEY=... \
  -v devstack-config:/root/.config \
  -v devstack-local:/root/.local \
  -v "$PWD":/workspace \
  ghcr.io/bacondroid/dev-stack:latest
```

- **Secrets survive a recreate.** Two stores live on the mounted volume:
  `auth.json` for the provider keys the entrypoint seeds, and
  `dev-stack-secrets.json` for the ones opencode does not manage (GitHub token,
  GitLab token and instance URL, Gmail, the server password, the UniFi key). Both
  follow one rule: **a non-empty environment value overwrites the stored entry, an
  empty or missing one keeps it**. A blank template field therefore never erases
  a key.
  Container environment is frozen at creation, so the entrypoint exports the
  stored values before anything forks. It also mirrors the restored GitHub token
  into `~/.local/share/opencode/github-token` (mode 600) for the GitHub MCP
  config, so a server started outside the entrypoint still authenticates.
- **SSH keeps the identity outside the container.** The host keys are mounted
  read-only at `/host-ssh` and never copied; the container's own `~/.ssh` is a
  writable volume holding `config` (one `IdentityFile` per key the host has) and
  `known_hosts`. The two files survive a recreate, the key material never enters
  the container's storage.
- `docker exec dev-stack printenv NAME` is the only way to read a value back: the
  entrypoint never prints one.

- `--init` is **required**: Orca must not be PID 1.
- `serve` listens on `6768` and prints a ready block on stdout with the pairing
  URL:

  ```sh
  docker logs dev-stack | grep -i pairing
  ```

## open-design API key (optional)

Set `OPEN_DESIGN_API_KEY` (key for <https://go.open-design.ai/>) and the
entrypoint stores it in opencode's `auth.json` under the provider id
`open-design`, keeping any other stored credentials. The variable is also kept in
`dev-stack-secrets.json`, so a recreate with a blank template field restores it
into the environment and re-seeds `auth.json`. The provider itself (`baseURL`,
models) must still be declared in the opencode config under
`/root/.config/opencode`.

## AIReiter API key (optional)

Set `AIREITER_API_KEY` (key for the Coding Plan, <https://aireiter.com/coding-plan>)
and the entrypoint stores it in opencode's `auth.json` under **both** provider ids of
that plan - `aireiter` (OpenAI-compatible) and `aireiter-anthropic` (Anthropic
Messages) - because one plan and one key serve the two endpoints. Any other stored
credential is kept, and the file is left mode 600. The variable is also kept in
`dev-stack-secrets.json`, so a recreate with a blank template field restores it.

The provider itself (`baseURL`, models) must still be declared in the opencode config
under `/root/.config/opencode`, where it reads the key as `{env:AIREITER_API_KEY}`. Both
paths therefore see the same value, and the seeding re-reads the environment at every
start, so a rotated key never leaves a stale entry behind.

Credential seeding runs before anything else and can be exercised on its own, without
starting the runtime:

```sh
sh entrypoint.sh --seed-only
```

## QCode key (optional)

Set `QCODE_API_KEY` (key for a QCode plan, <https://qcode.cc/en/pricing>) and the
entrypoint stores it in opencode's `auth.json` under both provider ids, `qcode` and
`qcode-chat`, keeping any other stored credential and leaving the file mode 600. The variable is also kept in
`dev-stack-secrets.json`, so a recreate with a blank template field restores it.

`unraid-stack`'s overlay declares both. `qcode` is `@ai-sdk/anthropic` on
`https://api.qcode.cc/claude/v1` and carries the Claude family; `qcode-chat` is
`@ai-sdk/openai-compatible` on `https://api.qcode.cc/openai/v1` and carries GPT plus
GLM, Kimi, DeepSeek and Qwen. QCode bills one shared quota across every family, so the
single key serves both legs. Both base URLs must keep `/v1`: opencode's Anthropic client
appends `/messages` and nothing else, so a shortened `/api` answers
`Not Found: Route /api/messages not found`. The Chinese families are reachable only on
the OpenAI-compatible leg - Codex's Responses protocol does not serve them - which is
why `qcode-chat` uses `@ai-sdk/openai-compatible` rather than `@ai-sdk/openai`; the GPT
ids also answer on the Responses interface if that leg ever regresses. Keys are prefixed
`cr_` and are minted per account, so the same key reaches every model on the plan.

## Alibaba Token Plan key (optional)

Set `ALIBABA_TOKEN_PLAN_API_KEY` (key for a Model Studio Token Plan,
<https://www.alibabacloud.com/help/en/model-studio/token-plan-overview>) and the
entrypoint stores it in opencode's `auth.json` under the `alibaba-token-plan` provider
id, keeping any other stored credential and leaving the file mode 600. The variable is also kept in
`dev-stack-secrets.json`, so a recreate with a blank template field restores it.

Nothing needs to be declared in the config: opencode ships that provider itself and
reads the variable from the environment, so the key alone already enables it - seeding
just keeps it beside the others for a config that drops the built-in convention. One
id covers every leg the plan publishes, and the runtime picks the right base URL per
model: `https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1` for the
OpenAI-compatible models, `.../apps/anthropic/v1` for the Anthropic Messages ones
(Claude Code's own doc points at `.../apps/anthropic` without the `/v1`, because that
client appends nothing; `@ai-sdk/anthropic` does append `/v1/messages`, hence the `/v1`
here). The international leg carries 20 models on OpenCode 2.4.2 - the Qwen 3.6-4
family, DeepSeek V4/V4.1, GLM-5 to 5.3, Kimi K2.5-2.7 and MiniMax M2.5.

Keys are prefixed `sk-sp-` (pay-as-you-go keys are bare `sk-`, Coding Plan keys are
different again) and are region-locked: Singapore, `ap-southeast-1`, is the only region
the plan sells, and a key minted elsewhere answers `401 invalid_iam_token`. Verified on
2.4.2 with a scratch `HOME`: an empty store lists no Alibaba models; a store seeded with
`alibaba-token-plan` alone lists the 20 international ones; and with
`ALIBABA_TOKEN_PLAN_API_KEY` in the environment, opencode enables both its international
and its Beijing (`alibaba-token-plan-cn`) ids, so the picker offers 40 and only the first
20 are callable from Singapore. Nothing in the config suppresses the second pair - an
explicit `alibaba-token-plan-cn` entry just points it wherever it is told - so treat the
CN ids as noise. Seeding always writes the international id.

The plan publishes no per-key RPM or concurrency number, only a recommended number of
concurrent agents - 2-3 on Essential, 3-4 on Standard, 6-8 on Pro - and states that
rate limits are adjusted dynamically and cannot be raised. The concurrency gate leaves a
provider out of `provider-gates.json` ungated, so this one currently has no local cap;
give it an entry before running several agents against it at once.

## OpenCode Go and Command Code keys (optional)

`OPENCODE_API_KEY` (OpenCode Zen + Go) and `CMD_API_KEY` (Command Code GOAT) already
work without the entrypoint: both providers are built into opencode, which reads those
two variables from the environment. The entrypoint **also** stores them in
`auth.json` under the `opencode-go` and `commandcode` provider ids, so every
subscription lives in one store and a config override that drops the built-in
convention still finds the key. Both variables are also kept in
`dev-stack-secrets.json`, so a recreate with blank template fields restores them.
Nothing else changes: a missing variable seeds nothing.

## Ollama Cloud key (optional)

Set `OLLAMA_API_KEY` (key from <https://ollama.com/settings/keys>) and the entrypoint
stores it in opencode's `auth.json` under the `ollama` provider id, keeping any other
stored credential and leaving the file mode 600. The variable is also kept in
`dev-stack-secrets.json`, so a recreate with a blank template field restores it.

`unraid-stack`'s overlay declares `ollama` as `@ai-sdk/openai-compatible` at
`https://ollama.com/v1`, with `apiKey` read from `{env:OLLAMA_API_KEY}` and
`deepseek-v4.1-flash:1214` listed explicitly. Direct cloud requests use the identifiers
from `https://ollama.com/api/tags`; `:1214` is the December 2026 checkpoint.

All the subscriptions therefore appear in one place:

```sh
docker exec dev-stack sh -c 'jq -r "keys[]" ~/.local/share/opencode/auth.json'
```

## opencode server (optional)

Set `OPENCODE_SERVE_PORT` (e.g. `4096`) and publish `-p 4096:4096` to also run a
headless `opencode serve` alongside Orca, for direct TUI/web attach.

OpenCode 2.6 dropped the `opencode_session` cookie, so the
`opencode-cookie-shim.mjs` proxy is available opt-in: set
`OPENCODE_COOKIE_SHIM_ENABLE=1` to put it on `OPENCODE_SERVE_PORT` and move
`opencode serve` to a private loopback port (`OPENCODE_COOKIE_SHIM_UPSTREAM_PORT`,
default `4097`). The published port does not change: the shim translates the old
cookie to HTTP Basic for the upstream and passes browser pairing links through
so the 2.6.7 Web UI redeems its `#pair` code as JSON; an upstream that answers
the browser link with a JSON token is still converted to the 2.5.1-style
`Set-Cookie`. `/api/info` reports the public `Host` URL instead of the loopback
upstream, and absolute upstream redirects are rebased onto that host. With the
variable unset or `0` (the default), `opencode serve` listens directly on
`OPENCODE_SERVE_PORT` without the shim.

Authentication is never optional: `/api`, `/openapi.json` and `/auth/` all answer
`401` to a request with no credentials (verified on 2.4.2). Set
`OPENCODE_SERVER_PASSWORD` to choose the password; with it unset the server
generates one at start and prints `server password <value>` to its log, so the
value still exists and the port is still not open.

Two things to know about the 2.x log output: the `server is unsecured` warning
this section used to cite is no longer emitted, so its absence proves nothing -
the `401` is the check that matters. And the accepted scheme is not pinned down
here: Basic (`-u ':<pw>'`), `Authorization: Bearer` and a JSON POST to `/auth/`
all returned 401 with the generated value. Treat `401` as "locked" and do not
document a login flow until one is verified end to end.

## Gmail (optional)

One optional variable carries a Gmail credential. It is not baked into the
image: the container inherits it from the environment, the same way as every
other key on this page.

`GMAIL_APP_PASSWORD` is an [app password](https://support.google.com/accounts/answer/185833)
from <https://myaccount.google.com/apppasswords> (the account needs 2-Step
Verification first). It authenticates SMTP and IMAP against `smtp.gmail.com`
and `imap.gmail.com`, so a client in the container can send mail as the account
and read its replies. Leave it empty to pass nothing through, and declare it as
a masked variable in whatever overlay starts the container.

## Remote terminals

`bash -l` (what an interactive remote terminal usually spawns) does not inherit
the image's `PATH`: Debian's `/etc/profile` rewrites it. `/etc/profile.d/10-dev-stack-path.sh`
puts `/root/.opencode/bin`, `/root/.bun/bin` and `/root/.cargo/bin` back, so
`opencode` and `cargo` work in login shells. If you hit `command not found`,
either shell is not reading the profile or you are on an image older than that
file - then use the absolute path:

```sh
cd /workspace/<project> && /root/.opencode/bin/opencode
```

`OPENCODE_CONFIG` is baked into the environment (not the profile), so a custom
config pointer survives a login shell; if the file it points at is missing the
entrypoint drops it with a warning instead of failing every agent run.

## Version parity

`ORCA_VERSION` must match the desktop app: client and runtime from different
releases is the usual cause of "it paired fine yesterday" and of odd terminal
behaviour. Every rebuild resolves the currently released tag from
<https://github.com/stablyai/orca/releases/latest> (`versions.sh`), and the image
exports it as the `ORCA_VERSION` environment variable so a deployed container can
be compared with a client at any time. `unraid-stack`'s `verify-dev-stack.sh` does
that comparison and reports drift.

## Pairing

The pairing URL (`orca://pair?code=...`) is a **capability — treat it like a
password**: it carries the device token and the E2EE key. Never expose port
`6768` to the public Internet; use LAN / Tailscale / WireGuard.

Orca persists its state (device registry, E2EE keypair, projects, worktree
metadata, terminal history) under `/root/.config/orca`. That directory must be on
a volume or the pairing is lost on recreate. A `/root/.config/Orca` twin used to be
mounted as well; measured 2026-12-14 it stayed empty (0 bytes) while the lowercase
one held 480 MB, so the twin was removed rather than kept as dead weight.

## Notes

- **Root + `--no-sandbox`.** The entrypoint runs as root and adds
  `--no-sandbox` (Electron refuses its sandbox as root). To run unprivileged,
  add a user and remap the `~/.config` paths.
- **Agent discovery is PATH-based.** Orca scans `~/.opencode/bin` (where the
  installer places opencode) among other install dirs; no config file needed.
- **Headless display.** Orca starts Xvfb itself when `DISPLAY` is unset; the
  entrypoint installs `xvfb` with the rest of the Electron stack when
  `ORCA_ENABLE=1`, and `LIBGL_ALWAYS_SOFTWARE=1` avoids GPU/DRM warnings.
- **No official Orca image exists**; this image is built here.

## Build locally

```sh
./build.sh                 # -> dev-stack:local
TAG=dev-stack:test ./build.sh
```

## License

MIT — see [LICENSE](LICENSE). Upstream tools keep their own licenses.
