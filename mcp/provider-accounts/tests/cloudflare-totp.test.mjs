import assert from 'node:assert/strict';
import test from 'node:test';
import { inspectTotpUri, verifyTotp } from '@myutils/totp';
import { installOfflineRuntime } from './support/offline-runtime.mjs';
import { SyntheticPage } from './support/synthetic-page.mjs';

// Enrollment and recovery run on synthetic dashboard pages with the shared
// Chrome, native HTTP, leases and private files replaced by the offline runtime.
const runtime = installOfflineRuntime();
const { closeAccountBrowsers, withSession } = await import('../accounts.mjs');
const { verifyCloudflareApi } = await import('../cloudflare.mjs');
const { cloudflareTotpUri, submitCloudflareTotpForm, validateCloudflareRecoveryCodes, enableCloudflareTotp, saveCloudflareRecoveryCodes } = await import('../cloudflare-totp.mjs');

const seed = 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP';
const text = `Configure your authenticator app manually using code:\n${seed}\nNext`;
const email = 'fixture@example.invalid', password = 'synthetic-password-0123456789';
const accountFixture = { email, password };
const account = '0123456789abcdef0123456789abcdef', token = 'fixture-cloudflare-token-0001';
const DASHBOARD = 'https://dash.cloudflare.com/', AUTHENTICATION = 'https://dash.cloudflare.com/profile/access-management/authentication';
const SETUP = `${AUTHENTICATION}/setup`, SECURITY = `${AUTHENTICATION}/two-factor`, RECOVERY = `${AUTHENTICATION}/recovery-codes`;
const codes = Array.from({ length: 8 }, (_, i) => String(100000000 + i * 7919));
const body = content => `<html><body>${content}</body></html>`;
const setupPage = ({ manual = false, form = '<form>', next = '<button>Next</button>' } = {}) => body(`<h1>Set up mobile app authentication</h1>
  <button>Can’t scan the QR code? Follow alternative steps</button>
  <div ${manual ? '' : 'hidden'}><p>Configure your authenticator app manually using code:</p><p>${seed}</p></div>
  ${form}<input name="password" type="password"><input name="google_authenticator_code" type="text">${next}</form>`);
const securityPage = (adds = 1) => body(`<h1>Two-factor authentication</h1>
  <section><div><h2>Mobile App Authentication</h2><p>Use an authenticator app.</p></div>${'<button>Add</button>'.repeat(adds)}</section>
  <section><h2>Security Keys</h2><button>Add</button></section>`);
const codesPage = (values = codes, lists = 1) => body(`<h1>Save your recovery codes</h1>
  ${`<div class="columns-2">${values.map(code => `<div> ${code} </div>`).join('')}</div>`.repeat(lists)}<button>Download</button><button>Next</button>`);
const passwordPage = (form = '<form>') => body(`<h1>Recovery codes</h1>${form}<input name="password" type="password"><button>Next</button></form>`);
const user = (changes = {}) => ({ success: true, result: { email, suspended: false, email_verified: true, two_factor_authentication_enabled: false, totp_configured: false, ...changes } });
const enabled = { two_factor_authentication_enabled: true, totp_configured: true };
const leaks = result => [seed, email, password, token, account, ...codes].filter(value => JSON.stringify(result).includes(value));
const clicks = tab => tab.events.filter(([action]) => action === 'click').map(([, label]) => label);
const intel = status => () => ({ status, contentType: 'application/json',
  body: Buffer.from(JSON.stringify({ success: status === 200, result: [{ ip: '1.1.1.1', belongs_to_ref: { value: 'AS13335' }, risk_types: [] }] })) });

test.beforeEach(async () => { await closeAccountBrowsers(); runtime.reset(); });

// The saved account and token with the API proof that verifyCloudflareApi writes.
async function provenAccount(status = 200) {
  runtime.writeSecret('cloudflare_account_id', account);
  runtime.writeSecret('cloudflare_token', token);
  runtime.writeSecret('accounts/cloudflare/credentials.json', accountFixture);
  runtime.respond = intel(status);
  await verifyCloudflareApi('VERIFY_FREE_API');
  runtime.respond = null;
}
// A kept dashboard tab whose /api/v4/user answers `identity`.
async function keepTab({ url = DASHBOARD, html = body('<h1>Account Home</h1>'), identity = user(), site = {}, onClick } = {}) {
  const state = { identity, requests: 0 };
  const tab = runtime.chrome.open(new SyntheticPage({ url, html, site, onClick: onClick && ((...args) => onClick(state, ...args)),
    request: () => { state.requests++; return { body: state.identity }; } }));
  await withSession('cloudflare', async () => {});
  return { tab, state };
}

