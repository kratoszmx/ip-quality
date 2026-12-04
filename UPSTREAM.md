# Upstream provenance and modification notice

## Source snapshot

- Repository: <https://github.com/xykt/IPQuality>
- Upstream commit: `b59787d9832ab163cdf93c10759000ed4ba76cb0`
- Commit time: `2026-08-08T23:09:14+08:00`
- Commit subject: `Update ip.sh`
- License: GNU Affero General Public License v3.0
- Imported on: `2026-08-09`

The upstream repository was cloned into a temporary directory for inspection.
Its `origin` remote was removed before import. Only ordinary files were copied
into the top-level `network-manager/ip-quality/` directory; no upstream `.git/`
metadata, executable binary, submodule, or symlink was imported.

## Upstream file hashes

The hashes below identify the exact upstream inputs before local modification:

| Upstream path | SHA-256 |
| --- | --- |
| `ip.sh` | `760c1d7c44da4c904662ab37591c409ac58371fa2439a77e091f2c23c83251c8` |
| `LICENSE` | `8486a10c4393cee1c25392769ddd3b2d6c242d6ec7928e1414efff7dfb2f07ef` |
| `ref/dnsbl.list` | `a92ca482843310167309c82f05cb7e208d7decc7f8bb7eada0f96af42f1143ad` |
| `ref/iso3166.json` | `e1434e42786484b1841082a0a16cf27208691443dc6440d125ad81d49007ea42` |

## Local modifications

The imported `ip.sh` was renamed to `bin/ip-quality` and substantially modified.
Its provider adapters, labels, report sections and JSON assembly were later
split into `providers/` and `report/` modules that carry the same notice. One
parser now handles long options and getopts-style short clusters, and the
retired `-p` compatibility flag was removed. The upstream `bc` coordinate
formatter was replaced by exact integer arithmetic, so `bc` is no longer a
runtime dependency:

- Added an interactive single-address lookup using the standard IP-quality
  report. Visitor-only DB-IP and Ping0 requests
  are skipped for explicit targets instead of querying the caller's egress.
- Added the user-authorized selected-route to direct-IPv4 fallback for official
  IPQS and Cloudflare target lookups after pre-HTTP connectivity errors. The
  target remains unchanged, IPQS preserves credit preflight and verified DNS,
  and both terminal/JSON retain the original route failure. Egress discovery
  and visitor/self demos stay on the measured route; quota/auth/certificate and
  response errors do not retry. DB-IP daily-quota responses have an explicit
  status rather than a generic rate-limit label.
- Added same-route recovery from TLS handshake failures (curl exit 35, no HTTP
  request sent): an egress-discovery round that failed that way repeats after
  5 s, at most twice, and each source that failed that way is retried once on
  the same route and target after 5 s. Every plan discloses them; JSON
  `Query.TransportRetry` and the terminal list the retried sources and their
  outcome.
- The basic-information IP type (原生IP/广播IP, geo-consistent/discrepant) is
  shown only when both the country and the registered country are known.
  Upstream labelled an unknown registered country as broadcast, and its `[ == ]`
  test never ran under zsh, so the terminal line had been missing.
- Added same-route fallbacks for IP2Location and ipdata. The former reads the
  target-bound JSON example on IP2Location.com; ipdata now uses its official
  free geography API after the October 26 website redesign removed its public
  demo key. Added an owned free developer-key path on October 27, restoring the
  supplied risk flags independently of the relay; absent VPN data stays unknown.
  Without a key, the country remains visible, with missing risk identified separately
  from a failed query. A successful relay still supplies risk flags. Explicit false
  and zero survive, absent fields stay unknown, and JSON preserves both source
  and relay outcomes. Added owned-key AbuseIPDB APIv2 support and account-MCP
  maintenance, including ipdata saved-token HTTP identity and official API proof.
  No new paid plan, hard-coded demo key or browser dependency was
  introduced into the reporter.
- Integrated direct IPv4 IPQS HTTPS DNS resolution into the normal all-source
  flow, keeping existing IPv6/proxy routes and maintenance overrides. Added one
  same-route Scamalytics public-page fallback when its relay fails; heading,
  embedded target, score and labeled factors are validated without inventing
  absent values. Reports identify the public-demo source and preserve the
  relay failure in JSON. The user-facing command remains the full interactive
  runner; source/DNS diagnostics are maintained as agent reference controls.
