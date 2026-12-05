# Provider accounts MCP

Maintains the free ipapi.is, Cloudflare, AbuseIPDB and ipdata accounts behind
the IPQuality reporter's keys, and probes the account-free DB-IP and ipwho.is
APIs. Every login of these accounts lives only in the shared Chrome profile, the
text browser's saved profile, and is used only through the one dedicated Chrome
on it; this package keeps no profile, cookie or session file. It reuses myutils'
web-text, browser-session, http-read, secret-file, totp, redaction and
mcp-server packages directly and the helpers in `../common/`; provider state,
selectors, quotas and API contracts stay here.

## Start here

Use Node 24.5+ (for the native HTTPS proxy agent) and installed Chrome for
browser tools. The sibling `myutils` dependencies must be present; restoration
and test coverage are in [../../TESTING.md](../../TESTING.md). From the project
root:

```text
npm --prefix mcp/provider-accounts test
npm --prefix mcp/provider-accounts start
```

No build step is needed. `start` runs a stdio MCP server for a client, not an
interactive CLI. The network-free `provider_account_status` tool is the first
call; opening pages or verifying APIs makes live requests. Browser retention and
shutdown are in [../../SERVICES.md](../../SERVICES.md); the access model,
lessons and the last live check per account are in [../../MCP.md](../../MCP.md).

## Tools

| Tool | Effect |
| --- | --- |
| provider_account_status | Local credential and submission metadata; no network |
| provider_account_open | A kept hidden tab of the shared Chrome; `visible=true` opens a window of that Chrome |
| provider_account_login | USE_SAVED_ACCOUNT_CREDENTIALS: HTTP identity with the shared profile's cookies first; ipapi/Cloudflare/AbuseIPDB use their official login form in a kept hidden tab when a new session is needed, with normal checkbox preparation |
| provider_account_close_browsers | Release this MCP's kept tab and attachment to the shared Chrome; logins stay in the shared profile |
| provider_account_read | Default `mode=http`: bounded exact-account identity read with the shared profile's cookies and no page. `mode=browser`: dashboard text/controls in a hidden tab of its own |
| provider_account_create_free | One free signup after CREATE_FREE_ACCOUNT, on the signup page the previous `provider_account_open` kept |
| ipapi_import_free_key | Import a labelled key after one full-response free lookup and IMPORT_FREE_API_KEY |
| public_provider_verify_free_api | VERIFY_FREE_API. `surface=free_api` checks DB-IP/ipwho.is context for 1.1.1.1; `public_demo` checks IPWHOIS security for 1.1.1.1 or DB-IP's requesting egress via its page and one visitor lookup. No account or browser |
| cloudflare_account_check | Current server identity, email and 2FA state; no Intel credit |
| cloudflare_prepare_intel_token | Prepare an account-scoped Intel Read token and validate the dashboard's JSON review |
| cloudflare_create_intel_token | Revalidate and submit that exact policy once after CREATE_INTEL_READ_TOKEN; save its value privately |
| cloudflare_verify_free_api | One 1.1.1.1 lookup after VERIFY_FREE_API; records useful data, not merely a 200 status |
| cloudflare_enable_totp | ENABLE_TOTP needs successful API evidence within 30 minutes for the same account and key; saves the textual seed before one code/password submission |
| cloudflare_save_recovery_codes | SAVE_RECOVERY_CODES stores the initial eight numeric recovery codes privately and acknowledges the saved set |
| abuseipdb_account_status | Local private account/key presence only; no network or claim of current quota |
| abuseipdb_account_check | Bounded HTTP read of the exact saved account; authentication, email-verification and public-profile/domain-visibility booleans |
| abuseipdb_verify_free_api | VERIFY_FREE_API makes one official APIv2 CHECK for 1.1.1.1 with the reporter's private key; no browser |
| abuseipdb_account_open | Signup/login page in a kept hidden tab, or a window with `visible=true`; no form submission |
| ipdata_account_status | Local private account/key readiness only; no live authentication claim |
| ipdata_account_check | One read-only Cognito GetUser HTTP POST with the dashboard's access token from the shared profile's localStorage; exact email/key binding, no page, password login, refresh or IP query |
| ipdata_verify_free_api | VERIFY_FREE_API makes one official 1.1.1.1 query with the reporter key; only supplied risk flags return, and a missing VPN flag stays unknown |

