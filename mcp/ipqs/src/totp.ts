import path from "node:path";
import { inspectTotpUri, generateFreshTotp } from "@myutils/totp";
import { fingerprintSecret, readPrivateSecretFile, writePrivateSecretFile, inspectPrivateSecretFile } from "@myutils/secret-file";
import type { Page } from "playwright-core";
import { IPQS_ORIGIN, REPO_ROOT, importCommon } from "./config.js";
import { readIpqsCredentials } from "./credentials.js";

const { reserveAttempt } = await importCommon("receipts.mjs");
// IPQS currently provisions an 80-bit seed. This is provider-owned policy.
const options = { allowLegacy80BitSecret: true };
export const totpDirectory = path.join(REPO_ROOT, "secrets/accounts/ipqs");

// The authenticator URI is IPQualityScore's for this account email.
function ipqsTotpIdentity(uri: string, email: string) {
  const parsed = new URL(uri);
  return parsed.searchParams.get("issuer") === "IPQualityScore" && decodeURIComponent(parsed.pathname.slice(1)) === `IPQualityScore:${email}`;
}

export function ipqsSetup(qrSource: string, text: string, email: string) {
  const qr = new URL(qrSource);
  if (qr.origin !== "https://api.qrserver.com" || qr.username || qr.password || qr.pathname !== "/v1/create-qr-code/" || qr.searchParams.getAll("data").length !== 1) throw new Error("Unrecognized IPQS authenticator setup.");
  const uri = qr.searchParams.get("data") || "";
  if (!ipqsTotpIdentity(uri, email)) throw new Error("IPQS authenticator identity mismatch.");
  inspectTotpUri(uri, options);
  const backupSection = text.split("Emergency Backup Code");
  const codes = backupSection.length === 2 ? [...backupSection[1].matchAll(/\b\d{8}\b/g)] : [];
  if (codes.length !== 1) throw new Error("IPQS backup code was not uniquely identified.");
  return { uri, recoveryCode: codes[0][0] };
}

export async function enrollIpqsTotp(page: Page) {
  if (new URL(page.url()).origin !== IPQS_ORIGIN || new URL(page.url()).pathname !== "/user/settings") throw new Error("Expected authenticated IPQS settings.");
  const current = await page.evaluate(() => {
    const tab = document.getElementById("2fa");
    const form = tab?.querySelector("form.submit2fa");
    return { text: tab?.textContent || "", qrSource: tab?.querySelector("img")?.src || "",
      ready: !!form?.querySelector('input[name="2fa"][type="number"]') && !!form?.querySelector('button[type="submit"]') };
  });
  if (!current.ready) return { enabled: /(?:disable|deactivate)\s+(?:2fa|two.factor)/i.test(current.text), changed: false, state: "inspect_existing_factor" };
  const account = await readIpqsCredentials();
  const setup = ipqsSetup(current.qrSource, current.text, account.email);
  if ((await inspectPrivateSecretFile(path.join(totpDirectory, "enrollment-attempt.json"))).exists) throw new Error("IPQS enrollment was already attempted; inspect its result before repeating.");
  // The seed and its backup code are saved as a pair: if either file already
  // holds different (or unreadable) data, neither is written, so an enrollment
  // that never ran cannot leave its half next to an earlier factor's data.
  const files = [["totp-uri", setup.uri], ["recovery-code", setup.recoveryCode]] as const;
  for (const [name, value] of files) {
    const existing = await inspectPrivateSecretFile(path.join(totpDirectory, name));
    if (existing.exists && existing.fingerprint !== fingerprintSecret(value.trim())) throw new Error("Preserving different saved IPQS authenticator data.");
  }
  for (const [name, value] of files) {
    if ((await writePrivateSecretFile(path.join(totpDirectory, name), value)).conflict) throw new Error("Preserving different saved IPQS authenticator data.");
  }
  await reserveAttempt(path.join(totpDirectory, "enrollment-attempt.json"), "IPQS enrollment is already reserved.");
  const code = (await generateFreshTotp(setup.uri, options)).code;
  // The observed Settings.js submits exactly this form field to this endpoint.
  const result = await page.evaluate(async code => {
    const response = await fetch("/user/2fa/enable", { method: "POST", credentials: "same-origin", redirect: "error",
      headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8", "X-Requested-With": "XMLHttpRequest" },
      body: new URLSearchParams({ "2fa": code }).toString(), signal: AbortSignal.timeout(15000) });
    const text = await response.text();
    let success = false;
    if (text.length <= 65536) { try { success = JSON.parse(text).success === true; } catch { /* unconfirmed */ } }
    return { httpStatus: response.status, enabled: response.status === 200 && success };
  }, code);
  return { ...result, seedSaved: true, recoverySaved: true, changed: result.enabled, state: result.enabled ? "enabled_challenge_verification_pending" : "enrollment_unconfirmed" };
}

async function readIpqsTotpUri() {
  const uri = (await readPrivateSecretFile(path.join(totpDirectory, "totp-uri"), { maxBytes: 4096 })).secret;
  inspectTotpUri(uri, options);
  const account = await readIpqsCredentials();
  if (!ipqsTotpIdentity(uri, account.email)) throw new Error("Saved IPQS authenticator identity mismatch.");
  return uri;
}

export function acceptsIpqsTotpChallenge(value: { url: string; action: string; method: string; fields: string[]; button: string }) {
  try {
    const url = new URL(value.url), action = new URL(value.action || value.url, value.url);
    return url.origin === IPQS_ORIGIN && action.origin === IPQS_ORIGIN && action.pathname === url.pathname &&
      /^\/user\/(?:dashboard|settings|api-keys)$/.test(url.pathname) && value.method.toLowerCase() === "post" &&
      value.fields.filter(name => name === "2fa").length === 1 && value.fields.every(name => ["2fa", "rememberme"].includes(name)) &&
      /^Finish login(?: »)?$/i.test(value.button.trim());
  } catch { return false; }
}

// The challenge's code field: type=number before November 2026, now type=text with
// inputmode=numeric; its button "Finish Login »", now "Finish login".
export async function completeIpqsTotp(page: Page) {
  const form = page.locator('form').filter({ has: page.locator('input[name="2fa"][type="number"], input[name="2fa"][inputmode="numeric"]') });
  if (await form.count() !== 1) throw new Error("Expected one IPQS authenticator challenge.");
  const metadata = await form.evaluate(form => ({ url: location.href, action: form.getAttribute("action") || "", method: form.getAttribute("method") || "get",
    fields: Array.from(form.querySelectorAll("input")).map(e => e.name), button: form.querySelector("button[type='submit']")?.textContent || "" }));
  if (!acceptsIpqsTotpChallenge(metadata)) throw new Error("Unrecognized IPQS authenticator challenge.");
  const code = (await generateFreshTotp(await readIpqsTotpUri(), options)).code;
  const field = form.locator('input[name="2fa"]');
  try {
    await field.fill(code, { timeout: 5000 });
    await form.getByRole("button", { name: /^Finish login(?: »)?$/i }).click({ timeout: 10000 });
    await page.waitForLoadState("domcontentloaded", { timeout: 15000 }).catch(() => {});
    await page.waitForFunction(() => !document.querySelector('input[name="2fa"]') || !/Finish login/i.test(document.body.innerText), undefined, { timeout: 10000 }).catch(() => {});
  } catch { throw new Error("IPQS authenticator submission was unconfirmed; do not retry automatically."); }
  finally { if (await field.count() === 1) await field.fill("", { timeout: 500 }).catch(() => {}); }
}
