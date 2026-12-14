# dev-stack

Docker image bundling dev tooling for coding agents, on **Debian stable**:

- **[Orca](https://github.com/stablyai/orca)** - headless agent development
  environment (`orca serve`). **Optional**: it is not baked into the image
  (273 MB AppImage + 255 MB Electron stack). Set `ORCA_ENABLE=1` and it is
  downloaded on first start.
- **[opencode](https://opencode.ai)** CLI.
- `git`, `git-lfs`, **GitHub CLI** (`gh`).
- **Node.js 22 LTS** + `npm`, and **bun** - JS runtimes and package managers.
- **Language toolchains:** C (`gcc`/`make`/`pkg-config`, so `cargo check` /
  `cargo test` / `clippy` can link), Rust via rustup (latest stable `RUST_VERSION`:
  `cargo`, `rustc`, `rustfmt`, `clippy`, `rust-analyzer`),
  Python 3 (`pip`, `venv`) + `uv` with `ruff` and
  `basedpyright`, Lua, plus the `wasm32-unknown-unknown` Rust target the Aidoku
  sources are compiled for. rakuyomi itself builds for the host, ARM musl
  e-readers (via `cross`) and Android (via cargo-ndk, NDK not included).
  (`luajit`, `luacheck` installed exactly as rakuyomi's CI does, `busted`
  running the plugin specs under LuaJIT, plus `stylua`, `selene` and
  `lua-language-server`).
- `cmake`, `fish`, `zsh`, `sqlite3`, `shfmt`.
- **Aidoku CLI** (`aidoku`) - builds and packages the Aidoku sources, at the
  revision `versions.sh` resolved (same `cargo install --git` their CI runs).
- `tmux`, `ripgrep` (`rg`), `fd-find`, `openssh-client` (git over SSH), `tzdata`,
  `jq`, `yq` (with `python3-yaml`, so `import yaml` works), `shellcheck`,
  `actionlint`, `hadolint`, `curl`, `unzip`/`zip`, `less`, `procps`.

`xvfb`, `fluxbox` (332 MB of X server dependencies) and `ffmpeg` (511 MB) are
deliberately absent: rakuyomi's `ci/run-e2e-tests.sh` needs all three, but only
when it runs. Install them for that session:

```sh
apt-get update && apt-get install -y --no-install-recommends xvfb fluxbox ffmpeg
```

Everything else is baked at build time. The `Dockerfile` pins no versions:
`versions.sh` resolves the latest upstream release of each tool (`gh`,
opencode, Rust stable, actionlint, hadolint, stylua, selene, lua-language-server,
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
- **Node 22 LTS / bun** for the JavaScript source formats those readers consume
- `zip` / `unzip` to package a `.koplugin`, `git` / `gh` for the PR flow

Not baked yet (tracked on issue #1): Swift for Aidoku sources, Kotlin for
Tachiyomi/Keiyoushi, Dart for Mangayomi.

## Image

Published to GHCR by GitHub Actions on every push to `main`, every `v*` tag, and
once a day at 04:00 EST (09:00 UTC), so a nightly build picks up new upstream
releases even when nothing changes here:

```
ghcr.io/bacondroid/dev-stack:latest
ghcr.io/bacondroid/dev-stack:sha-<short>
```

To pin one tool for a single build, export `PIN_` plus its name:

```sh
./build.sh                          # every tool at its latest release
PIN_ORCA_VERSION=v1.4.278 ./build.sh
```

The variables are `PIN_GH_VERSION`, `PIN_OPENCODE_VERSION`, `PIN_ORCA_VERSION`,
`PIN_RUST_VERSION`, `PIN_ACTIONLINT_VERSION`, `PIN_HADOLINT_VERSION`,
`PIN_STYLUA_VERSION`,
`PIN_SELENE_VERSION`, `PIN_LUA_LS_VERSION`, `PIN_UV_VERSION`,
`PIN_RUFF_VERSION`, `PIN_BASEDPYRIGHT_VERSION`.

## Orca (optional)

Orca is 273 MB of AppImage plus a 255 MB Electron/X11 stack, so it is not in
the image. The entrypoint installs both on first start when `ORCA_ENABLE=1`,
and does nothing otherwise:

```sh
docker run -d --name dev-stack --init \
  -e ORCA_ENABLE=1 \
  -e ORCA_PAIRING_ADDRESS=<LAN-or-Tailscale-IP> \
  -p 6768:6768 \
  -v devstack-orca-cache:/root/.cache/orca \
  -v devstack-orca:/root/.config/orca \
  -v devstack-orca-upper:/root/.config/Orca \
  -v "$PWD":/workspace \
  ghcr.io/bacondroid/dev-stack:latest
```

- With `ORCA_ENABLE` unset (or `0`) the container runs `sleep infinity`: it is
  a normal dev container for `docker exec`, with no Orca and no download.
- With `ORCA_ENABLE=1` the first start downloads the AppImage, `apt-get`
  installs the Electron libraries, extracts the AppImage (no FUSE needed) and
  serves as before. The two costs are paid once: `ORCA_CACHE_DIR`
  (`/root/.cache/orca`, mount it) keeps the AppImage, the libraries are a
  container-layer cost and come back on recreate.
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
  -v devstack-orca:/root/.config/orca \
  -v devstack-orca-upper:/root/.config/Orca \
  -v devstack-opencode:/root/.config/opencode \
  -v "$PWD":/workspace \
  ghcr.io/bacondroid/dev-stack:latest
```

- **Secrets survive a recreate.** Two stores live on the mounted volume:
  `auth.json` for the provider keys the entrypoint seeds, and
  `dev-stack-secrets.json` for the ones opencode does not manage (GitHub token,
  glab token and host, Gmail, the server password, the UniFi key). Both follow one
  rule: **a non-empty environment value overwrites the stored entry, an empty or
  missing one keeps it**. A blank template field therefore never erases a key.
  Container environment is frozen at creation, so the entrypoint exports the
  stored values before anything forks.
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
`open-design`, keeping any other stored credentials. The provider itself
(`baseURL`, models) must still be declared in the opencode config under
`/root/.config/opencode`. `auth.json` lives in `~/.local/share/opencode`, which
is not a volume in the example above, so the key is re-seeded on every start.

## AIReiter API key (optional)

Set `AIREITER_API_KEY` (key for the Coding Plan, <https://aireiter.com/coding-plan>)
and the entrypoint stores it in opencode's `auth.json` under **both** provider ids of
that plan - `aireiter` (OpenAI-compatible) and `aireiter-anthropic` (Anthropic
Messages) - because one plan and one key serve the two endpoints. Any other stored
credential is kept, and the file is left mode 600.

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
`qcode-chat`, keeping any other stored credential and leaving the file mode 600.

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
id, keeping any other stored credential and leaving the file mode 600.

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
convention still finds the key. Nothing else changes: a missing variable seeds nothing.

All the subscriptions therefore appear in one place:

```sh
docker exec dev-stack sh -c 'jq -r "keys[]" ~/.local/share/opencode/auth.json'
```

## opencode server (optional)

Set `OPENCODE_SERVE_PORT` (e.g. `4096`) and publish `-p 4096:4096` to also run a
headless `opencode serve` alongside Orca, for direct TUI/web attach.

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

Two optional variables carry a Gmail credential. Neither is baked into the
image: the entrypoint does not read them, the container simply inherits them
from the environment, the same way as every other key on this page.

`GMAIL_APP_PASSWORD` is an [app password](https://support.google.com/accounts/answer/185833)
from <https://myaccount.google.com/apppasswords> (the account needs 2-Step
Verification first). It authenticates SMTP and IMAP against `smtp.gmail.com`
and `imap.gmail.com`, so a client in the container can send mail as the account
and read its replies.

`GMAIL_OAUTH_CLIENT_JSON` is the *contents* of an OAuth client JSON of type
Desktop app, from <https://console.cloud.google.com/apis/credentials>, with the
Gmail API enabled and the `gmail.readonly` scope. It reads mail and nothing
more: it cannot send, delete or modify anything.

They are alternatives, not a pair. An app password needs no Google Cloud
project; the OAuth client does, but grants a read-only scope. Leave both empty
to pass nothing through, and declare them as masked variables in whatever
overlay starts the container.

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
