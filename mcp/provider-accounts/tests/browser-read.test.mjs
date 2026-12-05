import assert from 'node:assert/strict';
import test from 'node:test';
import { installOfflineRuntime } from './support/offline-runtime.mjs';
import { SyntheticPage } from './support/synthetic-page.mjs';

// The public page and private-file entries run with the shared Chrome, native
// HTTP, leases and private files replaced by the offline runtime. No profile,
// Chrome process, account data or network is used.
const runtime = installOfflineRuntime();
const { readAccount, withSession, closeAccountBrowsers, openAccount, accountStatus, privateAccount, createFreeAccount, importIpapiKey } = await import('../accounts.mjs');

const email = 'owner@example.invalid', password = 'synthetic-password-0123456789';
const key = 'fixtureipapikey0001', accountId = '0123456789abcdef0123456789abcdef';
const LEASES = { ipapi: 19603, cloudflare: 19604, abuseipdb: 19605 };
const saveAccount = (provider, account = { email, password }) => runtime.writeSecret(`accounts/${provider}/credentials.json`, account);
const page = (url, html, options = {}) => runtime.chrome.open(new SyntheticPage({ url, html, ...options }));
const visit = (url, html, options = {}) => runtime.chrome.open(new SyntheticPage({ site: { [url]: { html, ...options } } }));
const body = content => `<html><head><title>Account</title></head><body>${content}</body></html>`;
const ipapiDashboard = extra => body(`<main><h1>Account Details</h1>
  <input id="email-tf" type="email" disabled value="${email}"><input id="new-email-tf" type="email">
  <h2>API Credentials</h2><input id="api-key" readonly value="${key}">
  <input type="hidden" name="csrf" value="synthetic-csrf-value">${extra || ''}
  <a href="/app/logout"><svg></svg></a></main>`);
const leaks = (result, values = [email, password, key, accountId]) => values.filter(value => JSON.stringify(result).includes(value));

test.beforeEach(async () => { await closeAccountBrowsers(); runtime.reset(); });

test('account pages are tabs of the shared Chrome: own reads, kept flows and released attachments', async () => {
  const { views } = runtime.chrome;
  const failing = page('about:blank', '');
  // The navigation fails before the snapshot, so no private account file is read.
  await assert.rejects(readAccount('ipapi', 'browser'), /unexpected URL/);
  assert.deepEqual(failing.events, [['goto', 'https://ipapi.is/app/home']]);
  assert.deepEqual(runtime.secretAccess, []);
  assert.deepEqual({ window: views.at(-1).window, page: views.at(-1).page }, { window: 'hidden', page: 'own' });

  // A flow continues on the tab its opening call kept, and only for that provider.
  await assert.rejects(withSession('cloudflare', async () => 'unexpected', { page: 'current' }), /Open the provider page first/);
  assert.equal(views.length, 1);
  visit('https://dash.cloudflare.com/', body(''));
  await withSession('cloudflare', async tab => tab.goto('https://dash.cloudflare.com/'));
  assert.equal(views.at(-1).page, 'retain');
  assert.equal(await withSession('cloudflare', async () => 'continued', { page: 'current' }), 'continued');
  await assert.rejects(withSession('ipapi', async () => 'unexpected', { page: 'current' }), /Open the provider page first/);
  page('about:blank', '');
  await withSession('abuseipdb', async () => 'window', { foreground: true });
  assert.equal(views.at(-1).window, 'shown');
  assert.equal(await withSession('cloudflare', async () => 'still kept', { page: 'current' }), 'still kept');

  page('about:blank', '');
  await assert.rejects(withSession('ipapi', async tab => tab.goto('https://ipapi.is/app/')), /unexpected URL/);
  await assert.rejects(withSession('cloudflare', async () => 'unexpected', { page: 'current' }), /Open the provider page first/);

  assert.deepEqual(await closeAccountBrowsers(), { released: true });
  assert.equal(runtime.chrome.releases, 2);
  await assert.rejects(withSession('cloudflare', async () => 'unexpected', { page: 'current' }), /Open the provider page first/);
  // Each tab is used under its provider's operation lease with the shared runtime.
  assert.deepEqual(views.map(view => view.lease), [19603, 19604, 19604, 19605, 19604, 19603]);
  assert.ok(views.every(view => view.runtime.synthetic === 'shared-chrome' && view.runtime.chromium && view.locale === 'en-US'));
});

