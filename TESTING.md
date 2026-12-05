# Offline tests

## Run everything

```text
cd /Users/zmx/Projects/projects/ipquality
/bin/zsh -f scripts/test-offline
```

Prerequisites: macOS `/bin/zsh`, `/usr/bin/ruby` with its bundled Minitest,
`jq` on `PATH` and `/usr/sbin/lsof`. The two account MCP suites also need Node
24.5+ and the dependencies restored once with `npm ci --offline --ignore-scripts`
in `mcp/` (the lockfile references sibling `/Users/zmx/Projects/myutils`
packages through `file:` paths). No API key, Clash cache or Mihomo is needed.

The runner pins `LC_ALL=en_US.UTF-8`, loads every `test/*_test.rb` into one
Minitest run, then runs `npm --prefix mcp/ipqs run check` (TypeScript build,
tests, static doctor) and `npm --prefix mcp/provider-accounts test`. Every suite
runs even after a failure; the last line is `OFFLINE TESTS OK` or
`OFFLINE TESTS FAILED: <suites>`, with exit status 0 only on success. On an
idle M4 the whole run takes about 10–15 seconds: reporter 5–8 s, IPQS ~3 s,
provider accounts ~1 s. Wall time tracks machine load (22 s at load average 65
on 2026-12-04), so compare CPU time (`user`+`sys` from zsh `time`) against an
exported `git archive HEAD` copy when judging a speed change.

Nothing contacts external HTTP, DNS, SMTP, SSH or paid providers. Runner
lifecycle tests open a fake listener on `127.0.0.1` and check its owner with
`lsof`; in a sandbox that blocks local listeners those tests fail, which means
lifecycle coverage did not run rather than a regression. A fixture pass proves
neither a live account session nor current provider availability.

## Focused runs

Minitest options pass through the complete runner to the Ruby suites only.

```text
/usr/bin/ruby test/providers_test.rb
/usr/bin/ruby test/report_test.rb --name test_report_writer_rejects_existing_files_links_and_missing_parents
/bin/zsh -f scripts/test-offline --seed 12345
npm --prefix mcp/ipqs run check
npm --prefix mcp/provider-accounts test
```

Reporter suites only:

```text
/usr/bin/ruby -e 'Dir.glob("test/*_test.rb").sort.each { |file| require File.expand_path(file) }'
```

After IPQS dashboard-read changes, also run the manual Chrome fixture. It checks
visible API-key candidates and hidden/CSS/inert exclusions with every request
blocked:

```text
npm --prefix mcp/ipqs run test:browser-text
```