test('text-only setup accepts one exact labelled seed and binds its issuer/account', () => {
  const uri = cloudflareTotpUri(text, email);
  assert.equal(inspectTotpUri(uri).digits, 6);
  assert.equal(new URL(uri).searchParams.get('issuer'), 'Cloudflare');
  assert.equal(decodeURIComponent(new URL(uri).pathname), '/Cloudflare:fixture@example.invalid');
  for (const invalid of [seed, text + '\n' + text, text.replace(seed, seed + 'A'), text.replace(seed, 'too-short')]) assert.throws(() => cloudflareTotpUri(invalid, email));
  for (const identity of [undefined, 'no-at-sign', 'two words@example.invalid']) assert.throws(() => cloudflareTotpUri(text, identity), /Invalid account identity/);
});

for (const [name, url, html, expected, reservations] of [
  ['a foreign origin', 'https://foreign.invalid/profile/access-management/authentication/setup', setupPage(), /Untrusted account origin/, 0],
  ['another dashboard page', `${AUTHENTICATION}/two-factor`, setupPage(), /Expected Cloudflare TOTP setup/, 0],
  ['a form with an action', SETUP, setupPage({ form: '<form action="/changed">' }), /setup form changed/, 0],
  ['a form with a method', SETUP, setupPage({ form: '<form method="post">' }), /setup form changed/, 0],
  ['two setup forms', SETUP, setupPage() + setupPage(), /setup form changed/, 0],
  ['a disabled Next button', SETUP, setupPage({ next: '<button disabled>Next</button>' }), /not ready/, 0],
  ['an existing enrollment reservation', SETUP, setupPage(), /already reserved/, 1],
]) {
  test(`TOTP submission stops before reading a code, filling or submitting on ${name}`, async () => {
    const uri = cloudflareTotpUri(text, email);
    const tab = new SyntheticPage({ url, html });
    let reserved = 0;
    await assert.rejects(submitCloudflareTotpForm(tab, accountFixture, uri, async () => { reserved++; throw new Error('already reserved'); }), expected);
    assert.equal(reserved, reservations);
    assert.deepEqual(tab.events, []);
  });
}

test('2FA enrollment saves the textual seed and its receipt before one code/password submission', async () => {
  await provenAccount();
  const proof = JSON.parse(runtime.readSecret('accounts/cloudflare/availability.json'));
  const savedBeforeSubmit = [];
  const { tab, state } = await keepTab({ site: { [SECURITY]: { html: securityPage() } }, onClick: (state, label, current) => {
    if (label === 'Add') current.show(SETUP, setupPage());
    if (label.startsWith('Can’t scan')) current.show(SETUP, setupPage({ manual: true }));
    if (label === 'Next') {
      savedBeforeSubmit.push(runtime.readSecret('accounts/cloudflare/totp-uri') !== null, runtime.readSecret('accounts/cloudflare/totp-enrollment-attempt.json') !== null);
      Object.assign(state.identity.result, enabled);
      current.show(RECOVERY, codesPage());
    }
  } });
  const result = await enableCloudflareTotp('ENABLE_TOTP');
  assert.deepEqual(result, { provider: 'cloudflare', enabled: true, seedSaved: true, recoverySaved: false, state: 'totp_enabled_recovery_pending' });
  assert.deepEqual(leaks(result), []);
  const uri = runtime.readSecret('accounts/cloudflare/totp-uri');
  assert.equal(uri, cloudflareTotpUri(text, email));
  assert.equal(runtime.secretMode('accounts/cloudflare/totp-uri'), 0o600);
  assert.equal(JSON.parse(runtime.readSecret('accounts/cloudflare/totp-enrollment-attempt.json')).apiVerifiedAt, proof.checkedAt);
  assert.deepEqual(savedBeforeSubmit, [true, true]);
  assert.deepEqual(clicks(tab), ['Add', 'Can’t scan the QR code? Follow alternative steps', 'Next']);
  const fills = tab.events.filter(([action]) => action === 'fill');
  assert.deepEqual(fills.map(([, field]) => field), ['password', 'google_authenticator_code']);
  assert.equal(fills[0][2], password);
  assert.equal(verifyTotp(uri, fills[1][2], { window: 1 }), true);
  assert.deepEqual(tab.events.filter(([action]) => action === 'goto'), [['goto', SECURITY]]);
  assert.equal(state.requests, 2);
});