test('saved identities are validated and local status reports file metadata only', async () => {
  saveAccount('ipapi');
  runtime.writeSecret('ipapi', key);
  runtime.writeSecret('accounts/ipapi/registration-attempt.json', { attemptedAt: '2026-01-01T00:00:00.000Z', freeOnly: true });
  assert.deepEqual(await privateAccount('ipapi'), { email, password });
  const status = await accountStatus('ipapi');
  assert.deepEqual(status, { provider: 'ipapi', savedAccount: true, apiKeyConfigured: true, registrationAttempted: true, liveAuthenticationChecked: false });
  assert.deepEqual(leaks(status), []);
  runtime.writeSecret('cloudflare_token', 'short');
  assert.deepEqual(await accountStatus('cloudflare'),
    { provider: 'cloudflare', savedAccount: false, apiKeyConfigured: false, registrationAttempted: false, liveAuthenticationChecked: false });
  for (const account of [{ email: 'not-an-email', password }, { email, password: 'short' }, { email, password: 1234567890123456789012 }, { password }]) {
    saveAccount('ipapi', account);
    await assert.rejects(privateAccount('ipapi'), /Invalid saved account/);
  }
  await assert.rejects(privateAccount('abuseipdb'), { code: 'ENOENT' });
  const before = runtime.secretAccess.length;
  await assert.rejects(accountStatus('constructor'), /Unknown provider/);
  await assert.rejects(privateAccount('../ipapi'), /Unknown provider/);
  assert.equal(runtime.secretAccess.length, before);
  assert.deepEqual(runtime.chrome.views, []);
});

const cloudflareDashboard = body(`<nav>Account Home</nav><p>Two-factor authentication is off</p><a href="/logout">Log out</a>`);
const loginForm = password => body(`<h1>Log in</h1><form method="post"><input name="email" type="email"><input name="${password}" type="password"><button type="submit">Log in</button></form>`);
for (const [name, provider, surface, visible, site, expected] of [
  ['the ipapi dashboard binds the saved identity, key and logout link', 'ipapi', 'dashboard', false,
    { html: ipapiDashboard() }, { state: 'authenticated', page: '/app/home', controls: 3 }],
  ['a second visible key is not the saved ipapi dashboard', 'ipapi', 'dashboard', false,
    { html: ipapiDashboard('<input name="key" value="otherfixturekey2">') }, { state: 'unconfirmed', page: '/app/home', controls: 4 }],
  ['ipapi terms stay explicit', 'ipapi', 'login', false,
    { url: 'https://ipapi.is/app/accept-terms', html: body('<h1>Terms of Service</h1><button>Accept</button>') }, { state: 'terms_acceptance_required', page: '/app/accept-terms', controls: 1 }],
  ['page text and labels never return the saved identity', 'ipapi', 'login', false,
    { html: body(`<p>Welcome back ${email}</p><p>${password}</p><form><input name="email" value="${email}"><input name="pass" type="password"><button>Continue as ${email}</button></form>`) },
    { state: 'unconfirmed', page: '/app/', controls: 3 }],
  ['an unexplained HTTP 403 is access_unavailable without a snapshot', 'cloudflare', 'login', false,
    { status: 403, html: loginForm('password') }, { state: 'access_unavailable', httpStatus: 403 }],
  ['a check cleared after HTTP 403 reaches the page state', 'cloudflare', 'login', false,
    { status: 403, html: loginForm('password'), challenge: { text: 'Verify you are human', clears: true } },
    { state: 'login_or_signup', page: '/login', controls: 3, verification: { encountered: true, pending: false, attempted: true, clicked: true } }],
  ['the Cloudflare dashboard hides its account id and security text', 'cloudflare', 'dashboard', false,
    { url: `https://dash.cloudflare.com/${accountId}/home`, html: cloudflareDashboard },
    { state: 'authenticated', page: '/[private account]/home', controls: 0, text: '[security values omitted; inspect value-free controls]' }],
  ['visible=true opens a window and keeps no tab', 'abuseipdb', 'login', true,
    { html: loginForm('password') }, { state: 'login_or_signup', page: '/login', controls: 3, window: 'shown' }],
]) {
  test(`openAccount: ${name}`, async () => {
    saveAccount(provider);
    const { accountUrl } = await import('../policy.mjs');
    const tab = runtime.chrome.open(new SyntheticPage({ site: { [accountUrl(provider, surface)]: site } }));
    const result = await openAccount(provider, surface, visible);
    assert.equal(result.provider, provider);
    assert.equal(result.state, expected.state);
    assert.equal(result.page, expected.page);
    assert.equal(result.httpStatus, expected.httpStatus);
    assert.equal(result.controls?.length, expected.controls);
    assert.deepEqual(result.verification, expected.verification || { encountered: false, pending: false, attempted: false, clicked: false });
    if (expected.text) assert.equal(result.text, expected.text);
    for (const control of result.controls || []) assert.deepEqual(Object.keys(control).filter(name => !['tag', 'type', 'name', 'label'].includes(name)), []);
    assert.deepEqual(leaks(result), []);
    assert.equal(tab.events.filter(([action]) => action === 'goto').length, 1);
    assert.equal(tab.events.filter(([action]) => ['fill', 'click'].includes(action)).length, 0);
    const view = runtime.chrome.views.at(-1);
    assert.deepEqual([view.window, view.page, view.lease], [expected.window || 'hidden', 'retain', LEASES[provider]]);
    await (visible
      ? assert.rejects(withSession(provider, async () => 'kept', { page: 'current' }), /Open the provider page first/)
      : withSession(provider, async current => assert.equal(current, tab), { page: 'current' }));
  });
}