Supervisor's weekly `test.ipquality.test-offline` runs the complete runner
([SERVICES.md](SERVICES.md#external-weekly-check)).

## Find the right test

Each suite maps to one area of the code; check it before adding coverage.

| File | Covers |
| --- | --- |
| `test/common_test.rb` | `common/`: secret curl stdin, HTTP envelopes, batched jq fields, jq predicates, proxy overrides, ANSI cleanup, DMS and map links |
| `test/ip_quality_test.rb` | `bin/ip-quality`: plans (including which scopes and targets disclose each TLS retry), option parsing, live gates, failed egress discovery and its TLS-handshake rounds, the same-route TLS-handshake retry end to end in English, `--help`/`--version`, validators and IPv4 range boundaries, per-scope required commands, fixture DNSBL and mail runs |
| `test/providers_test.rb` | Provider parsers and adapters: literal JSON, ipapi and Ping0 outcomes, Cloudflare/Ipregistry/IPQS, RIPEstat (`not_announced`, failure statuses) and Shodan (`not_found`, IPv6 sends nothing), credential loading and rejection, IPQS preflight |
| `test/check_place_test.rb` | Check.Place relay pauses and MaxMind validation with IPinfo fallback |
| `test/scamalytics_test.rb` | Scamalytics page parsing and its single same-route fallback |
| `test/public_fallbacks_test.rb` | IP2Location public fallback; ipdata owned-key risk, relay versus keyless geography, target binding, key redaction and route/failure preservation; official AbuseIPDB key use |
| `test/public_demo_test.rb` | DB-IP visitor/page fallback and IPWHOIS demos; explicit-target suppression, quota distinctions, target binding and preserved failure metadata |
| `test/source_selection_test.rb` | Source presets/IDs, IPQS AliDNS policy, deselected versus failed sources |
| `test/query_route_test.rb` | IPQS/Cloudflare direct-IPv4 fallback end to end, plus the whole retry/no-retry matrix of `query_route_request` in one probe |
| `test/report_test.rb` | `report/`: matrices, terminal cell widths, every query-status label in both languages, fallback labels, the TLS-retry note, JSON typing, full addresses and routed prefixes, report files |
| `test/repository_test.rb` | Runtime-source bans, vendored references, file safety, AGPL provenance |
| `test/route_runner_test.rb` | `bin/ip-quality-route` in-process (serial): menus and listings, option and usage errors, plan disclosures (sources, IPQS DNS policy, TLS retries), forwarded reporter arguments and exit status, exit codes for usage/input/session/unexpected failures, leaf rendering and profile/registry parsing, workspace location, snapshots, printable text |
| `test/runner_lifecycle_test.rb` | `runner/` sessions and process groups (parallel): workspace removal on success and failure, stale-workspace scavenging rules, the isolated loopback proxy in a confirmed exact-leaf report, SIGTERM shutdown, bounded port attempts when Mihomo never listens, group TERM then KILL |
| `mcp/ipqs/tests/` | IPQS API, HTTP auth (concealed logout links, lookalike attributes), rendered-page classification and the one-submit saved login on a synthetic page (`tests/support/fake-page.ts`, whose callbacks also run serialized in a fresh realm to prove they are self-contained), dashboard text over an intercepted HTTP client with a synthetic shared profile and cookie write-back, TOTP independent of a completed CAPTCHA field, shared-Chrome tabs and release, secrets, default-windowless stdio contract |
| `mcp/provider-accounts/tests/` | `tests/support/offline-runtime.mjs` swaps the shared Chrome modules for synthetic ones, redirects `secrets/` to a temporary directory (any other secret path throws), records loopback leases and answers `http-read` requests; `tests/support/synthetic-page.mjs` is an htmlparser2 page that records every action. On them: account open/read/signup/key import, Cloudflare token preparation, creation and API proof, TOTP enrollment and recovery codes, each with its stop cases and one-submit receipts. Also HTTP identity versus account status, with the shared profile's cookies and `browser_unavailable` when its Chrome cannot start; login/terms/challenge outcomes, including a resolved initial 403 reaching form validation; ipapi session reuse and normal expired-session login; signup/TOTP; public-provider probes; ipdata identity from the dashboard's shared-profile token, expired tokens and risk projection; shared-Chrome tabs (own reads, kept flows per provider, release) in `browser-read.test.mjs`; the cookie diff and write-back of `mcp/common/shared-cookies.mjs` (`shared-cookies.test.mjs`); shared checkbox verification (`verification.test.mjs`); DB-IP page reads from a sanitized fixture and injected reader (`dbip-page.test.mjs`); stdio contract |

The MCP suites resolve the shared Chrome modules (`@myutils/web-text/shared-chrome`,
`/dedicated-chrome`) to synthetic ones and intercept HTTP; no real profile,
credential, Chrome process or provider request is involved.

All reporter suites inherit `test/support/reporter_test_case.rb`:

| Helper | Use |
| --- | --- |
| `zsh(probe, *args)` / `zsh!(probe, *args)` | Run a zsh snippet; `zsh!` also asserts success and empty stderr and returns stdout |
| `reporter_functions(*names)` | Source text of named reporter functions, for probes that need only a few |
| `run_script(*args, env:)` | Run a copy of the reporter in a private workspace whose `curl`/`dig`/`nc`/`ssh` are tripwires unless replaced by `write_fake_command` |
| `run_route(args, stdin:, **options)` | Run the route command in-process; the Clash cache defaults to an absent directory |
| `fixture_path`, `fixture_json`, `provider_library`, `write_ipqs_key`, `with_environment`, `NO_PROXY_ENV` | Fixture paths, provider sources, a workspace IPQS key, temporary `ENV` overrides and a proxy-free environment |

`test/support/runner_fixtures.rb` (`include RunnerFixtures`) holds what both
runner suites share: the fixture Clash profile and Verge cache, a real
`IsolatedMihomoSession` on an injected temporary parent (`leaf_session`), fake
loopback Mihomo programs, private YAML writers and child-process checks. A
support module reaches base-class constants as `ReporterTestCase::RUNNER`,
because Ruby resolves a module's constants where the module is written.

Suites that neither change `ENV` nor install signal handlers call
`parallelize_me!` and run concurrently. Minitest runs every serial suite first,
on the main thread, so serial time adds directly to the wall time while
parallel suites overlap. `ENV` and signal handlers are process-wide:
`route_runner_test.rb` stays serial because the route command installs HUP and
TERM handlers in the test process and some cases change `ENV`; run in parallel,
one test's environment leaks into another's reporter process. Cases that only
spawn and signal their own children belong in a parallel suite, which is why
the Mihomo and process-group cases live in `runner_lifecycle_test.rb`; moving
them there cut the serial suite from about 2.5 s to about 1 s. The base class
sizes Minitest's pool to one thread per core (system Ruby's Minitest 5.11
otherwise uses two); set `N` to override.

## Find untested branches

Coverage runs are for finding gaps, not part of the suite. In-process Ruby
code is measured; anything a test runs as a child process (`run_script`, the
reporter under the route command, a subprocess runner program, Mihomo) is not.

```text
/usr/bin/ruby -rcoverage -e 'Coverage.start(lines: true); require "minitest"; Minitest.after_run { Coverage.result.each { |path, data| next unless path.include?("/runner/") || path.end_with?("bin/ip-quality-route"); missed = data[:lines].each_index.select { |i| data[:lines][i] == 0 }.map(&:succ); puts "#{File.basename(path)}: #{missed.size} missed #{missed.join(",")}" } }; %w[route_runner_test runner_lifecycle_test].each { |name| require File.expand_path("test/#{name}") }'
```

Add `branches: true` to `Coverage.start` and read `data[:branches]` for branch
detail. For the MCPs, Node's built-in coverage works with an include filter
(exclude globs did not keep the sibling myutils packages out):

```text
cd mcp/provider-accounts && node --test --experimental-test-coverage --test-coverage-include='**/mcp/provider-accounts/*.mjs' --test-coverage-include='**/mcp/common/*.mjs' tests/*.test.mjs
cd mcp/ipqs && ../node_modules/.bin/tsx --test --experimental-test-coverage --enable-source-maps --test-coverage-include='**/mcp/ipqs/src/*' tests/*.test.ts
```

`server.ts` and `server.mjs` run only inside the stdio subprocess tests, so they
show as uncovered there.

## Writing tests that last

- Assert observable outcomes: unknown versus false/zero, the original route
  failure versus the fallback result, selected versus disabled sources, request
  counts and target binding, and that secrets never reach arguments or output.
- Process count is the suite's cost. Run a decision matrix (a parser's invalid
  bodies, a status mapping, the retry policy) in one zsh probe that loops over
  its cases, and keep full `run_script` reporter runs for a few representative
  end-to-end cases. Moving the 14-case query-route matrix into one probe cut
  that suite from about 7.7 s to 0.5 s. A case that needs fresh arrays runs in
  a `( … )` subshell inside the loop, which forks without re-sourcing the
  libraries.
