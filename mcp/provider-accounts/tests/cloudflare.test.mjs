import assert from 'node:assert/strict';
import test from 'node:test';
import { cloudflareApiUsable, cloudflareIdentity, intelReadPolicy, usableBeforeMfa } from '../cloudflare-policy.mjs';
import { installOfflineRuntime } from './support/offline-runtime.mjs';
import { SyntheticPage } from './support/synthetic-page.mjs';
const accountId = 'a'.repeat(32), permissionId = 'b'.repeat(32);
const payload = () => ({ name: 'IPQuality Intel Read', policies: [{ effect: 'allow', permission_groups: [{ id: permissionId }], resources: { [`com.cloudflare.api.account.${accountId}`]: '*' } }], condition: {}, not_before: null, expires_on: null });

test('Intel token permits exactly one read permission on the configured account', () => {
  assert.equal(intelReadPolicy(payload(), accountId, permissionId), true);
  for (const change of [p => p.policies.push(p.policies[0]), p => p.policies[0].permission_groups.push({ id: 'c'.repeat(32) }), p => { p.policies[0].resources = { 'com.cloudflare.api.account.*': '*' }; }, p => { p.policies[0].effect = 'deny'; }, p => { p.name = 'Other token'; }, p => { p.policies[0].permission_groups[0].id = 'c'.repeat(32); }]) {
    const value = payload(); change(value); assert.equal(intelReadPolicy(value, accountId, permissionId), false);
  }
});

test('account authentication requires current server success and the saved identity', () => {
  const body = { success: true, result: { email: 'fixture@example.invalid', suspended: false, email_verified: true, two_factor_authentication_enabled: false } };
  assert.deepEqual(cloudflareIdentity(200, body, 'fixture@example.invalid'), { authenticated: true, emailVerified: true, twoFactorEnabled: false, totpConfigured: false });
  assert.equal(cloudflareIdentity(403, body, 'fixture@example.invalid').authenticated, false);
  assert.equal(cloudflareIdentity(200, body, 'different@example.invalid').authenticated, false);
});

test('free API proof needs the exact target and usable context, not merely HTTP 200', () => {
  const body = { success: true, result: [{ ip: '1.1.1.1', belongs_to_ref: { value: 'AS13335' }, risk_types: [] }] };
  assert.equal(cloudflareApiUsable(200, body, '1.1.1.1'), true);
  for (const status of [301, 401, 403, 429, 500]) assert.equal(cloudflareApiUsable(status, body, '1.1.1.1'), false);
  assert.equal(cloudflareApiUsable(200, body, '8.8.8.8'), false);
  assert.equal(cloudflareApiUsable(200, { success: true, result: [] }, '1.1.1.1'), false);
  assert.equal(cloudflareApiUsable(200, { success: true, result: [{ ip: '1.1.1.1' }] }, '1.1.1.1'), false);
  const liveShape = { success: true, result: [{ ip: '1.1.1.1', belongs_to_ref: { value: 13335 }, threat_summary: null }] };
  assert.equal(cloudflareApiUsable(200, liveShape, '1.1.1.1'), true);
  for (const value of [-1, 1.5, 4294967296]) assert.equal(cloudflareApiUsable(200, { success: true, result: [{ ...liveShape.result[0], belongs_to_ref: { value } }] }, '1.1.1.1'), false);
});

test('2FA needs fresh successful API evidence bound to the same token and account', () => {
  const now = Date.parse('2026-09-22T00:00:00Z');
  const proof = { provider: 'cloudflare', usable: true, checkedAt: new Date(now - 1000).toISOString(), keyFingerprint: 'fixture', accountId };
  assert.equal(usableBeforeMfa(proof, 'fixture', accountId, now), true);
  for (const changed of [{ usable: false }, { keyFingerprint: 'different' }, { accountId: 'c'.repeat(32) }, { checkedAt: new Date(now + 1).toISOString() }, { checkedAt: new Date(now - 1800001).toISOString() }]) assert.equal(usableBeforeMfa({ ...proof, ...changed }, 'fixture', accountId, now), false);
});