test('an enrollment the server does not confirm stays unconfirmed and is never repeated', async () => {
  await provenAccount();
  const { tab } = await keepTab({ url: SETUP, html: setupPage({ manual: true }) });
  assert.deepEqual(await enableCloudflareTotp('ENABLE_TOTP'),
    { provider: 'cloudflare', enabled: false, seedSaved: true, recoverySaved: false, state: 'enrollment_unconfirmed' });
  assert.deepEqual(clicks(tab), ['Next']);
  await assert.rejects(enableCloudflareTotp('ENABLE_TOTP'), /Inspect the prior enrollment/);
  assert.deepEqual(clicks(tab), ['Next']);
});

test('an existing authenticator is preserved without navigation', async () => {
  await provenAccount();
  const { tab } = await keepTab({ identity: user(enabled) });
  assert.deepEqual(await enableCloudflareTotp('ENABLE_TOTP'), { provider: 'cloudflare', enabled: true, changed: false, recoverySaved: false });
  runtime.writeSecret('accounts/cloudflare/recovery-codes.json', { savedAt: '2026-01-01T00:00:00.000Z', codes });
  assert.equal((await enableCloudflareTotp('ENABLE_TOTP')).recoverySaved, true);
  // Only the two identity reads; no navigation, fill or click.
  assert.deepEqual(tab.events.map(([action]) => action), ['request', 'request']);
});

const otherSeed = `otpauth://totp/Cloudflare%3A${encodeURIComponent(email)}?secret=${'A'.repeat(32)}&issuer=Cloudflare&algorithm=SHA1&digits=6&period=30`;
for (const [name, setup, expected, browser] of [
  ['without its confirmation', null, /2FA setup confirmation/, false],
  ['without an API proof', async () => { await provenAccount(); runtime.removeSecret('accounts/cloudflare/availability.json'); }, { code: 'ENOENT' }, false],
  ['after an unusable API proof', () => provenAccount(403), /Verify useful free API access before 2FA/, false],
  ['after a stale API proof', async () => {
    await provenAccount();
    const proof = JSON.parse(runtime.readSecret('accounts/cloudflare/availability.json'));
    runtime.writeSecret('accounts/cloudflare/availability.json', { ...proof, checkedAt: new Date(Date.now() - 31 * 60_000).toISOString() });
  }, /Verify useful free API access before 2FA/, false],
  ['after the saved token changed', async () => { await provenAccount(); runtime.writeSecret('cloudflare_token', 'fixture-cloudflare-token-0002'); }, /Verify useful free API access before 2FA/, false],
  ['without a kept dashboard tab', () => provenAccount(), /Open the provider page first/, false],
  ['for an unverified account', async () => { await provenAccount(); await keepTab({ identity: user({ email_verified: false }) }); }, /Expected the verified account/, true],
  ['after a prior enrollment attempt', async () => { await provenAccount(); runtime.writeSecret('accounts/cloudflare/totp-enrollment-attempt.json', {}); await keepTab(); }, /Inspect the prior enrollment/, true],
  ['with two mobile app controls', async () => { await provenAccount(); await keepTab({ site: { [SECURITY]: { html: securityPage(2) } } }); }, /one mobile app enrollment control/, true],
  ['with a different saved seed', async () => {
    await provenAccount();
    runtime.writeSecret('accounts/cloudflare/totp-uri', otherSeed);
    await keepTab({ url: SETUP, html: setupPage({ manual: true }) });
  }, /different local authenticator seed/, true],
]) {
  test(`2FA enrollment stops before any submission ${name}`, async () => {
    await setup?.();
    const opened = runtime.chrome.views.length;
    await assert.rejects(enableCloudflareTotp(name.includes('confirmation') ? 'YES' : 'ENABLE_TOTP'), expected);
    assert.equal(runtime.chrome.views.length, opened + (browser ? 1 : 0));
    assert.ok((runtime.chrome.kept?.events || []).every(([action]) => !['fill', 'click'].includes(action)));
    assert.equal(runtime.readSecret('accounts/cloudflare/totp-uri'), name.includes('seed') ? otherSeed : null);
    if (!name.includes('prior')) assert.equal(runtime.readSecret('accounts/cloudflare/totp-enrollment-attempt.json'), null);
  });
}