- Separate per-case output with a marker such as `@@case@@`, not `--`: table
  rule lines (`-----+-----`) end in `--` and split a case in two.
- A probe variable that shares a name with a report array (`shodan`, `ipapi`)
  fails with "attempt to set associative array to scalar"; name scalars after
  their role (`exposure`, `ripe`).
- Prefer one table-driven test over several near-identical methods, and keep a
  provider's schema cases in its own suite. Every new provider gets a sanitized
  fixture in `test/fixtures/<provider>/`.
- Shared myutils behavior (redaction, TOTP, secret files) is tested in myutils;
  here, test only how this project applies it.
- Fake network commands match on the request and append to a calls file, so a
  test can prove both what was sent and that nothing else was. Functions stubbed
  inside a probe often run in a `$(...)` subshell, so record calls in a file, not
  a shell variable. Requests that read an HTTP code pass
  `--write-out $'\n%{http_code}'`, so a fake that logs `"$*"` writes two lines
  per call; log `"${*//$'\n'/ }"` or a request label when counting lines. The
  reporter's retry pause is the `sleep` command, which a fake can record. The
  tripwires cover command lookups, not new socket APIs or absolute-path
  executables, so review any new transport.
- Fixtures spell control and combining characters as escapes (`\u0301`,
  `\0`, `\e`). Some editing tools write the decoded character instead, which
  still passes but hides the case; check `git diff` for raw bytes.
- Lifecycle tests inject `temp_parent` into the real `IsolatedMihomoSession`
  and stop their own fixture children in `ensure`. The production parent
  prefers `~/tmp/work/infrastructure/network`, so `TMPDIR` alone does not
  redirect it; the one test of that choice sets both `HOME` and `TMPDIR` in the
  serial suite. Keep success, failure, signal, never-listening and
  abandoned-workspace cases.
- A fake Mihomo is a small zsh script: exit 0 for `-t`, otherwise listen (or
  exit, or log its arguments) as the case needs. Recording each start in a file
  shows how many attempts ran; a fake that exits at once makes the bounded
  retry finish in milliseconds instead of waiting for the start timeout.
- Timing assertions check the side that cannot flake: a graceful stop finishes
  well inside its timeout, and a stop of a process that ignores TERM takes at
  least the timeout before KILL.
- Source-text checks in `repository_test.rb` cover provenance and the runtime
  constructs the project leaves out (Bash-only syntax, `eval`, piping curl into
  a shell, package installers, the upstream telemetry/upload hosts, cookie
  bundles, curl without `-q`). Internal
  names, helper filenames and section numbers change in refactors (for example
  `db_shodan_internetdb` → `db_shodan`), so other tests reach behavior through
  functions and outputs.

Before committing, run the complete suite and `git diff --check`, and update
your lane's entry in [HANDOFF.md](HANDOFF.md).