// Account flows with the shared Chrome, native HTTP, leases and private files
// replaced by the offline runtime; the dashboard is a synthetic page.
const runtime = installOfflineRuntime();
const { closeAccountBrowsers, withSession } = await import('../accounts.mjs');
const { identityOnPage, prepareCloudflareToken, createCloudflareToken, verifyCloudflareApi } = await import('../cloudflare.mjs');
const account = '0123456789abcdef0123456789abcdef', permission = 'fedcba9876543210fedcba9876543210';
const email = 'owner@example.invalid', password = 'synthetic-password-0123456789', token = 'fixture-cloudflare-token-0001';
const createUrl = `https://dash.cloudflare.com/${account}/api-tokens/create`;
const endpoint = `https://dash.cloudflare.com/api/v4/accounts/${account}/tokens`;
const reviewed = () => ({ name: 'IPQuality Intel Read', policies: [{ effect: 'allow', permission_groups: [{ id: permission }], resources: { [`com.cloudflare.api.account.${account}`]: '*' } }], condition: {}, not_before: null, expires_on: null });
const user = (changes = {}) => ({ success: true, result: { email, suspended: false, email_verified: true, two_factor_authentication_enabled: false, totp_configured: false, ...changes } });
const catalog = { success: true, result: [{ id: permission, name: 'Intel Read' }, { id: 'c'.repeat(32), name: 'Intel Write' }] };
const leaks = result => [email, password, token, account].filter(value => JSON.stringify(result).includes(value));
const tokenPage = ({ payload = reviewed(), rows = '', checked = 'false', createButton = '<button>Create token</button>' } = {}) => `<html><body>
  <input type="text" aria-label="Token name"><button>Start from scratch <span>Build a custom permission policy</span></button>
  <input type="text" aria-label="Search for permission groups...">
  <ul><li><span>Zone</span><div role="checkbox" aria-checked="false" aria-label="Read"></div></li>
  <li><span>Intel</span><div role="checkbox" aria-checked="${checked}" aria-label="Read"></div><div role="checkbox" aria-checked="false" aria-label="Edit"></div></li>${rows}</ul>
  <button>Review token</button><button>JSON Payload</button><pre>${JSON.stringify(payload)}</pre>${createButton}</body></html>`;

function saveFixtures({ tokenFile = false } = {}) {
  runtime.writeSecret('cloudflare_account_id', account);
  runtime.writeSecret('accounts/cloudflare/credentials.json', { email, password });
  if (tokenFile) runtime.writeSecret('cloudflare_token', token);
}
// A dashboard tab kept for the flow, as provider_account_open leaves it.
async function keepDashboard(options = {}) {
  const identity = { status: 200, body: user() };
  const tab = runtime.chrome.open(new SyntheticPage({ url: createUrl, html: tokenPage(), request: () => identity, fetch: () => ({ body: catalog }), ...options }));
  await withSession('cloudflare', async () => {});
  return { tab, identity };
}

test.beforeEach(async () => { await closeAccountBrowsers(); runtime.reset(); });