- Added explicit reputation-source presets/lists, including a relay-free mode,
  while retaining failed selected providers and distinguishing unselected ones.
  Removed Check.Place from egress discovery. Added an opt-in, direct-only AliDNS
  DoH path for the official IPQS API without changing system DNS, credentials,
  certificate validation or the measurement route. Query metadata records source
  selection, target mode and effective IPQS DNS policy.
- Ported Bash 4+ constructs and DNSBL workers to system `/bin/zsh`; removed
  background spinners, Bash upgrades, dependency installers, and package-manager
  mutations. Added offline tests, fixtures, safety guidance, and disclosure.
- Added default no-network plans, the exact `--confirm-network-lookup` gate,
  explicit scopes, and DNSBL concurrency bounded to 1–50.
- Removed telemetry, counters, advertisements, sponsor downloads, remote menus,
  report uploads, command-line proxy secrets, and runtime reference downloads.
  Reference data is now vendored as regular local files.
- Made direct and leaf routes reputation-only by default; retained opt-in
  mail/DNSBL scopes and removed media/AI unlock probes and their JSON section. Removed
  the SMTP bind to the discovered public address so NAT hosts use the actual
  system-selected source address.
- Repaired explicit-target validation and limited it to reputation/DNSBL;
  skipped egress-only Ping0 for those targets. Added a reputation-only target
  menu route that clears proxy variables and starts no Mihomo.
- Replaced Ipregistry web-key scraping and its embedded fallback key with
  optional, fixture-tested official Ipregistry and IPQualityScore adapters.
  Their data-only credential loader validates private global assignments and
  overriding project-local raw keys, passing secrets to curl through stdin.
- Kept the named Check.Place IPQS relay for keyless runs, distinguished official
  and relay quota failures, and added an official usage preflight that skips
  reputation lookup when an empty balance is confirmed.
- Preserved independent HTTP status for every Check.Place source, distinguished
  its Cloudflare block page from ordinary HTTP 403, and labeled its basic data
  as a MaxMind-shaped relay response rather than a local official database.
- Added strict Ping0 `/geo`, RIPEstat Network Info, and Shodan InternetDB parsers
  for location, routing, and exposure context. Ping0 requires an exact returned
  IP match and a successful HTTP response, preserves transport/HTTP failure
  reasons and exposes no public risk score; Shodan retains hostname counts.
- Removed DB-IP's invented 0/50/100 scores and the paid Extended adapter.
  On 2026-09-24, compared historical upstream commit
  `b3ad433931db9882673e070f59edaf17d56e05ac` (v2025-03-13) with today's provider
  websites. The old DB-IP target demo returned quota errors; the current
  `/api/core/` visitor demo returned original threat labels. Its public guest
  token stays in memory, both requests preserve the route, and the returned
  IP must match the target. IPWHOIS's current `/demo` needs website request
  headers to return security booleans on the tested route. The explicit
  permanent free API contracts remain MCP context probes. Actual quota errors
  stay unavailable; no account or paid plan is required.
  DB-IP's numeric score remains null. Cloudflare appears in section 1, DB-IP in
  section 3 and IPWHOIS in section 4; all are absent from terminal section 5. Cloudflare's retired,
  now constant-zero Threat Score is explicitly excluded from clean-IP evidence;
  its current IP Intelligence threat categories remain identifiable. Section 1
  displays its query status, successful ASN country/type/organization observations
  and supplied threat categories alongside the separately attributed basic data.
- Replaced score bars with aligned per-provider type/score/factor matrices,
  provider-specific scales, ASCII missing-field markers, colored risk factors,
  and compact unavailable-source summaries. IPQS keeps a source/status row;
  Ping0, RIPEstat, and Shodan share one context section. Reports show the full
  IP and routed prefix. JSON preserves types and report files are created exclusively.
  Every attempted source remains in its applicable type/score/factor matrix
  after failure, with query-status rows and unknown values. HTTP transport
  failures preserve timeout/TLS/certificate distinctions; JSON includes every
  type source's status. Credential mode and response tier
  remain in JSON. Repeated provider prose below the matrices was removed.
