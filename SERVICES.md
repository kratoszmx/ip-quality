# Services and process lifetime

This project runs no daemon, launchd job or cron entry. Both CLI entrypoints run
on demand and exit with the report; the account MCP servers are stdio processes
that live as long as their client. Supervisor owns the only scheduled job, the
weekly offline test, outside this repository.

## Processes a run can start

| Mode | Processes and lifetime |
| --- | --- |
| Reporter; direct or specific-IP runner route | Runs `bin/ip-quality` once; starts no Mihomo |
| DB-IP daily-limit recovery in an IPv4 egress report | One Node process imports myutils/web-text and reads the exact public IP page in a fresh hidden Chrome (CDP 19607, operation lease 19606, 30-second read budget); the browser closes on completion or cancellation |
| Exact-leaf plan or name listing | Reads local inputs only |
| `--config-test-only` | Runs Mihomo with `-t` on a rendered private profile, then exits; no listener or lookup |
| Confirmed exact-leaf report | Starts a private Mihomo on a random `127.0.0.1` port, verifies it owns the listener, runs the reporter through it, then stops it |
| `mcp/ipqs` | Stdio server. Auth checks and default dashboard text use HTTP; login, controls and setting changes use hidden tabs of the shared Chrome, one browser operation at a time |
| `mcp/provider-accounts` | Stdio server. Account reads use HTTP; login, signup and setup tools use hidden tabs of the shared Chrome under per-provider operation leases 19603/19604/19605 |

## Exact-leaf Mihomo lifecycle

`runner/isolated_mihomo_session.rb` owns the private Mihomo;
`runner/process_group.rb` stops it.

- **Workspace.** Each session makes a `0700` directory named
  `ip-quality-leaf-<pid>-*` with an owner marker (`.ipquality-owner-pid`). It
  goes under `~/tmp/work/infrastructure/network` when that is a real directory
  owned by the user with no group or other access, otherwise under the system
  temporary directory, so a shared scratch area with loose permissions never
  holds a rendered profile.
- **Start.** Mihomo runs in its own process group on a random loopback port and
  gets 10 seconds to listen. The runner accepts the port only when `lsof`
  shows that process owns the listener; a Mihomo that exits or never owns the
  port gets a fresh port, up to 5 attempts, then the run fails without
  reporting.
- **Stop.** TERM goes to the whole process group, so Mihomo's children stop
  too; a group still alive after 3 seconds gets KILL. The reporter child is
  stopped the same way when the runner receives Ctrl-C, HUP or TERM.
- **Cleanup.** Success, failure and handled interruption remove the workspace.
  A later session removes a leftover workspace only when it is a real `0700`
  directory owned by the user and its recorded owner process is gone; a live
  owner, a loose mode, an unreadable marker or a symlink leave the entry as it
  is. `-o` reports live elsewhere and are never touched.

The installed Clash Verge service, active profile and subscription cache are
external inputs; the runner reads them and never starts, stops, reloads or
rewrites them.

DB-IP's optional browser uses an owned temporary profile under the system
temporary directory, no saved login or cookies, no persistent cache and no
window. The shared worker owns browser and profile cleanup; the provider accepts
the label only when cleanup is confirmed and leaves the observation unknown
otherwise. It keeps the HTTPS proxy the runner selected, or disables proxies
for direct mode. Unsupported interface or bypass settings and IPv6 targets skip
this fallback.

## Account MCP start and stop

| Package | Prepare | Start for an MCP client | Offline check |
| --- | --- | --- | --- |
| IPQS | `npm --prefix mcp/ipqs run build` | `npm --prefix mcp/ipqs start` | `npm --prefix mcp/ipqs run check` |
| Provider accounts | None | `npm --prefix mcp/provider-accounts start` | `npm --prefix mcp/provider-accounts test` |

Every page is a tab of the one dedicated Chrome on the shared profile (the text
browser's saved profile, CDP 19551), which holds these accounts' logins.
myutils starts that Chrome hidden when none runs and its idle watcher closes it
after 30 minutes without use; neither MCP launches or stops a Chrome of its own.
The launch works only in the owner's macOS GUI session; elsewhere myutils
refuses it and the MCPs report the browser as unavailable, not as logged out
([why](MCP.md#saved-login-protection)).

- IPQS `ipqs_close_browser` releases the tab this server kept and its
  attachment; `auth:check` opens no page. Dashboard control reads close their
  own tab.
- `provider_account_close_browsers` releases the provider server's kept tab.
  Multi-step setup tools continue on the tab the opening call kept, for the same
  provider, until it is released, server shutdown releases it, or the Chrome
  closes when idle.
- A window of the same Chrome opens only for `visible=true` or the manual IPQS
  login script; no failed HTTP or hidden operation opens one.
- The former per-MCP profiles and session files (`mcp/ipqs/.state/`,
  `mcp/provider-accounts/.state/`) stay on disk as rollback data; no code reads
  them or starts a browser on them.

A manual signup that a site refuses in an automated browser can run in
myutils `openRealChrome` on a dedicated persistent profile without CDP; the
owner closes that window. Its profile is listed in
[CREDENTIALS.md](CREDENTIALS.md#account-mcp-files), and keeping the profile
proves neither signup nor authentication.

## External weekly check

| Supervisor ID | Runs |
| --- | --- |
| `test.ipquality.test-offline` | `/bin/zsh -f scripts/test-offline` from the project root: reporter, route runner and both account MCPs |

The schedule belongs to `/Users/zmx/Projects/supervisor`
(`supervisor/integrations/testing.py`); check it with `inventory` there. No IPQS
account probe, API-expiry check or mail watch is scheduled for this project; the
manual probes in [MCP.md](MCP.md) are not monitoring.

## Health checks

There is no resident endpoint or restart command. Network-free checks:
`/usr/bin/ruby --disable-gems bin/ip-quality-route --direct` (prints a plan) and
`/bin/zsh -f scripts/test-offline`. They validate plans and fixtures, not
current provider availability or real-node health.