test('identityOnPage reads the kept tab\'s server identity once and binds the saved account', async () => {
  saveFixtures();
  for (const [response, expected] of [
    [{ body: user() }, { authenticated: true, emailVerified: true, twoFactorEnabled: false, totpConfigured: false }],
    [{ body: user({ two_factor_authentication_enabled: true, totp_configured: true }) }, { authenticated: true, emailVerified: true, twoFactorEnabled: true, totpConfigured: true }],
    [{ body: user({ email: 'other@example.invalid' }) }, { authenticated: false, emailVerified: false, twoFactorEnabled: false, totpConfigured: false }],
    [{ contentType: 'text/html', body: JSON.stringify(user()) }, { authenticated: false, emailVerified: false, twoFactorEnabled: false, totpConfigured: false }],
    [{ body: '{' }, { authenticated: false, emailVerified: false, twoFactorEnabled: false, totpConfigured: false }],
    [{ status: 403, body: user() }, { authenticated: false, emailVerified: false, twoFactorEnabled: false, totpConfigured: false }],
  ]) {
    const requests = [];
    const tab = new SyntheticPage({ url: 'https://dash.cloudflare.com/', request: (url, options) => { requests.push([url, options.maxRedirects, options.maxRetries]); return response; } });
    assert.deepEqual(await identityOnPage(tab), expected);
    assert.deepEqual(requests, [['https://dash.cloudflare.com/api/v4/user', 0, 0]]);
  }
  await assert.rejects(identityOnPage(new SyntheticPage({ url: 'https://foreign.invalid/', request: () => assert.fail('foreign request') })), /Untrusted account origin/);
});

test('token preparation fills the reviewed Intel Read policy without submitting it', async () => {
  saveFixtures();
  const tab = runtime.chrome.open(new SyntheticPage({ site: { [createUrl]: { html: tokenPage() } },
    request: () => ({ body: user() }), fetch: () => ({ body: catalog }) }));
  const result = await prepareCloudflareToken();
  assert.deepEqual(result, { provider: 'cloudflare', prepared: true, name: 'IPQuality Intel Read', permission: 'Intel Read',
    resource: 'configured account only', expires: 'no expiration', submitted: false });
  assert.deepEqual(tab.events, [['goto', createUrl], ['fill', 'Token name', 'IPQuality Intel Read'],
    ['click', 'Start from scratch Build a custom permission policy'], ['fill', 'Search for permission groups...', 'Intel'],
    ['click', 'Read checkbox'], ['click', 'Review token'], ['click', 'JSON Payload'],
    ['request', 'https://dash.cloudflare.com/api/v4/user'], ['fetch', `https://dash.cloudflare.com/api/v4/accounts/${account}/tokens/permission_groups`]]);
  assert.deepEqual(runtime.chrome.views.map(view => [view.page, view.lease]), [['retain', 19604]]);
  assert.deepEqual(leaks(result), []);
  // The prepared tab is kept for the confirmed creation; nothing was saved.
  assert.equal(runtime.chrome.kept, tab);
  assert.equal(runtime.readSecret('accounts/cloudflare/token-creation-attempt.json'), null);
});

for (const [name, fixtures, options, expected] of [
  ['a missing account id', () => runtime.removeSecret('cloudflare_account_id'), {}, { code: 'ENOENT' }],
  ['a saved token', () => runtime.writeSecret('cloudflare_token', token), {}, /Inspect the saved token or prior attempt/],
  ['a prior creation attempt', () => runtime.writeSecret('accounts/cloudflare/token-creation-attempt.json', {}), {}, /Inspect the saved token or prior attempt/],
  ['two Intel rows', null, { html: tokenPage({ rows: '<li><span>Intel</span><div role="checkbox" aria-label="Read"></div></li>' }) }, /Permission selection changed/],
  ['a preselected permission', null, { html: tokenPage({ checked: 'true' }) }, /Permission selection changed/],
  ['an unverified account', null, { identity: user({ email_verified: false }) }, /verified account is required/],
  ['a catalog without Intel Read', null, { catalog: { success: true, result: [{ id: permission, name: 'Intel Write' }] } }, /Intel Read permission is unavailable/],
  ['a failed catalog', null, { catalog: catalog, catalogStatus: 403 }, /Intel Read permission is unavailable/],
  ['a broader reviewed policy', null, { html: tokenPage({ payload: { ...reviewed(), policies: [{ ...reviewed().policies[0], resources: { 'com.cloudflare.api.account.*': '*' } }] } }) }, /account-scoped Intel Read policy/],
]) {
  test(`token preparation stops on ${name}`, async () => {
    saveFixtures();
    fixtures?.();
    const tab = runtime.chrome.open(new SyntheticPage({ site: { [createUrl]: { html: options.html || tokenPage() } },
      request: () => ({ body: options.identity || user() }), fetch: () => ({ status: options.catalogStatus, body: options.catalog || catalog }) }));
    await assert.rejects(prepareCloudflareToken(), expected);
    assert.equal(tab.events.some(([action, label]) => action === 'click' && label === 'Create token'), false);
    if (fixtures) assert.deepEqual(tab.events, []);
  });
}