test('initial recovery storage requires exactly eight distinct codes with the observed format', () => {
  assert.equal(validateCloudflareRecoveryCodes(codes), true);
  for (const invalid of [codes.slice(1), [...codes, '100000009'], [...codes.slice(1), codes[1]], ['1234-5678', ...codes.slice(1)], 'not-a-list', [...codes.slice(1), 123456789]]) {
    assert.equal(validateCloudflareRecoveryCodes(invalid), false);
  }
});

test('recovery codes behind a password are saved privately once and acknowledged', async () => {
  runtime.writeSecret('accounts/cloudflare/credentials.json', accountFixture);
  const { tab } = await keepTab({ url: RECOVERY, html: passwordPage(), identity: user(enabled), onClick: (state, label, current) => {
    if (label === 'Next' && current.events.filter(([action]) => action === 'click').length === 1) current.show(RECOVERY, codesPage());
  } });
  const result = await saveCloudflareRecoveryCodes('SAVE_RECOVERY_CODES');
  assert.deepEqual(result, { provider: 'cloudflare', saved: true, codeCount: 8, changed: true });
  assert.deepEqual(leaks(result), []);
  assert.deepEqual(JSON.parse(runtime.readSecret('accounts/cloudflare/recovery-codes.json')).codes, codes);
  assert.equal(runtime.secretMode('accounts/cloudflare/recovery-codes.json'), 0o600);
  assert.notEqual(runtime.readSecret('accounts/cloudflare/recovery-view-attempt.json'), null);
  assert.deepEqual(tab.events.filter(([action]) => action === 'fill'), [['fill', 'password', password]]);
  assert.deepEqual(clicks(tab), ['Next', 'Next']);
  // Saved codes are reported again without touching the page.
  const actions = () => tab.events.filter(([action]) => action !== 'request').length;
  const events = actions();
  assert.deepEqual(await saveCloudflareRecoveryCodes('SAVE_RECOVERY_CODES'), { provider: 'cloudflare', saved: true, codeCount: 8, changed: false });
  assert.equal(actions(), events);
});

test('recovery codes already on the page are saved without a password view', async () => {
  runtime.writeSecret('accounts/cloudflare/credentials.json', accountFixture);
  const { tab } = await keepTab({ url: RECOVERY, html: codesPage(), identity: user(enabled) });
  assert.deepEqual(await saveCloudflareRecoveryCodes('SAVE_RECOVERY_CODES'), { provider: 'cloudflare', saved: true, codeCount: 8, changed: true });
  assert.deepEqual(clicks(tab), ['Next']);
  assert.equal(runtime.readSecret('accounts/cloudflare/recovery-view-attempt.json'), null);
});

for (const [name, options, expected] of [
  ['without its confirmation', null, /recovery-code storage confirmation/],
  ['without an enabled authenticator', { identity: user() }, /Expected the enabled Cloudflare authenticator/],
  ['with unexpected saved data', { saved: { codes: codes.slice(1) } }, /Unexpected saved recovery data/],
  ['on another page', { url: SETUP }, /Open the initial recovery page/],
  ['after a prior recovery request', { receipt: true }, /Inspect the previous recovery request/],
  ['with a changed password form', { html: passwordPage('<form action="/changed">') }, /Recovery form changed/],
  ['with two code lists', { html: codesPage(codes, 2) }, /Expected one recovery-code list/],
  ['with seven codes', { html: codesPage(codes.slice(1)) }, /Recovery-code layout changed/],
]) {
  test(`recovery-code storage stops ${name}`, async () => {
    runtime.writeSecret('accounts/cloudflare/credentials.json', accountFixture);
    if (options?.saved) runtime.writeSecret('accounts/cloudflare/recovery-codes.json', options.saved);
    if (options?.receipt) runtime.writeSecret('accounts/cloudflare/recovery-view-attempt.json', {});
    const kept = options && await keepTab({ url: options.url || RECOVERY, html: options.html || passwordPage(), identity: options.identity || user(enabled) });
    await assert.rejects(saveCloudflareRecoveryCodes(options ? 'SAVE_RECOVERY_CODES' : 'YES'), expected);
    assert.deepEqual(kept?.tab.events.filter(([action]) => ['fill', 'click'].includes(action)) || [], []);
    if (!options?.saved) assert.equal(runtime.readSecret('accounts/cloudflare/recovery-codes.json'), null);
    if (!options?.receipt) assert.equal(runtime.readSecret('accounts/cloudflare/recovery-view-attempt.json'), null);
  });
}
