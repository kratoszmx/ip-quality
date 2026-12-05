import { requestHttpRead } from '@myutils/http-read';
import { inspectPrivateSecretFile, readPrivateSecretFile } from '@myutils/secret-file';
import { withSession } from './accounts.mjs';
import { API_KEY_POLICY, accountUrl, httpFailure, jsonBody, providerConfig, secretPath, withAccountAgent } from './policy.mjs';
import { prepareBrowserVerification } from '../common/verification.mjs';

const keyPath = secretPath('abuseipdb');
const accountPath = secretPath('accounts', 'abuseipdb', 'credentials.json');
const target = '1.1.1.1';

export function abuseipdbObservation(status, body) {
  if (status !== 200) return httpFailure(status);
  const d = body?.data;
  if (body?.errors != null || !d || Array.isArray(d) || d.ipAddress !== target ||
      !Number.isInteger(d.abuseConfidenceScore) || d.abuseConfidenceScore < 0 || d.abuseConfidenceScore > 100 ||
      typeof d.countryCode !== 'string' || !/^[A-Z]{2}$/.test(d.countryCode)) {
    return { usable: false, status: 'invalid_response' };
  }
  return { usable: true, status: 'ok', target, abuseConfidenceScore: d.abuseConfidenceScore, countryCode: d.countryCode };
}

export async function abuseipdbStatus() {
  const [account, key] = await Promise.all([inspectPrivateSecretFile(accountPath), inspectPrivateSecretFile(keyPath, API_KEY_POLICY)]);
  return { provider: 'abuseipdb', accountSaved: account.usable, apiKeySaved: key.usable,
    liveVerified: false, backend: 'http', documentedFreeChecksPerDay: 1000 };
}

export async function verifyAbuseipdb(confirmation, dependencies = {}) {
  if (confirmation !== 'VERIFY_FREE_API') throw new Error('Confirm one free API lookup.');
  const key = await (dependencies.readSecret || readPrivateSecretFile)(keyPath, API_KEY_POLICY);
  return withAccountAgent(async agent => {
    const response = await (dependencies.request || requestHttpRead)({
      url: `https://api.abuseipdb.com/api/v2/check?ipAddress=${target}&maxAgeInDays=90`,
      headers: { Key: key.secret, Accept: 'application/json' }, agent,
      maxBytes: 65536, timeoutMs: 10000, maxRedirects: 0,
    });
    return { provider: 'abuseipdb', backend: 'http', ...abuseipdbObservation(response.status, jsonBody(response.contentType, response.body)) };
  });
}

// Only reviewed signup/login surfaces. Account creation, key import
// and security settings are explicit maintenance operations, never auto-retried.
export async function openAbuseipdb(surface, visible = false) {
  if (!['signup', 'login'].includes(surface)) throw new Error('Select signup or login.');
  const { origin } = providerConfig('abuseipdb');
  return withSession('abuseipdb', async page => {
    const response = await page.goto(accountUrl('abuseipdb', surface), { waitUntil: 'domcontentloaded', timeout: 20000 });
    const verification = await prepareBrowserVerification(page, origin);
    const current = new URL(page.url());
    if (current.origin !== origin) throw new Error('Unreviewed account redirect.');
    return { provider: 'abuseipdb', backend: visible ? 'shared_chrome_window' : 'shared_chrome_hidden_tab', httpStatus: response?.status(),
      path: ['/register', '/login', '/account', '/email/verify'].includes(current.pathname) ? current.pathname : 'unrecognized', submitted: false, verification };
  }, { foreground: visible });
}