const created = (changes = {}) => () => ({ status: 200, body: { success: true, result: { ...reviewed(), id: 'd'.repeat(32), value: token, ...changes } } });
for (const [name, options, expected] of [
  ['the reviewed policy is submitted once and its token saved privately', { respond: created() },
    { result: { provider: 'cloudflare', created: true, saved: true, permission: 'Intel Read', apiUsabilityVerified: false }, routed: 'continue', saved: token }],
  ['a changed request body is blocked by the route guard', { posted: { ...reviewed(), policies: [{ ...reviewed().policies[0], permission_groups: [{ id: permission }, { id: 'c'.repeat(32) }] }] }, respond: created() },
    { result: { provider: 'cloudflare', state: 'token_creation_unconfirmed', created: false }, routed: 'abort' }],
  ['an HTTP 403 creation answer is unconfirmed', { respond: () => ({ status: 403, body: { success: false } }) },
    { result: { provider: 'cloudflare', state: 'token_creation_unconfirmed', created: false }, routed: 'continue' }],
  ['a token outside the reviewed policy is not saved', { respond: created({ policies: [] }) }, { error: /did not match the reviewed policy/, routed: 'continue' }],
  ['an invalid token value is not saved', { respond: created({ value: 'short' }) }, { error: /did not match the reviewed policy/, routed: 'continue' }],
  ['an oversized creation answer is not read', { respond: () => ({ status: 200, body: ' '.repeat(131073) }) }, { error: /Unexpected token response size/, routed: 'continue' }],
]) {
  test(`token creation: ${name}`, async () => {
    saveFixtures();
    const onClick = async (label, tab) => {
      if (label === 'Create token') await tab.send({ url: endpoint, method: 'POST', postData: JSON.stringify(options.posted || reviewed()) }, options.respond);
    };
    const { tab } = await keepDashboard({ onClick });
    let outcome;
    try { outcome = { result: await createCloudflareToken('CREATE_INTEL_READ_TOKEN') }; } catch (error) { outcome = { error }; }
    if (expected.error) assert.match(outcome.error?.message, expected.error); else assert.deepEqual(outcome.result, expected.result);
    assert.equal(runtime.readSecret('cloudflare_token'), expected.saved ?? null);
    if (expected.saved) assert.equal(runtime.secretMode('cloudflare_token'), 0o600);
    assert.equal(JSON.parse(runtime.readSecret('accounts/cloudflare/token-creation-attempt.json')).permission, 'Intel Read');
    const actions = tab.events.filter(([action]) => ['route', 'click', 'continue', 'abort', 'unroute'].includes(action)).map(([action]) => action);
    assert.deepEqual(actions, ['route', 'click', expected.routed, 'unroute']);
    assert.ok(tab.events.filter(([action]) => ['route', 'continue', 'abort', 'unroute'].includes(action)).every(([, url]) => url === endpoint));
    assert.deepEqual(leaks(outcome.result || {}), []);
    // The receipt refuses any repeat on the same tab.
    await assert.rejects(createCloudflareToken('CREATE_INTEL_READ_TOKEN'), expected.saved ? /local token already exists/ : /already attempted/);
    assert.equal(tab.events.filter(([action, label]) => action === 'click' && label === 'Create token').length, 1);
  });
}

