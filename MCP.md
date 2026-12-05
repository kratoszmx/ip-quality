# Account MCP servers

Two optional stdio MCP servers maintain the provider accounts and keys that the
reporter can use. The reporter itself needs neither server running and never
uses their browser sessions. Both are workspaces of `mcp/package.json`, sharing
one reviewed lockfile, the helpers in `mcp/common/` and the sibling
`/Users/zmx/Projects/myutils` packages
(see [COMMON_FUNCTIONS.md](COMMON_FUNCTIONS.md#account-mcp-shared-packages)).

| Server | Package guide | Start (from the project root) | Use it for |
| --- | --- | --- | --- |
| `codex-ipqs-mcp` | [mcp/ipqs/AGENTS.md](mcp/ipqs/AGENTS.md) | `npm --prefix mcp/ipqs run build`, then `npm --prefix mcp/ipqs start` | Official IPQS API usage/lookups, dashboard reads, saved login and private TOTP |
| `ipquality-provider-accounts` | [mcp/provider-accounts/AGENTS.md](mcp/provider-accounts/AGENTS.md) | `npm --prefix mcp/provider-accounts start` (no build) | ipapi/Cloudflare/AbuseIPDB/ipdata account maintenance; account-free DB-IP/IPWHOIS probes |

Offline checks are in [TESTING.md](TESTING.md); process and browser lifetime in
[SERVICES.md](SERVICES.md); private file formats in [CREDENTIALS.md](CREDENTIALS.md).
Account mutations (signup, key import, setting changes, 2FA enrollment) are
separate tools, each taking a literal confirmation argument (`confirm` for
IPQS, `confirmation` for provider accounts), so readiness and identity checks
cannot change an account.

Fresh dashboard reads follow [myutils's account-read contract](/Users/zmx/Projects/myutils/docs/ACCOUNT_BROWSER_READS.md).
Its GET-only policy covers reads; login, 2FA and confirmed writes are their own
tools. Private state belongs to its provider, and a cleanup warning is reported
separately from the authentication result.

## Normal site verification

Browser login and setup flows prepare a normal Cloudflare checkbox check with
myutils's native input on the same owned page before deciding readiness:
`mcp/common/verification.mjs` waits within an eight-second settling budget and
sends at most one activation. Completed verification fields do not establish
account authentication; the exact account still has to pass its own identity
check. A check that stays unresolved is returned as such, with the page kept.
The reporter's DB-IP fallback gets the same preparation from myutils's public
page path. A block page without a verification control (Check.Place) is a
different outcome, not a pending check.

## Choose a first call

Tool names are server-local; a client may add its own prefix. Readiness calls are
offline. Live MCP reads run when called; the reporter's
`--confirm-network-lookup` flag does not apply to MCP tools.

| Need | Tool | Arguments | Network / meaning |
| --- | --- | --- | --- |
| IPQS local readiness | `ipqs_status` | `{"probeBrowser":false}` | None; saved files are not proof of login or credits |
| ipapi/Cloudflare local readiness | `provider_account_status` | `{"provider":"ipapi"}` | None; use `cloudflare` for that account |
| AbuseIPDB local readiness | `abuseipdb_account_status` | `{}` | None; account/key presence only |
| ipdata local readiness | `ipdata_account_status` | `{}` | None; account/key presence only |
| IPQS account/API acceptance | `ipqs_account_usage` | `{}` | One live account read; no lookup credit |
| ipapi session identity | `provider_account_read` | `{"provider":"ipapi","mode":"http"}` | Live HTTP with the shared profile's cookies, no page; inspect `authenticated` and `state` |
| Cloudflare identity and 2FA state | `cloudflare_account_check` | `{}` | Live HTTP, no page or Intel lookup |
| AbuseIPDB identity and privacy settings | `abuseipdb_account_check` | `{}` | Live HTTP; exact saved account, email-verification and public-profile booleans |
| AbuseIPDB free API proof | `abuseipdb_verify_free_api` | `{"confirmation":"VERIFY_FREE_API"}` | One official `1.1.1.1` CHECK; no browser or abuse report |
| ipdata session identity | `ipdata_account_check` | `{}` | One read-only Cognito GetUser HTTP POST with the dashboard token from the shared profile; exact saved email and reporter-key comparison, no page or IP lookup |
| ipdata free API proof | `ipdata_verify_free_api` | `{"confirmation":"VERIFY_FREE_API"}` | One official `1.1.1.1` query; returns only supplied risk flags, no browser |
| DB-IP free geography probe | `public_provider_verify_free_api` | `{"provider":"dbip","surface":"free_api","confirmation":"VERIFY_FREE_API"}` | One live `1.1.1.1` lookup; context, not a risk verdict |

For website risk observations choose `surface: "public_demo"`: IPWHOIS tests
`1.1.1.1`, while DB-IP reads a page and the requesting egress. Field availability
and quotas differ from `free_api`; see [providers/dbip.md](providers/dbip.md).

## Access methods

Every login of both MCPs lives only in the shared Chrome profile, the text
browser's saved profile, and is used only through the one dedicated Chrome on it
(CDP 19551). The owner moved every login there on 2026-11-21 so that one profile,
maintained by the text browser, holds all sessions. HTTP reads carry that
profile's cookies for the request (`readSharedChromeCookies`) and write back the
cookies the site changed (`writeSharedChromeCookies`), through
`mcp/common/shared-cookies.mjs`; they reuse an earlier login rather than log in
again. Playwright's `request.newContext` is an HTTP client and opens no page.
Browser operations are hidden tabs of that Chrome
(`mcp/common/shared-chrome.mjs`, on myutils `withDedicatedChrome` and
`sharedChromeRuntime`), with no OS window; the packages never launch Chrome on
a profile of their own. Ordinary `headless` Chrome is a different mode: IPQS
answered it with HTTP 403 (2026-11-05), which is why the hidden tabs run in
normal Chrome. The HTTP text reader uses myutils's bounded transport and static
parsing and does not fall back to a browser. A Chrome that cannot start outside
the owner's GUI session is reported as browser unavailable, never as logged out.

| Platform | Routine access | Fresh login or recovery | 2FA |
| --- | --- | --- | --- |
| IPQS | API, auth and default dashboard text over HTTP with the shared profile's cookies; explicit controls in a hidden tab | Saved credentials + reviewed TOTP in a hidden tab of the shared Chrome | TOTP enabled |
| ipapi.is | Keyed HTTP risk API; HTTP dashboard with the shared profile's cookies | HTTP identity first; an expired session uses the normal `/app/` Sign In form in a hidden tab, with checkbox preparation; the server response decides whether recovery succeeded | No enrollment entry in the dashboard |
| Cloudflare | HTTP identity read with the shared profile's cookies; Intel token over HTTP | Saved credentials in a hidden tab; its password flow can require human verification, which the Intel API does not need | TOTP enabled, recovery codes saved |
| AbuseIPDB | HTTP account read with the shared profile's cookies; APIv2 key over HTTP | Saved credentials in a hidden tab, then HTTP identity | No enrollment entry offered |
| ipdata | HTTP GetUser with the dashboard's Cognito token from the shared profile's localStorage; owned free developer key over HTTP | No password submission or token refresh; opening the dashboard once in the shared Chrome lets its own web app sign in or refresh the token | No enrollment control on the Profile page; GetUser reports no enrolled factor |
| Ipregistry | API key in the reporter only | No account MCP | Not audited |
| DB-IP | Account-free HTTP free API and visitor demo; reporter daily-limit fallback reads the exact public IP page in fresh hidden Chrome via myutils/web-text | None; no account state | Not applicable |
| IPWHOIS | Account-free HTTP free API and website demo | None | Not applicable |
| IPinfo, Scamalytics, IP2Location, Check.Place, Ping0, RIPEstat, Shodan | Public HTTP pages/demos/relays used by the reporter | None | Not applicable |

A failed HTTP identity read returns its failure; it does not open a browser,
submit credentials, retry or count a saved file as success, so a reader sees
the actual session state. `PROVIDER_ACCOUNTS_PROXY=DIRECT` is refused with a
fixed error: the owner wants these sessions on the system proxy only. The shared
Chrome always uses web-text's `SYSTEM_PROXY_SERVER`, and with no proxy
configured HTTP reads use it too, so one session keeps one exit.
`PROVIDER_ACCOUNTS_PROXY` and `IPQS_PROXY_SERVER` select a different route for
HTTP/API reads only. Browser tools open no window by default; `visible=true`
opens a window of the same Chrome for the owner, and no failure switches to a
window by itself. Cookies of an unfinished login (terms, verification) are the
profile's own and do not establish authentication.

## Saved-login protection

Launching a saved native Chrome profile outside macOS's GUI login session can
discard its encrypted cookies when the login keychain is unavailable (found in
the 2026-11-10 Steam investigation). The shared Chrome therefore starts only in
the GUI (Aqua) session: myutils refuses the launch elsewhere with
`CHROME_KEYCHAIN_SESSION_UNAVAILABLE`, which these MCPs report as
`browser_unavailable`/`unavailable`, not as a logout. Every launch goes through
myutils for that reason: a Chrome or Playwright persistent context started on
the shared profile by other means skips the guard and can lose the same cookies.
The former per-MCP profiles and session files stay on disk as rollback data;
nothing reads them. Process details:
[SERVICES.md](SERVICES.md#account-mcp-start-and-stop).

DB-IP has no account here: no credentials, owned key or saved login. Reading its
public offers or pages is not account authentication.

## Lessons from setup and recovery

- Clearing proxy environment variables leaves Chrome on the macOS system proxy;
  only the route options above change the HTTP route.
- A loaded login page is not a successful login. Cloudflare's hidden login page
  loaded, but the submitted flow asked for a challenge; the tools report that
  state instead of retrying credentials.
- One failed HTTP snapshot does not prove a site rejects HTTP reads: after a
  fresh IPQS login, the saved state passed an independent HTTP dashboard check.
- ipapi suspended its first account for `bot_login` (automated browser sign-in).
  The API 403 was neither a stale key nor pending terms; neither a visible
  password login nor a new key helped, and only a replacement account restored
  keyed risk data. Saved-credential login now uses the site's normal form with
  checkbox preparation in a normal hidden tab.
- A signup that rejects automated browsers (`automated_browser_blocked`) can be
  completed by the owner in ordinary non-CDP Chrome. Proving the new key on
  direct and proxy routes before promoting it kept a half-working account out
  of the reporter.
- Signups through proxy routes were rejected: ipapi succeeded only on DIRECT,
  and AbuseIPDB's signup needed a headed profile.
- Cloudflare's login widget submits a complete six-digit code by itself; check
  navigation and identity before clicking a Verify button that may be gone.
- AbuseIPDB's new account defaulted public profile and domain visibility to on;
  both were turned off and read back, and `abuseipdb_account_check` reports them.
- ipdata's keyless geography API and its $0 developer account differ: only the
  account key returns risk flags. A missing VPN field stays unknown; no value is
  inferred from other flags.
- The order that worked: prove the API is useful before enrolling 2FA, save
  seeds and recovery codes before activation, and write a one-submit receipt
  first, so a timeout leaves a record instead of a duplicate signup, token or
  enrollment.

## Last live check per account

Dated observations, not availability guarantees. Private receipts stay under
`secrets/accounts/` and dated `reports/` directories; earlier checks are in Git
history.

| Account | Plan and setup | Last live check |
| --- | --- | --- |
| IPQS | Existing account; TOTP enrolled 2026-09-24 | 2026-11-21: saved password + TOTP (now a `type=text` field) reached the dashboard, which asks to accept updated Terms/Privacy; the account API passed |
| ipapi.is | Free, 1,000 queries/day; replacement account since 2026-10-28 | 2026-11-21: saved-credential login in a hidden tab, then HTTP identity passed with the new `#email-tf`/`#api-key` fields |
| Cloudflare | Free; account-scoped, non-expiring Intel Read token (2026-09-22); TOTP and recovery codes (2026-09-24) | 2026-11-21: login ended at `/login` and `/api/v4/user` returned 403, so the dashboard session needs recovery; the Intel token last passed on 2026-10-26 |
| AbuseIPDB | Free, one owned APIv2 key (2026-10-11); public profile and domain visibility off | 2026-11-21: saved-credential login in a hidden tab, then HTTP identity passed |
| ipdata | Free developer tier, 1,500 queries/day with risk flags (2026-10-27) | 2026-11-21: dashboard session moved into the shared profile and refreshed by its web app; GetUser passed (free plan, key matches) |
| DB-IP | No account | 2026-11-19: `https://db-ip.com/1.1.1.1` first returned 403; a fresh hidden read then returned 200, the matching record and a LOW label after one verification activation, with cleanup confirmed |

## Routine verification and recovery

- IPQS: `npm --prefix mcp/ipqs run probe:sanitized` performs one non-lookup
  account read; `npm --prefix mcp/ipqs run auth:check` checks the shared
  profile's session over HTTP without a page. `ipqs_login_with_saved_credentials`
  (`confirm=USE_SAVED_IPQS_CREDENTIALS`) reuses a live session or logs in once
  with the saved bundle and completes one reviewed TOTP challenge;
  `ipqs_complete_totp` (`confirm=USE_SAVED_IPQS_TOTP`) handles a pending one.
- Provider accounts: `provider_account_login` with
  `confirmation=USE_SAVED_ACCOUNT_CREDENTIALS` checks HTTP identity first, then
  uses the official ipapi/Cloudflare/AbuseIPDB login form in a hidden tab of the
  shared Chrome when a new session is needed. An authenticated account response
  is reused with its actual service status, including suspension. Updated
  terms, human verification, rejected credentials and unconfirmed outcomes are
  distinct states. `provider_account_open` opens one allowlisted page in a kept
  hidden tab, `provider_account_read` with `mode=browser` reads the dashboard in
  a tab of its own, and `provider_account_close_browsers` releases the kept tab.
  See [session recovery](mcp/provider-accounts/AGENTS.md#session-recovery).
- Enrollment: `ipqs_enable_totp` (`confirm=ENABLE_IPQS_TOTP`) verifies usable
  credits, binds issuer/account from the textual QR URL, saves seed and recovery
  data, then reserves and submits once. `cloudflare_enable_totp` needs a
  successful Intel API proof for the same account and key from the last 30
  minutes.
- ipdata: `ipdata_account_check` reads the dashboard's access token from the
  shared profile with no refresh or login retry. `login_required` can mean that
  short-lived token expired; it does not mean the API key is invalid, which
  `ipdata_verify_free_api` checks independently. Opening
  https://dashboard.ipdata.co once in the shared Chrome lets its web app refresh
  or sign in; then repeat the check. The account and key still exist.

Every one-time submission (signup, Intel token, 2FA enrollment) first writes a
private receipt with `mcp/common/receipts.mjs`. While that receipt exists the
tool refuses another submission (IPQS: "inspect its result before repeating"),
so a timeout or restart leaves a record instead of a duplicate. The offline
suites and these documents use no live account.
