# IPQS MCP

Private local MCP for IPQualityScore dashboard access, low-risk account
preference management, API-key import from the logged-in dashboard, and
secret-backed read-only official API calls.

## Start here

This optional package needs Node 22+ (the shared `mcp/` workspace runs on
24.5+), the dependencies restored in `mcp/` and the sibling `myutils` packages.
Browser tools also need installed Chrome. From the project root:

```text
npm --prefix mcp/ipqs run check
npm --prefix mcp/ipqs start
```

`check` builds TypeScript, runs the offline tests and the static doctor. `start`
runs the built stdio server for an MCP client, not an interactive CLI; stop it
through its client or Ctrl-C. For build-only setup use
`npm --prefix mcp/ipqs run build`. See [../../MCP.md](../../MCP.md) for the
access model and dated account evidence, [../../TESTING.md](../../TESTING.md)
for dependency restoration and every test command,
[../../SERVICES.md](../../SERVICES.md) for browser lifetime, and the
[TLS support thread](SUPPORT-TLS-20261010.md). The commands below use this
package as the working directory.

## Authentication check

The IPQS login lives only in the shared Chrome profile, the text browser's saved
profile (`~/.local/state/myutils/text-browser-kernel/chrome-profile` or
`chromeProfileDir` of its `saved-profile.json`), and is used only through the
one dedicated Chrome on it. `npm run auth:check` verifies that session with one
bounded HTTP dashboard read using the profile's IPQS cookies and exits nonzero
without positive proof; it opens no page. API status is
`npm run probe:sanitized`. A 200 login or TOTP page counts as unauthenticated.
A Chrome that cannot start (outside the owner's GUI session) is `unavailable`,
never a logout. HTTP reads use `IPQS_PROXY_SERVER`, `HTTPS_PROXY` or
`HTTP_PROXY`, else the system proxy (`127.0.0.1:7897`) that the shared Chrome
uses, so the session and its reads leave through one exit. No failure opens a
window by itself.

## Access strategy

1. Account usage and reputation lookups use the official API directly, without
   Chrome; API credential readiness is independent of the dashboard login.
2. Dashboard actions and saved login run in hidden tabs of the shared Chrome
   (`../common/shared-chrome.mjs::withSharedChromeTab`, over myutils
   `withDedicatedChrome` with `sharedChromeRuntime`); the package never launches Chrome on a
   profile of its own, and one browser operation runs at a time. A call that
   opens the login or a dashboard keeps its tab for the next call;
   `ipqs_close_browser` releases it.
3. Dashboard text comes from one HTTP GET carrying the shared profile's IPQS
   cookies (`../common/shared-cookies.mjs`) and static HTML extraction through
   myutils's transport, form parsing and text projection. Cookies the response
   sets or removes go back to the profile. A hidden tab's rendered DOM is used
   only when control metadata or dynamic content is needed; a failed HTTP read
   starts no browser or login.
4. An API key visible in the dashboard is written directly to the ignored
   secret file; the key never comes back to the caller.
5. Fraud-intelligence lookups authenticate with the official header; the
   account-usage endpoint uses the documented path-auth form.

The package keeps no profile, cookie or session file. The former
`.state/chrome-profile/` (with its `http-session.json`) stays on disk as
rollback data; no code reads it. Tool results never contain credentials, and
the saved bundle is read only when the shared profile is not already
authenticated. Normal checkbox verification uses myutils native input on the
same tab before login readiness is classified; a check that remains, or an
email/passkey step, is returned as its own state. `visible=true` or the manual
login script opens a window of the same Chrome; nothing switches to a window
automatically.

## Directory map

- `src/server.ts`: MCP stdio entrypoint, tool schemas and `SERVER_INSTRUCTIONS`,
  which `@myutils/mcp-server` copies into every tool description (myutils'
  registry check reads the constant here).
- `src/browser.ts`: shared-Chrome tabs, the one-at-a-time browser queue,
  authentication evidence, redacted dashboard reads, API-key import and
  two-stage setting changes.
- `src/dashboard-text.ts`: redacted, bounded static HTML text with hidden/inert
  content and form values excluded; no browser or script execution.
- `src/http-auth.ts`: HTTP authentication and dashboard text with the shared
  profile's IPQS cookies; one GET, no redirects or retries, 15-second timeout
  and 1 MiB body limit (the transport buffers before checking the limit). A
  200 login or TOTP page never authenticates.
- `src/auth.ts`: exact IPQS login-form recognition, authenticated-page
  classification and the one-submit credential policy.
- `src/totp.ts`: issuer/account-bound textual enrollment, private emergency
  recovery and the one-submit authenticator challenge, with the shared TOTP
  library's legacy-80-bit option that this issuer needs.
- `src/api.ts`: bounded read-only IPQS JSON API client.
- `src/account-probe.ts`: fixed-outcome, secret-free account/API probe over the
  non-lookup account endpoint.
- `src/account-policy.ts`: IPQS HTTP, authentication and quota interpretation
  for the probe and API-key validation.
- `src/config.ts`: IPQS URLs, timeouts, the HTTP proxy, credential discovery
  and `importCommon(name)`, which loads `../common/*.mjs` from the package root
  for both `src/` and `dist/`.
- `src/credentials.ts`: discovery and validation of the fixed owner-only
  two-line email/password bundle.
- `src/frontend-policy.ts`: exact-match control, safe-submit,
  blocked-sensitive-field and API-key candidate policy.
- `src/redaction.ts`: IPQS bounds and error wording on top of
  `@myutils/redaction`, which owns the redaction rules.
- `scripts/login.ts`: interactive login in a window of the shared Chrome and
  current-session verification.
- `scripts/login-saved.ts`: the saved-credential login from a terminal.
- `scripts/http-auth-probe.ts`: `auth:check`.
- `scripts/doctor.ts`: offline readiness and secret metadata summary.
- `scripts/probe.ts`: noninteractive sanitized account probe; no Chrome and no
  reputation lookup.
- `scripts/test-browser-text.ts`: the manual Chrome fixture for dashboard text.
- `tests/`: offline policy, API transport, secret hygiene, shared-Chrome and
  MCP stdio contracts.
- `.state/`: ignored; the former dedicated profile, kept as rollback data.
- `../../secrets/ipqs`: ignored owner-only default API key file.
- `~/codexworkspace/secrets/infrastructure/network/ipqs/`: fixed owner-only
  directory holding exactly one two-line email/password bundle.

## MCP tools

- `ipqs_status`: sanitized package, shared-profile and API credential
  readiness; `probeBrowser=true` adds the HTTP authentication check.
- `ipqs_open_login`: open the login in a kept hidden tab; `visible=true` opens a
  window for human interaction.
- `ipqs_finish_login`: verify the shared profile's authenticated dashboard and
  optionally keep the tab.
- `ipqs_login_with_saved_credentials`: reuse the shared profile's session, or
  with `confirm=USE_SAVED_IPQS_CREDENTIALS` read the bundle and submit the
  reviewed login form at most once.
- `ipqs_enable_totp`: with `ENABLE_IPQS_TOTP`, prove usable API credits, save
  the bound seed and emergency code privately, then reserve and submit one
  enrollment. Existing factors and attempts are kept.
- `ipqs_complete_totp`: with `USE_SAVED_IPQS_TOTP`, submit one reviewed
  challenge from the private seed; no code is returned.
- `ipqs_open_dashboard`: keep a hidden tab on the dashboard home, settings or
  API-key page.
- `ipqs_read_dashboard`: default `mode=text` returns redacted HTML text from
  one HTTP GET with the shared profile's cookies; `mode=controls` uses a hidden
  tab for rendered text, value-free controls and buttons. Both accept only the
  three named pages and neither logs in.
- `ipqs_import_api_key`: reveal when needed, select one visible API key and
  write it to the private secret file; returns metadata and a fingerprint.
- `ipqs_prepare_setting_change`: exact-match a low-risk setting field and safe
  submit button, then create a short-lived in-memory change id without editing
  the page.
- `ipqs_apply_setting_change`: revalidate and apply one prepared setting after
  literal confirmation; returns sanitized success evidence.
- `ipqs_account_usage`: current credits and usage from the official account API.
- `ipqs_lookup`: one explicit IP, email, phone or URL reputation lookup.
- `ipqs_close_browser`: release this server's kept tab and attachment
  (`releaseDedicatedChromePages`); the Chrome and the login stay. A confirmed
  release returns `{released:true}`; a failed or timed-out cleanup returns
  `released:false` with the fixed cleanup-uncertainty marker.

## Dashboard behavior

- Saved login and dashboard work use hidden tabs. For human recovery,
  `ipqs_open_login(visible=true)` opens a window, then `ipqs_finish_login`
  checks the result.
- `ipqs_login_with_saved_credentials` keeps its tab by default so a remaining
  check can continue there. A live session means the bundle is never read, and
  a failed submission is not retried.
- The dashboard home is `/user/dashboard`. API-key reads wait for the page's
  asynchronous metrics and rows to settle; key-like text is only a candidate
  until the non-lookup account endpoint accepts it.
- `ipqs_read_dashboard` with `mode=controls` shows exact names, labels, types,
  select option labels and safe buttons, never control values, which is what a
  setting change needs.
- Default text reads use HTTP and static parsing; `mode=controls` opens and
  closes a hidden tab of its own. The HTTP projection strips scripts, hidden
  and form values and inline-hidden nodes, but cannot know external-CSS
  visibility. The Svelte dashboard renders its content with JavaScript, so its
  HTTP text is nearly empty; page content comes from the usage API or
  `mode=controls`.
- Setting changes are two-stage, expire after ten minutes and allow at most 100
  pending records. The shared one-use helper claims an execution after the
  browser queue and before any awaited work, so a failure consumes the claim
  and the next attempt prepares afresh. The generic path covers preferences
  such as names, URLs, numeric thresholds, select choices and notification
  checkboxes.
- Password, email, phone, MFA, billing, subscription, deletion and API-key
  lifecycle fields are outside the generic preference tool, because each of
  those flows needs its own recovery and verification.
- API-key import requires confirmation. A visible candidate must pass the
  non-lookup account endpoint before anything is written. With several visible
  keys, a unique label fragment picks one; replacing a different local key also
  needs `replaceExisting=true`.

## API behavior

- `IPQS_API_KEY` overrides the key for one process; persistent use reads
  `../../secrets/ipqs` or `IPQS_API_KEY_FILE`.
- Requests are GET-only. Lookups use the official `ipqs-key` header; the
  account-usage endpoint uses the documented path-auth form because it rejected
  header authentication in live verification. The MCP returns neither the
  request URL nor the credential.
- `ipqs_lookup` supports the official `ip`, `email`, `phone` and `url`
  endpoints with at most 20 bounded optional parameters; each endpoint takes its
  lookup in the parameter of its own name, and key-like names or a second copy
  of that lookup parameter are rejected. It does not retry, because a retry can spend another credit.
- `ipqs_account_usage` returns a sanitized response plus a fixed `outcome`.
  HTTP 401/403, 429 and 5xx win over misleading success or quota text; a
  successful response with zero credits is `authenticated_without_credits`.
- A quota failure does not show its cause. An ordinary daily or monthly limit,
  a zero allocation and a dashboard restriction look alike; only current account
  evidence tells them apart
  (https://www.ipqualityscore.com/documentation/account-management/usage).
- `npm run probe:sanitized` checks local credential readiness and calls the
  same non-lookup endpoint at most once, without browser fallback or retry. It
  prints only a schema version and a fixed outcome and spends no lookup credit.
  It is the live counterpart to the offline doctor and is not scheduled.

## Environment

- Pages are tabs of the dedicated Chrome on the shared profile (CDP 19551, or
  19553 for a profile the owner chose), on the system proxy; it starts hidden
  when none runs (GUI session only) and closes after 30 idle minutes.
- `IPQS_PROXY_SERVER`: optional credential-free HTTP, HTTPS or SOCKS5 proxy URL
  for HTTP reads only.
- `IPQS_TIMEOUT_MS`: browser/API timeout, 1–60 seconds (default 20).

## How the code protects the account

- `settleBrowserOperation` bounds temporary cleanup and keeps a useful result
  with a fixed cleanup warning; a combined failure keeps the original error as
  its cause without exposing raw cleanup diagnostics. Explicit close uses the
  same contract.
- The HTTP status reads active form controls with
  `parseActiveHtmlDocument(html, {formEvidence:true})`. Positive evidence is a
  real IPQS logout link or, on the Svelte dashboard (which has no logout link
  in its HTML), an executable inline script assigning `globalThis.staticUser` a
  numeric `id` and an `email`; text, comments, templates and JSON blocks do not
  count.
- `@myutils/totp` supplies RFC 6238 validation and generation. The site's QR URL
  is read as text, with no image processing. Seed and recovery code are saved
  before activation, and a changed or foreign form stops before any secret is
  used. `enrollment-attempt.json` (written with `../common/receipts.mjs`) makes
  a second enrollment stop with "inspect its result before repeating".
- The saved account directory must be an owned ordinary `0700` directory with
  exactly one owned, singly linked `0600` file holding email and password as two
  lines.
- Authentication checks recognize the visible `/login/submit` form, so
  password-change fields on `/user/settings` are not mistaken for a login page.
- Dashboard tools accept only the three named IPQS pages; there is no foreign
  URL or arbitrary selector input.
- Reads never return input values, cookies, localStorage, response headers or
  raw session state; cookie values stay in process memory. API-key candidate
  collection drops hidden and inert ancestors before reading values.
- Secret-file inspection returns only usability and a short SHA-256
  fingerprint.
- A form submission needs a prepared change id, field-policy revalidation, a
  safe exact submit button, the ten-minute window and literal confirmation.
- API calls reject redirects, unsupported charsets, non-JSON or oversized
  bodies, and unbounded parameter names or values.
- The sanitized probe never returns API bodies, status messages, account fields,
  credential metadata, paths, fingerprints or error text.
- The package does not register itself with any MCP client; `ipqs_status`
  reports `liveCodexRegistrationChanged:false`.

## Validation

Run from this package:

```sh
npm run check
```

This builds TypeScript, runs the offline tests (including a stdio MCP contract
whose server runs in a temporary directory) and the static doctor. It opens no
Chrome, logs in nowhere and spends no IPQS credit. `npm run login` is the
interactive login; `npm run login:saved -- --confirm` (add `--keep-open` to keep
the tab) runs the saved-credential login from a terminal, and without
`--confirm` it stops before reading the bundle.

Browser entrypoints run compiled JavaScript: direct `tsx` execution can inject
`__name` helpers into serialized Playwright callbacks, which then fail inside
the page. Task-scoped browser scripts should import `dist/src/browser.js` too.

`tests/dashboard-text.test.ts` exercises the default read with a synthetic
shared profile and an intercepted HTTP client: exact target and proxy, one
request, cookie write-back only for changed or removed cookies, hidden content,
redaction, login/TOTP rejection, HTTP/encoding/body limits and cleanup
failures. `tests/browser-close.test.ts` resolves the shared Chrome modules to
synthetic ones, then drives the public login, dashboard and close entries and
the queue: hidden kept tabs, the shown window, release failure, deadline and
late rejection, without starting Chrome. After dashboard-read changes also run
`npm run test:browser-text`; its Chrome fixture checks visible API-key
candidates and hidden/CSS/inert exclusions with every request blocked.

To validate source while a running server uses `dist`, run
`../node_modules/.bin/tsc --noEmit -p tsconfig.json` and
`../node_modules/.bin/tsx --test tests/*.test.ts` from this package. The stdio
fixture checks the compiled entry separately; it does not show that a running
server has picked up changed source.