for (const [name, setup, expected] of [
  ['without its confirmation', null, /token creation confirmation/],
  ['without a kept dashboard tab', () => saveFixtures(), /Open the provider page first/],
  ['with a saved token', async () => { saveFixtures({ tokenFile: true }); await keepDashboard(); }, /local token already exists/],
  ['on another account page', async () => { saveFixtures(); await keepDashboard({ url: `https://dash.cloudflare.com/${'e'.repeat(32)}/api-tokens/create` }); }, /this account token review/],
  ['with a disabled create button', async () => { saveFixtures(); await keepDashboard({ html: tokenPage({ createButton: '<button disabled>Create token</button>' }) }); }, /not ready/],
]) {
  test(`token creation stops before a receipt or submission ${name}`, async () => {
    await setup?.();
    await assert.rejects(createCloudflareToken(name.includes('confirmation') ? 'YES' : 'CREATE_INTEL_READ_TOKEN'), expected);
    assert.equal(runtime.readSecret('accounts/cloudflare/token-creation-attempt.json'), null);
    assert.ok((runtime.chrome.kept?.events || []).every(([action]) => !['route', 'click'].includes(action)));
  });
}

const intel = (status, value, contentType = 'application/json') => () => ({ status, contentType, body: Buffer.from(typeof value === 'string' ? value : JSON.stringify(value)) });
test('the free Intel API proof records useful data, not merely HTTP 200, and replaces the previous proof', async () => {
  saveFixtures({ tokenFile: true });
  const { fingerprintSecret } = await import('@myutils/secret-file');
  for (const [response, expected] of [
    [intel(200, { success: true, result: [{ ip: '1.1.1.1', belongs_to_ref: { value: 'AS13335' }, risk_types: [{ name: 'Fixture' }] }] }),
      { usable: true, httpStatus: 200, state: 'free_api_verified', networkContext: true, threatCategories: 1 }],
    [intel(200, { success: true, result: [{ ip: '1.1.1.1', belongs_to_ref: { value: 13335 } }] }),
      { usable: true, httpStatus: 200, state: 'free_api_verified', networkContext: true, threatCategories: null }],
    [intel(403, { success: false, errors: [{ code: 10000, message: token }, { code: 'x' }] }),
      { usable: false, httpStatus: 403, state: 'api_unavailable_or_incomplete', errorCodes: [10000] }],
    [intel(200, JSON.stringify({ success: true, result: [] }), 'text/html'),
      { usable: false, httpStatus: 200, state: 'api_unavailable_or_incomplete', errorCodes: [] }],
  ]) {
    runtime.respond = response;
    const result = await verifyCloudflareApi('VERIFY_FREE_API');
    assert.deepEqual(result, { provider: 'cloudflare', lookupsUsed: 1, ...expected });
    assert.deepEqual(leaks(result), []);
    const proof = JSON.parse(runtime.readSecret('accounts/cloudflare/availability.json'));
    assert.deepEqual({ ...proof, checkedAt: undefined }, { provider: 'cloudflare', usable: expected.usable, checkedAt: undefined, keyFingerprint: fingerprintSecret(token), accountId: account });
    assert.equal(runtime.secretMode('accounts/cloudflare/availability.json'), 0o600);
  }
  assert.equal(runtime.requests.length, 4);
  for (const request of runtime.requests) {
    assert.equal(request.url, `https://api.cloudflare.com/client/v4/accounts/${account}/intel/ip?ipv4=1.1.1.1`);
    assert.deepEqual([request.headers.Authorization, request.maxRedirects], [`Bearer ${token}`, 0]);
  }
  assert.deepEqual(runtime.leases, [19604, 19604, 19604, 19604]);
  assert.deepEqual(runtime.chrome.views, []);
  // Missing confirmation or token stops before any lookup.
  await assert.rejects(verifyCloudflareApi('YES'), /lookup confirmation/);
  runtime.removeSecret('cloudflare_token');
  await assert.rejects(verifyCloudflareApi('VERIFY_FREE_API'), { code: 'ENOENT' });
  assert.equal(runtime.requests.length, 4);
});
