# Private credential locations

This index lists names, paths and formats only. Every file below is ignored by
Git and kept owner-only. The code opens each file itself, so a key or password
never has to travel through a report, tool argument or log, where `ps`, shell
history or a shared report would expose it. Saved files prove neither a live
login nor available quota.

## Reporter API keys

All keys are optional; a source without its key reports `not_configured` or uses
its documented keyless path. Two data-only locations are read, and a
project-local raw key overrides the global value of the same provider:

| Provider | Global assignment name | Project-local raw-key file |
| --- | --- | --- |
| Ipregistry | `IPREGISTRY_API_KEY` | `secrets/ipregistry` |
| ipapi.is (free plan) | `IPAPI_API_KEY` | `secrets/ipapi` |
| ipdata (free developer plan) | `IPDATA_API_KEY` | `secrets/ipdata` |
| IPQS (shared with `mcp/ipqs`) | `IPQS_API_KEY` | `secrets/ipqs` |
| AbuseIPDB CHECK | `ABUSEIPDB_API_KEY` | `secrets/abuseipdb` |
| Cloudflare Intel Read token | `CLOUDFLARE_API_TOKEN` | `secrets/cloudflare_token` |
| Cloudflare account ID (32 hex) | `CLOUDFLARE_ACCOUNT_ID` | `secrets/cloudflare_account_id` |

The global file is `${XDG_CONFIG_HOME:-$HOME/.config}/ipquality/credentials`,
one `NAME=value` per line. These names are fields in that file, not reporter
environment overrides (only the IPQS MCP also honours an `IPQS_API_KEY`
environment variable; see [its guide](mcp/ipqs/AGENTS.md#api-experience)).
The loader accepts a file only when it is regular, readable, owned by the
current user and mode `600` or stricter; links, group/other permission bits,
unknown or duplicate names and unsafe key characters are rejected, and the file
is parsed as data, never executed (`providers/credentials.zsh`). Keys reach
curl through standard-input configuration rather than process arguments, Git
configuration or reports.

## Account MCP files

| Credential | Location / format |
| --- | --- |
| Existing IPQS login | Fixed private two-line bundle under `/Users/zmx/codexworkspace/secrets/infrastructure/network/ipqs/`; discovered by `mcp/ipqs/src/credentials.ts` |
| Registration identity | `secrets/accounts/registration-email`, the email confirmed by the user |
| Provider login | `secrets/accounts/{ipapi,cloudflare,abuseipdb,ipdata}/credentials.json`, private email/password and any explicitly authorized registration fields |
| Active ipapi replacement | `secrets/accounts/ipapi/credentials.json` and `secrets/ipapi` were promoted only after October 28 full-risk API and exact-account HTTP verification. Routine access uses HTTP with the shared Chrome profile's cookies; no visible browser is needed |
| Retired ipapi account | `secrets/accounts/ipapi/retired-20261028/` preserves the former credentials, reporter key, HTTP/pending state, rejected signup receipts and October 26 key-rotation evidence. These are not runtime inputs |
| ipapi registration and promotion evidence | `secrets/accounts/ipapi/candidate-20261027/` preserves the authorized candidate credentials, activation/terms receipts, verified key and promotion receipt. It became the active account on October 28. Its retained private profile is under `mcp/provider-accounts/.state/ipapi-candidate-20261027/manual-chrome-profile`; myutils headless restored it successfully after the GUI was closed |
| Cloudflare authenticator | `secrets/accounts/cloudflare/totp-uri`, private RFC 6238 provisioning URI |
| Cloudflare recovery codes | `secrets/accounts/cloudflare/recovery-codes.json`, private recovery data after enrollment |
| IPQS authenticator | `secrets/accounts/ipqs/totp-uri`, private exact-account provisioning URI; issuer provisions an 80-bit seed |
| IPQS emergency recovery | `secrets/accounts/ipqs/recovery-code`; `enrollment-attempt.json` prevents duplicate activation |
| Account login sessions (IPQS, ipapi, Cloudflare, AbuseIPDB, ipdata) | Only in the shared Chrome profile, the text browser's saved profile (`~/.local/state/myutils/text-browser-kernel/chrome-profile` or `chromeProfileDir` of its `saved-profile.json`): native cookies, and ipdata's Cognito tokens in the dashboard's own localStorage. Read through `@myutils/web-text/shared-chrome`; never emitted or committed |
| Former session files (rollback only) | `mcp/provider-accounts/.state/{ipapi,cloudflare,abuseipdb,ipdata}-http.json`, `{provider}-pending-login.json`, `.state/{provider}/` profiles and `mcp/ipqs/.state/chrome-profile/` (with `http-session.json`) stay on disk untouched until a separate deletion; no code reads them. Treat them as credentials |
| Account action evidence | Provider-local registration/token/enrollment receipts and `availability.json` under `secrets/accounts/` |

A saved registration password does not establish that an account was created.
`cloudflare_verify_free_api` records a real useful lookup before its TOTP tool
can run, bound to the same account and key; existing factors and different
local keys are preserved. AbuseIPDB registration, privacy-setting and
key-creation receipts stay under its private account directory. Documents and
fixtures contain no real registration identity, key, session cookie or
email-verification URL.

ipdata signup, email activation and login have separate one-submit receipts.
Its API key is independent of the short-lived account access token: an expired
dashboard session does not invalidate reporter queries. The MCP does not
refresh tokens or repeat password login automatically.

Account sessions live in the shared Chrome profile and serve account checks
only; the reporter uses no cookies or duplicate keys. Textual provider setup seeds are imported directly into private storage;
QR images are not processed. Checked login state and recovery paths are in
[MCP.md](MCP.md).
