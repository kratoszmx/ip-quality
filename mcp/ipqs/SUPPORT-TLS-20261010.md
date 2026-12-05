# IPQS TLS support thread

The thread with `support@ipqualityscore.com` (address checked against the
[official contact page](https://www.ipqualityscore.com/contact-us)) about one
route's TLS failure. The open-issue summary lives in
[HANDOFF.md](../../HANDOFF.md#open-issues); this file keeps what was asked, what
is known and where the private records are.

## The failure

From one exit (the ATT node), curl to the IPQS login page and account API fails
the TLS handshake before any HTTP response (curl 35, HTTP 000), including with
pinned IPv4, HTTP/1.1 and TLS 1.2. The same credentials work for password +
TOTP login and the account API over direct IPv4, direct IPv6 and other proxy
exits, and the same target IP gets a valid score through another route. That
narrows the fault to the path between that exit and the IPQS edge; it does not
identify which component closes the connection, and it is not an account-wide
or global outage.

The reporter does not depend on the answer. Direct IPv4 resolves the IPQS host
through AliDNS over HTTPS, and a TLS failure on a proxy route falls back to one
direct query with the target unchanged
([PROVIDERS.md](../../PROVIDERS.md#automatic-query-route-fallback)). The MCP's
own HTTP and browser reads use the shared Chrome's route and are unaffected by
that reporter fallback.

## Messages

| Date | Message | State |
| --- | --- | --- |
| 2026-10-10 | Inquiry: TLS failure before HTTP on one route, account fine elsewhere; client version, time window and source IPv4 for edge logs; no key, password, cookie or attachment | Sent once; matched in Gmail Sent |
| 2026-10-11, 10-20 | Support acknowledgement, then a question: does IPv4 website login work, and please send full curl error output | Read on 2026-10-26 |
| 2026-10-26 | Reply in the same thread: IPv4 login and API work; curl 35/HTTP 000/TLS error on one connection; same target succeeds on another. No node or carrier name, IPs, exact times, client version or proxy settings; no attachment | Sent once; Sent readback matched IDs, threading headers and body digest |
| 2026-11-02 | Support's answer | Found by Supervisor's watch `mail.ipqs-tls-reply-20261026`, which then stopped; not yet read |

Reading the November 2 answer is the next step; until then no provider
diagnosis is known. A separate ipapi appeal was drafted and remains unsent.

What helped: answering support's actual question (login works, here is the
curl error) with the least network detail, and sending a reply in the existing
thread rather than a new message, so the original context stayed attached.

## Private records

- Messages, send markers and Sent readbacks:
  `/Users/zmx/codexworkspace/secrets/mail/operations/ipqs-tls-20261010/` and
  `…/ipqs-tls-reply-20261026/`.
- Redacted curl traces and drafts: `reports/ipqs-support-20261026-rerun/`
  (`curl-diagnostics-redacted.txt` is the shareable excerpt;
  `curl-diagnostics-internal.txt` keeps the full trace).