test('a check still pending after HTTP 403 is human_verification_required after one activation', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const tab = runtime.chrome.open(new SyntheticPage({ site: { 'https://dash.cloudflare.com/login': {
    status: 403, html: loginForm('password'), challenge: { text: 'Verify you are human' } } } }));
  tab.pause = milliseconds => t.mock.timers.tick(milliseconds);
  const result = await openAccount('cloudflare', 'login');
  assert.deepEqual(result, { provider: 'cloudflare', state: 'human_verification_required', httpStatus: 403,
    verification: { encountered: true, pending: true, attempted: true, clicked: false } });
  assert.equal(runtime.activations, 1);
});

test('surfaces without a reviewed page and unknown read modes stop before a browser or private file', async () => {
  await assert.rejects(openAccount('ipapi', 'security'), /no verified account surface/);
  await assert.rejects(openAccount('cloudflare', 'billing'), /Unknown account surface/);
  await assert.rejects(readAccount('ipapi', 'pdf'), /Unknown read mode/);
  assert.deepEqual(runtime.chrome.views, []);
  assert.deepEqual(runtime.secretAccess, []);
});

test('HTTP reads bind the saved identity without a page; an unavailable shared Chrome is not a logout', async () => {
  await assert.rejects(readAccount('ipapi'), { code: 'ENOENT' });
  assert.deepEqual(runtime.sharedChrome.calls, []);
  saveAccount('ipapi');
  const result = await readAccount('ipapi');
  assert.equal(result.authenticated, false);
  assert.equal(result.state, 'browser_unavailable');
  assert.deepEqual(runtime.sharedChrome.calls, [['cookies', ['https://ipapi.is/app/home']]]);
  assert.deepEqual(runtime.chrome.views, []);
  assert.deepEqual(runtime.requests, []);
  assert.deepEqual(leaks(result), []);
  // A browser-mode read opens its own tab and returns the same projection as openAccount.
  saveAccount('cloudflare');
  visit('https://dash.cloudflare.com/', cloudflareDashboard, { url: `https://dash.cloudflare.com/${accountId}/home` });
  const browser = await readAccount('cloudflare', 'browser');
  assert.deepEqual([browser.state, browser.page], ['authenticated', '/[private account]/home']);
  assert.equal(runtime.chrome.views.at(-1).page, 'own');
  await assert.rejects(withSession('cloudflare', async () => 'unexpected', { page: 'current' }), /Open the provider page first/);
});

const ipapiSignup = (offer = '<p>1,000 free daily API requests</p>') => body(`<h1>Create your free account</h1>${offer}
  <form action="/app/signup" method="post"><input name="email" type="email"><input name="pass" type="password">
  <select name="country"><option>Hong Kong</option><option>China</option></select><button type="submit">Create Free Account</button></form>`);
const cloudflareSignup = body(`<h1>Create an account</h1><form method="post"><input name="email" type="email"><input name="password" type="password"><button type="submit">Sign up</button></form>`);

