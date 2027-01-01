# tls-bogo

> [!WARNING]
> **This is a test harness for `pkg/tls`, which is early pre-alpha and not yet independently audited. Do not use `pkg/tls` in production.** Passing conformance vectors does not constitute a security audit.

`-shim-path` harness running BoringSSL's [BoGo](https://boringssl.googlesource.com/boringssl/+/refs/heads/main/ssl/test/PORTING.md) TLS 1.3 suite against `pkg/tls` (client and server), outside the root bootstrap workspace; `stelc-dev tls-bogo` caches the pinned BoringSSL commit privately and exports an isolated copy via `git archive`.

## Files

- `package.stelc` — `tls_bogo` package (depends on `tls`; POSIX `connect` FFI for IPv6 loopback).
- `workspace.stelc` — opt-in workspace boundary.
- `main.stelc` — BoGo shim driving `pkg/tls` sans-I/O.
- `expectations.stelc` — peer alerts, handshake checks, runner.
- `tests.stelc` — offline unit tests.
- `config.json` — `ShimConfiguration` (`ErrorMap`, `DisabledTests`) plus `XFailTests`.

The runner lives in `apps/bdev/tls_bogo/` and is invoked as `stelc-dev tls-bogo` (disposable build, pinned BoringSSL, strict BoGo, `XFailTests`).

## Run

Prerequisites: `stelc`, `git`, `go`. On POSIX, when a persistent cache directory is active (`BOGO_CACHE_DIR` set or `HOME` non-empty), ownership checks also require `/usr/bin/id` (or `/bin/id`) and `/usr/bin/stat` (or `/bin/stat`).

```sh
stelc-dev tls-bogo
```

Filter by pattern, pass `--repo DIR` when running outside the checkout, or enforce strict `xfail`/`xpass`:

```sh
stelc-dev tls-bogo --test 'KeyUpdate-*'
stelc-dev tls-bogo --repo /path/to/stelc
stelc-dev tls-bogo --strict-xfail
stelc-dev tls-bogo --fail-on-xpass
```

An empty variable, invalid option/value (including `--test ""` or `--skip ""`), or non-executable/directory `BOGO_SHIM_BIN` exits `2`.

| Variable | Default | Purpose |
| --- | --- | --- |
| `STELC_BIN` | `stelc` | Compiler path (canonicalized if it contains `/`) or command name |
| `BOGO_SHIM_BIN` | unset | Prebuilt shim path (canonicalized; skips `stelc build`) |
| `BOGO_CACHE_DIR` | `${XDG_CACHE_HOME:-${HOME}/.cache}/stelc-tls-bogo` | Private BoringSSL cache (non-symlink dir owned by current UID, mode `0700`). Without `HOME`, uses private temp dirs in `WORKDIR` for cache and (when unset) `GOCACHE`/`GOPATH`, cleaned on exit |
| `BOGO_IDLE_TIMEOUT` | `5s` | Positive single-unit integer Go duration within signed 64-bit nanoseconds (e.g. `5s`, `500ms`) for BoGo `-idle-timeout` |
| `BOGO_NUM_WORKERS` | unset | Positive integer (`1..=2147483647`) for BoGo `-num-workers` |
| `BOGO_PATCH_RFC5280_SAN` | `1` | `0` or `1`; marks empty-subject leaf `subjectAltName` critical in scratch `certs.go` |
| `BOGO_STRICT_XFAIL` | `0` | `0` or `1`; exit `1` if any `XFailTests` entry fails |
| `BOGO_FAIL_ON_XPASS` | `0` | `0` or `1`; exit `1` if any `XFailTests` entry passes unexpectedly |
| `BOGO_KEEP_WORKDIR` | `0` | `0` or `1`; keep staging workspace, JSON output, and runner log |

`BOGO_PATCH_RFC5280_SAN=1` (default) marks `subjectAltName` critical on empty-subject leaf certs in the exported scratch `certs.go`, so `pkg/tls`'s strict RFC 5280 §4.2.1.6 check accepts BoGo's default leaf certs; set it to `0` for unmodified BoGo.

## Manual build

Stage a disposable workspace with `std`, `pkg/verify`, `pkg/tls`, `tools/tls-bogo`:

```sh
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
mkdir -p -- "$WORK/pkg" "$WORK/tools"
cp -RP -- std "$WORK/std"
cp -RP -- pkg/verify "$WORK/pkg/verify"
cp -RP -- pkg/tls "$WORK/pkg/tls"
cp -RP -- tools/tls-bogo "$WORK/tools/tls-bogo"
printf 'Workspace { members: ["std", "pkg/verify", "pkg/tls", "tools/tls-bogo"] }\n' > "$WORK/workspace.stelc"

(
  cd -- "$WORK" \
    && STELC_STD_STORE=0 stelc load --db .db . \
    && STELC_STD_STORE=0 stelc check --db .db tools/tls-bogo/ \
    && STELC_STD_STORE=0 stelc lint --db .db --json tools/tls-bogo/main.stelc \
    && STELC_STD_STORE=0 stelc build --db .db --release tls_bogo.main -o tls-bogo
)
```

## `DisabledTests` vs `XFailTests`

- **`DisabledTests`** in `config.json` lists non-goal/out-of-scope suite areas skipped by BoGo.
- **`XFailTests`** in `config.json` lists exact expected TLS 1.3 failures evaluated by `stelc-dev tls-bogo` (distinct from `DisabledTests` non-goals); see that file for rules and test names.

See `main.stelc` and `expectations.stelc` for `KeyUpdate` tail retention, record-open behavior, error tokens, exit-`89` flags.
