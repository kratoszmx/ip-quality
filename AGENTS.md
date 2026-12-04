# AGENTS.md

A source-auditable IP reputation and quality reporter derived from
`xykt/IPQuality`. It asks up to 15 named sources about one IP address (the
current egress, a given public IP or one proxy-subscription
node) and reports each source separately — no combined quality score, and a
failed or missing answer is `unknown`, never clean. Shell code runs with
`/bin/zsh`; the route runner uses only the system Ruby standard library.

## Start here

The user runs the normal interactive, all-source command:

```text
cd /Users/zmx/Projects/projects/ipquality && /usr/bin/ruby --disable-gems bin/ip-quality-route --confirm-network-lookup -4
```

It asks for direct, one public IP, or a subscription leaf. DNS repair, retries
and source fallbacks run on their own, so the user needs no presets or
diagnostic flags; those flags exist for agents. Everything below is for agents.
These commands are network-free:

```text
cd /Users/zmx/Projects/projects/ipquality
/bin/zsh -f bin/ip-quality --help
/usr/bin/ruby --disable-gems bin/ip-quality-route --direct
/usr/bin/ruby --disable-gems bin/ip-quality-route --help
/bin/zsh -f scripts/test-offline
```

Without `--confirm-network-lookup`, both entrypoints only validate options and
print a disclosure plan; a plan is not a measurement. A live run is a separate
action after the user accepts the disclosure.

| Document | Read it for |
| --- | --- |
| [HANDOFF.md](HANDOFF.md) | Current status, open issues, recent changes and live evidence |
| [PROVIDERS.md](PROVIDERS.md) | Consent and routes, scopes, fixed-IP lookups, source selection, fallbacks, display mapping; links each `providers/<source>.md` contract |
| [TESTING.md](TESTING.md) | Running the offline suites, which suite covers what, test helpers |
| [COMMON_FUNCTIONS.md](COMMON_FUNCTIONS.md) | Shared helpers in `common/`, their callers and boundaries |
| [SERVICES.md](SERVICES.md) | Processes a run starts (no daemon) and the external weekly test |
| [MCP.md](MCP.md) | The two account MCP servers: first calls, access methods, lessons, evidence |
| [CREDENTIALS.md](CREDENTIALS.md) | API-key names and precedence, private account/TOTP file locations |
| [UPSTREAM.md](UPSTREAM.md) | AGPL provenance and material modifications |

`README.md` is intentionally absent, and there is no project-specific skill.

## Architecture

A live run flows through four layers:

1. **Route runner** — `bin/ip-quality-route` (Ruby) shows the menu or parses
   flags, then prepares the route: it clears proxy variables for direct and
   specific-IP runs, or starts a private loopback Mihomo for one exact
   subscription leaf (`runner/`). Every run uses the same reporter.
2. **Reporter** — `bin/ip-quality` (zsh) enforces the consent gate and required
   commands, discovers the public egress unless a target was given, and calls
   each selected source's `db_<source>` adapter. `providers/sources.tsv` is the
   source catalog both entrypoints read.
3. **Providers** — `providers/<source>.zsh` fetches through the credential-safe
   helpers in `common/`, validates the response with `jq` and fills one
   associative array per source; `providers/<source>.md` is its contract.
   Relay pauses, query-route fallback and credentials also live here.
4. **Report** — `report/` renders cn/en terminal sections and tables and
   assembles JSON. Reports show the full tested IP and routed prefix.

Directory map: `common/` (helpers used by two or more modules; see
COMMON_FUNCTIONS.md), `ref/` (vendored DNSBL zones, ISO countries, non-public
IPv4 ranges), `mcp/` (optional account MCPs; `.state/`, `node_modules/`, `dist/`
are private), `test/` (offline suites on one base class in `test/support/`,
sanitized `test/fixtures/`), `secrets/` and `reports/` (private, ignored).
DB-IP's optional public-page fallback lives in `mcp/provider-accounts/dbip-page.mjs`
alongside its reviewed Node dependencies; it imports myutils' browser API
directly and does not start an MCP server or log into an account.

## Choose a route