async function openSignup(provider, html, onClick) {
  const url = provider === 'ipapi' ? 'https://ipapi.is/app/signup' : 'https://dash.cloudflare.com/sign-up';
  const tab = runtime.chrome.open(new SyntheticPage({ site: { [url]: { html } }, onClick }));
  await openAccount(provider, 'signup');
  return tab;
}

test('free signup saves generated credentials, reserves its one attempt and submits once', async () => {
  runtime.writeSecret('accounts/registration-email', email);
  const reserved = [];
  const tab = await openSignup('ipapi', ipapiSignup(), (name, current) => {
    reserved.push(runtime.readSecret('accounts/ipapi/registration-attempt.json') !== null);
    current.show('https://ipapi.is/app/signup', body('<p>We have just sent a new activation link. Please activate your account.</p>'));
  });
  const result = await createFreeAccount('ipapi', 'Hong Kong', 'CREATE_FREE_ACCOUNT');
  assert.deepEqual([result.provider, result.state, result.page], ['ipapi', 'email_verification_required', '/app/signup']);
  const saved = JSON.parse(runtime.readSecret('accounts/ipapi/credentials.json'));
  assert.equal(saved.email, email);
  assert.match(saved.password, /^Aa1!.{40}$/);
  assert.deepEqual([runtime.secretMode('accounts/ipapi/credentials.json'), runtime.secretMode('accounts/ipapi')], [0o600, 0o700]);
  const attempt = JSON.parse(runtime.readSecret('accounts/ipapi/registration-attempt.json'));
  assert.equal(attempt.freeOnly, true);
  assert.ok(Number.isFinite(Date.parse(attempt.attemptedAt)));
  assert.deepEqual(tab.events.filter(([action]) => action !== 'goto'),
    [['fill', 'email', email], ['fill', 'pass', saved.password], ['select', 'country', 'Hong Kong'], ['click', 'Create Free Account']]);
  assert.deepEqual(reserved, [true]);
  assert.deepEqual(leaks(result, [email, saved.password]), []);
  // The durable receipt prevents a second submission, even on the same tab.
  await assert.rejects(createFreeAccount('ipapi', 'Hong Kong', 'CREATE_FREE_ACCOUNT'), /already attempted/);
  assert.equal(tab.events.filter(([action]) => action === 'click').length, 1);
});

test('a saved account is reused for signup without reading the registration identity', async () => {
  saveAccount('cloudflare');
  const tab = await openSignup('cloudflare', cloudflareSignup, (name, current) =>
    current.show('https://dash.cloudflare.com/sign-up/verify', body('<p>Check your inbox to verify your email.</p>')));
  const result = await createFreeAccount('cloudflare', undefined, 'CREATE_FREE_ACCOUNT');
  assert.deepEqual([result.state, result.page], ['email_verification_required', '/sign-up/verify']);
  assert.deepEqual(JSON.parse(runtime.readSecret('accounts/cloudflare/credentials.json')), { email, password });
  assert.ok(!runtime.secretAccess.includes('accounts/registration-email'));
  assert.deepEqual(tab.events.filter(([action]) => action === 'fill'), [['fill', 'email', email], ['fill', 'password', password]]);
  assert.deepEqual(leaks(result), []);
});

for (const [name, setup, call, expected] of [
  ['an unconfirmed request', null, () => createFreeAccount('ipapi', 'Hong Kong', 'YES'), /confirmation required/],
  ['an unconfirmed country', null, () => createFreeAccount('ipapi', 'Narnia', 'CREATE_FREE_ACCOUNT'), /country must be confirmed/],
  ['no kept signup tab', null, () => createFreeAccount('ipapi', 'China', 'CREATE_FREE_ACCOUNT'), /Open the provider page first/],
  ['a kept tab on another page', () => { visit('https://ipapi.is/app/home', ipapiDashboard()); return openAccount('ipapi', 'dashboard'); }, () => createFreeAccount('ipapi', 'China', 'CREATE_FREE_ACCOUNT'), /reviewed signup page first/],
  ['an unverified free offer', () => openSignup('ipapi', ipapiSignup('<p>Plans from $10</p>')), () => createFreeAccount('ipapi', 'China', 'CREATE_FREE_ACCOUNT'), /Free offer could not be verified/],
  ['an automation refusal', () => openSignup('ipapi', ipapiSignup('<p>This request was blocked because your browser session looked automated.</p>')),
    () => createFreeAccount('ipapi', 'China', 'CREATE_FREE_ACCOUNT'), { state: 'automated_browser_blocked' }],
]) {
  test(`free signup stops before credentials or submission on ${name}`, async () => {
    runtime.writeSecret('accounts/registration-email', email);
    await setup?.();
    const opened = runtime.chrome.views.length;
    if (expected instanceof RegExp) await assert.rejects(call(), expected);
    else assert.equal((await call()).state, expected.state);
    assert.ok(runtime.chrome.views.length <= opened + 1);
    for (const file of ['accounts/ipapi/credentials.json', 'accounts/ipapi/registration-attempt.json']) assert.equal(runtime.readSecret(file), null);
    assert.ok((runtime.chrome.kept?.events || []).every(([action]) => !['fill', 'click'].includes(action)));
  });
}