- Removed locally synthesized risk bands, retaining only provider-supplied
  labels, and corrected IP2Location/IP2Proxy potential risk to a 0–99 scale.
- Bounded DNS attempts, added `Unknown` outcomes, retained every zone in JSON,
  and named marked/blacklisted zones in terminal output. Normalized
  `hostkarma.junkemailfilter.com[brl]` to `hostkarma.junkemailfilter.com` and
  removed duplicate DNSBL entries. Split four entries where upstream had glued
  two zones together (for example `dul.dnsbl.sorbs.netdul.ru`).
  Validate DNS response status and complete answer records, keeping SERVFAIL,
  REFUSED, malformed and truncated replies unknown even when `dig` exits 0.
- Added a system-Ruby runner that reads one cached remote subscription
  independently of the active Clash profile, extracts an exact inline leaf and
  concrete dependencies, and owns temporary loopback-only Mihomo startup,
  listener verification, and cleanup.
- Split runner, provider, and report responsibilities. Consolidated verified
  file snapshots, proxy-environment overrides, printable metadata validation,
  provider value normalization, and terminal text helpers under `common/`.
  Shared bounded text/integer and nullable-boolean jq predicates serve provider parsers,
  including Shodan's integer-port and control-text validation;
  IPQS-only connection-type classification lives back in its provider module.
  IPQS official account and lookup requests also retain curl/TLS/HTTP failures;
  an unsuccessful or malformed account preflight now stops before any lookup.
  Check.Place-specific in-memory request policy stops repeated relay requests
  after a known block/429, with unqueried sources explicitly marked as skipped.
  The route command now lives directly in `bin/ip-quality-route`; removed the
  shell forwarding entrypoint and report-output forwarding helper. Header and
  table width calculations share one character-based implementation. Generic
  table measurement, cell padding, rows and rules now live in common/terminal.zsh;
  type/score/factor matrices use independent column widths. Removed the runner's
  clock forwarding method and unused media/AI progress labels.
  Shared curl response-envelope decoding now serves six retrieval paths;
  credential-bearing URL/header configuration lives in `common/http_request.zsh`
  for the reporter adapters and the separate query-route policy, keeping secrets
  on curl's stdin and preserving the caller's request arguments and exit status;
  removed the pure curl forwarding function. IPinfo validates nested objects
  before jq field reads and both IPinfo/Ipregistry retain precise failures.
- Extracted the complete `network-manager/ip-quality/` history into standalone
  `ipquality` on 2026-08-23 and removed obsolete parent routing hooks.
- Validated the MaxMind-labeled relay schema before field reads and IPinfo
  fallback; rejected malformed English supplements without erasing valid primary
  data. Preserved literal JSON escapes across the remaining legacy adapters.
- Added optional Node account MCPs under `mcp/`: IPQS moved from mcps on
  2026-09-22; provider accounts owns free ipapi/Cloudflare setup and account-free
  public API/demo probes. They now directly reuse the sibling myutils libraries;
  private browser state, credentials and account receipts are excluded from Git.
  Routine account checks now use bounded HTTP with saved-state validation.
  Browser operations reuse myutils native hidden Chrome, with visible Chrome
  only for explicitly requested human recovery. IPQS hidden login and HTTP
  authentication passed on October 26. Normal checkbox preparation reuses
  myutils, and ipapi now shares the saved-credential login flow. Added provider-bound
  IPQS TOTP enrollment/challenge handling through shared TOTP primitives, private
  seed/recovery storage, one-attempt reservation and fixture/synthetic regressions.
  The formal server inventory and dated login proofs live in MCP.md.

## Deliberate exclusions

The upstream installer, advertisement/sponsor assets, example screenshots,
remote-reference fallback files, and unused IATA/ICAO dataset were not retained.

Most importantly, upstream `ref/cookies.txt` was removed immediately after
inspection because it mixed request templates with apparent historical account
cookies, sessions, identity data, and credentials. The Disney+ probe that
depended on that bundle was removed with it. None of that material is included
in this directory or intended for Git history.

## License continuity

`bin/ip-quality` and the reporter modules split from it are a modified version
of the upstream AGPL-3.0 program. The
upstream `LICENSE` is preserved verbatim. Redistribution or network-service use
of this version carries the AGPL-3.0 source-availability obligations.
