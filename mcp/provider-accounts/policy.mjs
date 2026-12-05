import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Agent } from 'node:https';
import { SYSTEM_PROXY_SERVER } from '@myutils/web-text/browser-options';

// The reporter's private secrets: API keys at the top, account state under accounts/<provider>/.
export const SECRETS = fileURLToPath(new URL('../../secrets', import.meta.url));
export const secretPath = (...parts) => path.join(SECRETS, ...parts);

const PROVIDERS = Object.freeze({
  ipapi: { origin: 'https://ipapi.is', signup: '/app/signup', login: '/app/', dashboard: '/app/home', security: null, port: 19503, passwordField: 'pass', signupButton: 'Create Free Account' },
  cloudflare: { origin: 'https://dash.cloudflare.com', signup: '/sign-up', login: '/login', dashboard: '/', security: '/profile/authentication', port: 19504, passwordField: 'password', signupButton: 'Sign up' },
  abuseipdb: { origin: 'https://www.abuseipdb.com', signup: '/register', login: '/login', dashboard: '/account', security: null, port: 19505, passwordField: 'password', signupButton: 'REGISTER' },
});

export function providerConfig(provider) {
  if (!Object.hasOwn(PROVIDERS, provider)) throw new Error('Unknown provider.');
  return PROVIDERS[provider];
}

export function accountNetworkOptions(environment = process.env) {
  const value = environment.PROVIDER_ACCOUNTS_PROXY || environment.HTTPS_PROXY || environment.https_proxy;
  // 見微: the system proxy only (默認使用系統代理); DIRECT is refused, never mapped to a proxy or a direct exit.
  if (value?.trim().toUpperCase() === 'DIRECT') throw new Error('PROVIDER_ACCOUNTS_PROXY=DIRECT is refused: provider accounts use the system proxy or a named proxy.');
  // No configured proxy: web-text's system proxy, so a session, its HTTP reads and its browser reads share one exit.
  if (!value) return { proxyServer: SYSTEM_PROXY_SERVER };
  const url = new URL(value);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw new Error('Invalid credential-free proxy URL.');
  return { proxyServer: value };
}

// Native HTTPS reads leave through accountNetworkOptions' proxy on an agent of
// their own, destroyed afterwards. A refused proxy setting throws before `operation`.
export async function withAccountAgent(operation) {
  const proxy = accountNetworkOptions().proxyServer;
  const agent = new Agent({ proxyEnv: proxy ? { https_proxy: proxy } : {} });
  try { return await operation(agent); } finally { agent.destroy(); }
}

// The parsed body of an application/json response (Buffer or string), else undefined.
export function jsonBody(contentType, body) {
  if (!/^application\/json\b/i.test(contentType || '')) return undefined;
  try { return JSON.parse(body.toString('utf8')); } catch { return undefined; }
}

// A free-API answer other than 200: rate limited, or its HTTP status.
export function httpFailure(status) {
  return { usable: false, status: status === 429 ? 'rate_limited' : `http_${status}` };
}

export function accountUrl(provider, surface) {
  const config = providerConfig(provider);
  if (!['signup', 'login', 'dashboard', 'security'].includes(surface)) throw new Error('Unknown account surface.');
  if (!config[surface]) throw new Error('This provider has no verified account surface for that action.');
  return new URL(config[surface], config.origin).href;
}

export function assertAccountOrigin(provider, value) {
  const url = new URL(value);
  if (url.origin !== providerConfig(provider).origin || url.username || url.password) throw new Error('Untrusted account origin.');
}

export function accountPagePath(provider, value) {
  assertAccountOrigin(provider, value);
  return new URL(value).pathname.replace(/\b[a-f0-9]{32}\b/gi, '[private account]');
}

export function classifyAccountPage({ text, hasPassword, challenge, termsRequired = false, authenticatedAccount = false, allowTextAuthentication = true, submitted = false }) {
  if (challenge) return 'human_verification_required';
  if (termsRequired) return 'terms_acceptance_required';
  if (/your browser session looked automated/i.test(text)) return 'automated_browser_blocked';
  if (/your account has been banned|your account was suspended/i.test(text)) return 'account_suspended';
  if (/could not complete your registration from this connection/i.test(text)) return 'registration_connection_blocked';
  if (/verify (?:your )?email|verification (?:email|link)|confirm (?:your )?email|check your inbox|account is not activated|activation link|activate your account/i.test(text)) return 'email_verification_required';
  if (/already (?:registered|exists)|email.*(?:taken|in use)/i.test(text)) return 'existing_account';
  if (/invalid|incorrect|error|could not|unable to/i.test(text)) return 'unconfirmed';
  if (hasPassword) return submitted ? 'submission_unconfirmed' : 'login_or_signup';
  if (authenticatedAccount) return 'authenticated';
  if (allowTextAuthentication && /log\s*out|sign\s*out/i.test(text) && /dashboard|API key|account/i.test(text)) return 'authenticated';
  return 'unconfirmed';
}

export function ipapiDashboardAccepted(value, expectedEmail) {
  try {
    assertAccountOrigin('ipapi', value.url);
    assertAccountOrigin('ipapi', value.logoutUrl);
    return new URL(value.url).pathname === PROVIDERS.ipapi.dashboard &&
      new URL(value.logoutUrl).pathname === '/app/logout' &&
      typeof expectedEmail === 'string' && expectedEmail.length > 0 &&
      value.email === expectedEmail && value.keyCount === 1 && !value.hasPassword;
  } catch { return false; }
}

export function validApiKey(value) {
  return typeof value === 'string' && /^[A-Za-z0-9_.-]{8,256}$/.test(value);
}
export const API_KEY_POLICY = { minBytes: 8, maxBytes: 256, validate: validApiKey };

export function ipapiKeyAccepted(status, value, ip) {
  return status === 200 && value?.ip === ip && value.error == null && value.error_code == null && value.docs == null &&
    typeof value.company === 'object' && value.company !== null && !Array.isArray(value.company) && typeof value.is_proxy === 'boolean';
}