const ipapiApi = (status, value) => () => ({ status, contentType: 'application/json',
  body: Buffer.from(typeof value === 'string' ? value : JSON.stringify(value)) });
const accepted = { ip: '1.1.1.1', company: { name: 'Fixture' }, is_proxy: false };

test('key import verifies one full lookup before saving the one visible labelled key', async () => {
  saveAccount('ipapi');
  visit('https://ipapi.is/app/home', ipapiDashboard('<input name="api_key_old" style="display: none" value="hiddenfixturekey">'));
  await openAccount('ipapi', 'dashboard');
  runtime.respond = ipapiApi(200, accepted);
  const result = await importIpapiKey('IMPORT_FREE_API_KEY');
  assert.deepEqual(result, { provider: 'ipapi', imported: true, fullApiVerified: true, lookupsUsed: 1 });
  assert.equal(runtime.readSecret('ipapi'), key);
  assert.equal(runtime.secretMode('ipapi'), 0o600);
  assert.equal(runtime.requests.length, 1);
  const [request] = runtime.requests;
  assert.equal(request.url, `https://api.ipapi.is/?q=1.1.1.1&key=${key}`);
  assert.equal(request.maxRedirects, 0);
  assert.ok(request.agent);
  // The same key again is no change; a different saved key is never replaced.
  assert.equal((await importIpapiKey('IMPORT_FREE_API_KEY')).imported, true);
  runtime.writeSecret('ipapi', 'differentfixturekey');
  await assert.rejects(importIpapiKey('IMPORT_FREE_API_KEY'), /different local API key/);
  assert.equal(runtime.readSecret('ipapi'), 'differentfixturekey');
  assert.equal(runtime.requests.length, 3);
});

for (const [name, html, response, expected] of [
  ['an unverified page', body('<form><input name="email"><input name="pass" type="password"></form>'), null, /No verified ipapi account page/],
  ['two visible labelled keys', ipapiDashboard('<input name="api_key_secondary" value="otherfixturekey2">'), null, /one visible labelled API key/],
  ['a rejected lookup', ipapiDashboard(), ipapiApi(403, { error: 'forbidden' }), { provider: 'ipapi', imported: false, state: 'key_unverified', httpStatus: 403 }],
  ['an anonymous lookup', ipapiDashboard(), ipapiApi(200, { ...accepted, docs: 'anonymous' }), { provider: 'ipapi', imported: false, state: 'key_unverified', httpStatus: 200 }],
  ['an invalid JSON lookup', ipapiDashboard(), ipapiApi(200, '{'), /invalid JSON/],
]) {
  test(`key import saves nothing after ${name}`, async () => {
    saveAccount('ipapi');
    visit('https://ipapi.is/app/home', html);
    await openAccount('ipapi', 'dashboard');
    runtime.respond = response;
    if (expected instanceof RegExp) await assert.rejects(importIpapiKey('IMPORT_FREE_API_KEY'), expected);
    else assert.deepEqual(await importIpapiKey('IMPORT_FREE_API_KEY'), expected);
    assert.equal(runtime.requests.length, response ? 1 : 0);
    assert.equal(runtime.readSecret('ipapi'), null);
  });
}

test('key import needs its confirmation and the kept ipapi tab', async () => {
  await assert.rejects(importIpapiKey('YES'), /key-import confirmation/);
  await assert.rejects(importIpapiKey('IMPORT_FREE_API_KEY'), /Open the provider page first/);
  assert.deepEqual(runtime.requests, []);
});