No tool submits abuse reports, changes billing or plans, sends email, takes an
arbitrary selector or regenerates recovery codes. Results never include
credentials, codes, seeds, cookies, account IDs or verification URL tokens.

## Account reads

Routine identity reads (`http-account.mjs`) make one bounded GET with the
shared profile's cookies for the request URL (`../common/shared-cookies.mjs`),
without a page; cookies the response sets or removes go back to the profile.
Cloudflare reads `/api/v4/user`, ipapi `/app/home` and AbuseIPDB `/account`.
Each binds the saved identity and rejects login or error bodies, redirects and
retries. A failed check returns its failure and opens no browser; a shared
Chrome that cannot start (outside the owner's GUI session) is
`browser_unavailable`, not a logout. Cloudflare Intel lookups use native
bounded HTTP with the saved token and no Chrome.

- **ipapi.** The dashboard is `/app/home`. Its logout is an icon, so the check
  uses the exact saved email, one visible labelled key and the same-origin
  logout link rather than "Sign out" text. Since November 2026 those fields are
  the unnamed `#email-tf` and readonly `#api-key` (formerly `name=email` and
  `name=key`); both forms are accepted. The account page has no 2FA entry, so
  the security surface stops locally instead of guessing a settings path. An
  activation notice stays pending email verification even beside a password
  form, and only active body text establishes a suspension (`bot_login` or
  `account_suspended`, with `apiUsable:false`).
- **AbuseIPDB.** The identity parser scopes the email to the account-basics
  form and requires the logout action, so an unrelated feedback email or
  password-change fields count neither as another account nor as a login page.
  Privacy checkboxes come from the same form. APIv2 observations bind the
  public test target and project only score and country.
- **ipdata.** `ipdata.mjs` makes one fixed read-only Cognito GetUser POST and
  the official API lookup. The parser binds the saved email, compares the
  reporter key and projects only verification, plan and MFA booleans. Bodies are
  accepted up to 65536 bytes (Playwright buffers transport bytes before that
  check). It runs no password login, refresh-token exchange or lookup retry.

## Public API probes

`public-api.mjs` keeps separate permanent free-API and public-demo contracts.
Its HTTP reader rejects redirects, bounds time and bytes and never retries. Only
the demo surface can supply a DB-IP threat label or IPWHOIS proxy/VPN/Tor/hosting
booleans. Values are target-bound, source-projected and nullable, and no
numeric risk score is invented. `observation` holds the validated data;
`riskLabelAvailable`/`riskFactorsAvailable` say what was actually supplied, so a
useful geography observation without demo security stays distinguishable.
HTTP 200 quota-error bodies return `usable:false`, with `status:rate_limited`,
or `daily_quota_exhausted` for DB-IP's explicit daily-limit response. Demo
quotas are unspecified and separate from the free geography allowances in
[../../PROVIDERS.md](../../PROVIDERS.md). Both demos send the websites' request
headers. DB-IP's guest token and URLs are never returned or saved, and a page
failure stops before the lookup without retries or route switches.

| Surface | Requests and observation |
| --- | --- |
| Either provider's `free_api` | One lookup for `1.1.1.1`; geography/network context |
| IPWHOIS `public_demo` | One lookup for `1.1.1.1` with website headers; supplied security booleans |
| DB-IP `public_demo` | One page, then one visitor lookup with an in-memory guest token; `request_egress`, with an optional threat label |

## Reporter public-page recovery

`dbip-page.mjs` is also called by the reporter after an explicit DB-IP
visitor-demo daily limit, and imported by the offline tests. It is a public-page
projection, not another MCP server or account login: it uses
`@myutils/web-text/browser-text` with a fresh hidden Chrome profile (CDP 19607,
lease 19606), a 30-second read, target binding and verified cleanup. It follows
the reporter's HTTPS proxy environment, not this MCP's account route. Only
`--confirm-network-lookup` plus a single stdin `{ip: ...}` request enables the
CLI read. It saves no cookies, visitor keys or page cache. Dependencies come
from the shared reviewed workspace lockfile; nothing installs at runtime.

## Session recovery

A login, its verification and the site's own cookie refreshes all land in the
shared profile, so there is no state file to refresh. When an HTTP check
reports `login_required`, `provider_account_login` (ipapi, Cloudflare,
AbuseIPDB) logs in again and the HTTP check is repeated. A remaining check
stays on the kept hidden tab; `provider_account_open(visible=true)` gives the
owner a window of the same Chrome, and `provider_account_read` with
`mode=browser` reads the dashboard in a tab of its own. Cloudflare's
`identityOnPage(page)` checks the kept tab's `/api/v4/user` for the expected
identity before token or 2FA steps. ipdata has no login tool: when its access
token has expired, opening https://dashboard.ipdata.co once in the shared Chrome
lets its own web app sign in or refresh, and `ipdata_account_check` then reads
again. The account and key still exist, so an expired token needs no new
signup or key.

## Signup, keys and 2FA

- **Signup.** `provider_account_create_free` works on the reviewed signup page
  that `provider_account_open` kept. It saves a random password before
  submitting, uses the private registration email
  (`../../secrets/accounts/registration-email`) and, for ipapi, a confirmed
  country (Hong Kong or China); it fills no other personal field. ipapi's free
  offer text must be on the page. A page that reports human verification or an
  automated browser (`automated_browser_blocked`) is returned as that state, and
  the wait after submission recognizes the refusal at once and never resubmits.
- **One submission each.** Signup, Intel-token creation and 2FA enrollment
  write a private receipt (`../common/receipts.mjs`) before submitting. While
  the receipt exists the tool refuses to submit again, so a timeout or restart
  leaves a record instead of a duplicate. A new attempt, for example on another
  route after a proxy-route rejection, starts by checking whether the earlier
  one created an account, then moves its receipt aside and keeps it as the
  record.
- **Keys.** `ipapi_import_free_key` writes `secrets/ipapi` only after one
  full-response lookup with the single visible labelled key succeeds; an HTTP
  200 signup response is not enough. Cloudflare's Intel token is saved from the
  creation response and refused when a local token already exists. No tool
  replaces an existing different key. Candidate credentials of an unproven
  account stay apart from the active account until its key passes a full-risk
  lookup, which is how the 2026-10-28 ipapi replacement was promoted.
- **2FA after a useful API.** `cloudflare_enable_totp` refuses to enroll
  without a successful API proof for the same account and key within 30
  minutes; a missing key, unavailable API or changed account stops first. A
  2FA-protected account whose API turns out useless only adds recovery work.
  Existing factors and different saved seeds or keys are kept. Missing threat
  data stays unknown even when the context API is useful.
- **After signup.** AbuseIPDB's registration defaulted public profile and
  domain visibility to on; `abuseipdb_account_check` reports both so they can
  be turned off and read back.

Normal checkbox verification is prepared on the owned page through
`../common/verification.mjs` (an eight-second settling budget, at most one
native activation) before login or signup readiness is classified. A remaining
check can be inspected with myutils verification tools; completion is followed
by the original account identity check.

## Private files and lifetime

The path and format index is [../../CREDENTIALS.md](../../CREDENTIALS.md).
Passwords, submission receipts, API proof, TOTP URI and recovery codes live in
private `../../secrets/accounts/<provider>/` directories; raw API keys use the
reporter's flat `secrets/ipapi`, `secrets/cloudflare_token`, `secrets/abuseipdb`
and `secrets/ipdata` paths. ipdata's Cognito session is the dashboard's own
localStorage (`CognitoIdentityServiceProvider.<client>.*`) of
https://dashboard.ipdata.co in the shared profile. Account page captures and
receipts go under the ignored `secrets/` and `reports/` directories.

Pages are tabs of the dedicated Chrome on the shared profile (CDP 19551), on the
system proxy; it starts hidden when none runs (GUI session only) and closes
after 30 idle minutes. A call that opens a provider page keeps its tab for the
flow's next call (`page: 'current'`, the same provider only);
`provider_account_close_browsers` and server shutdown release it. Each provider
flow holds a loopback operation lease (19603 ipapi, 19604 Cloudflare, 19605
AbuseIPDB), so one operation per provider runs at a time, also across server
processes. The former
`.state/{provider}` profiles, `.state/{provider}-http.json`, pending-login files
and `.state/sessions/` stay on disk as rollback data; no code reads them.
`PROVIDER_ACCOUNTS_PROXY` chooses a credential-free HTTP proxy for this
package's HTTP and API reads only; `DIRECT` is refused, and without it reads use
the system proxy the shared Chrome uses, so a session and its reads share one
exit. No live Clash setting changes.

## Module map

| Module | Owns |
| --- | --- |
| `server.mjs` | Tool schemas and confirmations |
| `accounts.mjs` | `withSession(provider, operation, {foreground, page})`: a shared-Chrome tab (`../common/shared-chrome.mjs::withSharedChromeTab`) under the provider's lease (`retain` keeps it for the flow, `current` continues on the same provider's kept tab, `own` reads in a tab of its own, `foreground` opens a window); status, open, browser read, signup and ipapi key import; `refusedPage(response, verification)` classifies an unexplained 4xx/5xx or pending check for open and login; `privateAccount` validates saved identities |
| `policy.mjs` | Provider origins and paths, page classification and key validation, plus what every provider module shares: `secretPath` under the reporter's `secrets/`, `API_KEY_POLICY`, `withAccountAgent` (native HTTPS over `accountNetworkOptions`' proxy), `jsonBody` and `httpFailure` |
| `login.mjs` | Reviewed POST login forms and distinct credential/terms/verification outcomes for ipapi, Cloudflare and AbuseIPDB |
| `signup.mjs` | The reviewed signup form and its single submission |
| `http-account.mjs` | `identityRequest(provider)` (the one bounded identity read that `readHttpAccount`, through `readWithSharedCookies`, and the post-login check share), `httpAccountIdentity(provider, status, contentType, body, expectedEmail)` (pure; booleans and status, no email or body) and `readHttpAccount(provider, expectedEmail, dependencies)` (one read; tests inject cookie, context and response functions) |
| `cloudflare.mjs`, `cloudflare-policy.mjs`, `cloudflare-totp.mjs` | Fixed account paths and server identity (the TOTP module reuses both), Intel token policy and API-before-MFA decisions (the policy file is fixture-testable), TOTP enrollment and recovery codes |
| `abuseipdb.mjs` | Account identity, privacy booleans and APIv2 observation validation (not a generic reputation schema) |
| `ipdata.mjs` | GetUser identity and the risk-flag projection |
| `public-api.mjs` | `verifyPublicProvider(provider, confirmation, request, surface)` (`request` injects the offline transport) and `publicProviderObservation(provider, body, expected, surface)` (a validated projection or `null`; DB-IP's egress IP is validated by the caller, other lookups must match `1.1.1.1`) |
| `dbip-page.mjs` | The reporter's DB-IP public-page read |

One-submit receipts go through `../common/receipts.mjs::reserveAttempt`. MCP
action entrypoints return metadata only; secrets stay inside their
private-file and HTTP/form calls. IPQS enrollment and challenge policy stays in
`../ipqs/src/totp.ts`.