| Need | Entrypoint |
| --- | --- |
| Current system route | `bin/ip-quality-route --direct` (IPv4 default, `-6` for IPv6); clears proxy variables, needs no Clash cache or Mihomo |
| One subscription node | `bin/ip-quality-route --subscription NAME --leaf NAME -4`; isolated private Mihomo, exact names |
| A chosen scope or public target IP | `bin/ip-quality --scope SCOPE [IP]`; see [route boundary](PROVIDERS.md#consent-and-route-boundary) |

Discover cached node names with `--list-subscriptions` and
`--subscription 'NAME' --list-leaves`. Only inline leaf proxies and their
`dialer-proxy` dependencies are supported, not groups or remote providers.
`--profile PATH` uses a local profile; `--config-test-only` runs Mihomo's local
check only. Without the Clash Verge cache the menu still offers direct and
specific-IP lookups. A system VPN/TUN can still affect direct traffic.
Menu **2** accepts one complete public IP and produces a standard report.
[Fixed-IP lookups](PROVIDERS.md#fixed-ip-lookups)

Both entrypoints default to `--sources all` and accept `--sources independent`
or an explicit ID list; unselected providers make no request and report
`disabled`. IPQS DNS repair, direct-IPv4 recovery, one same-route retry after a
TLS handshake failure and public-page fallbacks are automatic and disclosed in
the plan
([PROVIDERS.md](PROVIDERS.md#automatic-query-route-fallback)). Report flags:
`-j` JSON, `-E`/`-l en` English (default `cn`), and `-o FILE`
a new `.json`, `.ansi` or plain-text file (existing paths and links are rejected).

## Runtime requirements

The reporter needs `curl` and `jq`; `mail` adds `dig` and `nc`, `dnsbl` adds
`dig` and `xargs`. Exact-leaf runs also need `/usr/sbin/lsof` and Mihomo
(default `/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo`, or
`--mihomo PATH`) and read the Clash Verge `profiles.yaml`/`profiles/` cache
read-only. Missing dependencies stop explicitly; the project installs nothing.
Both entrypoints pin a UTF-8 locale themselves. Optional API keys are listed in
[CREDENTIALS.md](CREDENTIALS.md#reporter-api-keys).

Only DB-IP's daily-limit recovery additionally uses installed Node 24.5+, Google
Chrome and the optional `mcp/` dependencies (including sibling myutils/web-text).
It reads one IPv4 target page in a fresh hidden browser on the selected route,
then closes it. Missing optional dependencies leave DB-IP unknown; other
providers continue. Runtime never installs dependencies or opens a GUI.

## Provider account MCPs

[mcp/ipqs/AGENTS.md](mcp/ipqs/AGENTS.md) owns the IPQS dashboard, account probe
and the API key shared with the reporter.
[mcp/provider-accounts/AGENTS.md](mcp/provider-accounts/AGENTS.md) owns the
ipapi/Cloudflare/AbuseIPDB/ipdata accounts and account-free DB-IP/IPWHOIS probes.
Both are optional for the reporter; start with [MCP.md](MCP.md). Account
changes (signup, key import, settings, 2FA) are separate tools that each take a
literal confirmation argument, so a read or status check cannot change an
account.

## How the code keeps a run contained

- Shell code targets macOS `/bin/zsh` and the runner `/usr/bin/ruby
  --disable-gems` with its bundled standard library, so a run needs only the
  base system plus `curl` and `jq`. The upstream Bash 4 code was ported to zsh
  for this reason ([UPSTREAM.md](UPSTREAM.md#local-modifications)).
- Runtime installs nothing and runs no downloaded shell/CLI program. The
  optional DB-IP browser renders the official public page under myutils' target
  and lifecycle guards. MCP dependencies come from the reviewed
  `mcp/package-lock.json`, restored with `npm ci --offline --ignore-scripts` in
  `mcp/`.
- Without the exact `--confirm-network-lookup` flag, both entrypoints validate
  options and print a plan and nothing else. Each source sees the tested egress
  IP, which is why the plan names every selected source and each fallback.
- The runner reads the Clash Verge cache read-only and runs an exact leaf in a
  private temporary Mihomo on loopback, so testing a node leaves the user's live
  Clash selection and connections as they were; see [SERVICES.md](SERVICES.md).
- The code has no report upload, telemetry, advertisements or fetched
  executable configuration. Reference data is vendored with provenance.
- `.gitignore` keeps reports, keys, cookies, proxy credentials and account data
  out of Git. Keys are read from data-only private files and reach curl on
  standard input, so they appear in no process list, shell history or report.
- The reporter keeps no persistent cache. Clash Verge caches are inputs only;
  cleanup touches only the run's own temporary workspaces.

## Measurement model

Provider results and scales stay separately identifiable, including conflicts.
Failure, rate limiting, schema drift and missing dependencies are `unknown`,
never clean. Exact-leaf mode stays reputation-only; DNSBL and SMTP always use the
system route. DNSBL concurrency is 1–50.

## Development workflow

- The suites run offline: tripwire `curl`/`dig`/`nc`/`ssh` commands and
  sanitized fixtures stand in for providers, which keeps results deterministic,
  spends no quota and lets the weekly run work without network. Each provider
  has a fixture and a parser contract; see
  [TESTING.md](TESTING.md#writing-tests-that-last).
- Validate with `/bin/zsh -f scripts/test-offline`; a fixture pass does not
  establish provider availability or real-node connectivity. That takes a
  confirmed live run.
- Shared helpers in `common/` serve callers whose semantics match; source
  schemas, labels and lifecycle state live with their owners. A runtime change
  bumps `script_version` in `bin/ip-quality`.
- After validating, update the HANDOFF status (current state only; each lane
  replaces only its own entry), commit on `main`, push to both GitHub remotes
  (`github-kratoszmx` → `kratoszmx/ip-quality`, `github-kratosbackup` →
  `kratosbackup/ipquality`) and read them back.
- The AGPL-3.0 license and provenance are recorded in `UPSTREAM.md`; a material
  runtime change adds its line there. This directory is the worktree root with
  the only `.git`.
