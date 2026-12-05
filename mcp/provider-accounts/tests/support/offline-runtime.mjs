// Offline runtime for tests that reach the MCP's page and private-file entries.
// Module resolution hooks replace the shared Chrome, native verification input,
// native HTTP and the loopback lease with in-process fixtures, and map every
// private-file call under the project's secrets directory into a fresh temporary
// directory. A path outside that directory, an unscheduled page or an unexpected
// HTTP request fails the test; no profile, Chrome, account, key or network is used.
import { registerHooks } from 'node:module';
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// The project-private directory that accounts.mjs, abuseipdb.mjs and ipdata.mjs use.
export const PROJECT_SECRETS = fileURLToPath(new URL('../../../../secrets', import.meta.url));

const runtime = () => 'globalThis.__offlineRuntime';
const replaced = {
  '@myutils/web-text/dedicated-chrome': `
    export const withDedicatedChrome = (...args) => ${runtime()}.chrome.use(...args);
    export const releaseDedicatedChromePages = () => ${runtime()}.chrome.release();`,
  '@myutils/web-text/shared-chrome': `
    export const sharedChromeRuntime = options => ({ synthetic: 'shared-chrome', chromium: typeof options?.chromium?.launch === 'function' });
    export const readSharedChromeCookies = (...args) => ${runtime()}.sharedChrome.readCookies(...args);
    export const writeSharedChromeCookies = (...args) => ${runtime()}.sharedChrome.writeCookies(...args);
    export const readSharedChromeLocalStorage = (...args) => ${runtime()}.sharedChrome.readLocalStorage(...args);`,
  '@myutils/web-text/verification/activation': `
    export const inspectNativeVerification = (...args) => ${runtime()}.activate(...args);`,
};
// Real modules with one effectful export replaced; everything else is the real code.
const wrapped = {
  '@myutils/secret-file': real => `import * as real from ${real}; export * from ${real};
    const map = file => ${runtime()}.secretPath(file);
    export const inspectPrivateSecretFile = (file, ...rest) => real.inspectPrivateSecretFile(map(file), ...rest);
    export const readPrivateSecretFile = (file, ...rest) => real.readPrivateSecretFile(map(file), ...rest);
    export const writePrivateSecretFile = (file, ...rest) => real.writePrivateSecretFile(map(file), ...rest);
    export const inspectPrivateTwoLineSecretBundle = (file, ...rest) => real.inspectPrivateTwoLineSecretBundle(map(file), ...rest);
    export const readPrivateTwoLineSecretBundle = (file, ...rest) => real.readPrivateTwoLineSecretBundle(map(file), ...rest);`,
  '@myutils/http-read': real => `export * from ${real};
    export const requestHttpRead = (...args) => ${runtime()}.http(...args);`,
  '@myutils/browser-session': real => `export * from ${real};
    export const withLoopbackOperationLease = (...args) => ${runtime()}.lease(...args);`,
  // A fresh code without waiting for the next 30-second window.
  '@myutils/totp': real => `import * as real from ${real}; export * from ${real};
    export const generateFreshTotp = async (uri, { minRemainingMs, ...options } = {}) => real.generateTotp(uri, options);`,
};
const dataUrl = source => `data:text/javascript,${encodeURIComponent(source)}`;

const chromeUnavailable = () => { throw Object.assign(Error('CHROME_START_UNAVAILABLE: synthetic'), { code: 'CHROME_START_UNAVAILABLE' }); };

export function installOfflineRuntime({ secretsDir } = {}) {
  if (globalThis.__offlineRuntime) return globalThis.__offlineRuntime;
  const owned = !secretsDir;
  const root = secretsDir || mkdtempSync(path.join(realpathSync(tmpdir()), 'provider-accounts-test-'));
  const state = {
    secretsDir: root,
    secretAccess: [],
    secretPath(file) {
      if (typeof file !== 'string' || !(file === PROJECT_SECRETS || file.startsWith(PROJECT_SECRETS + path.sep))) {
        throw Error('The offline runtime refused a private path outside the project secrets.');
      }
      const relative = path.relative(PROJECT_SECRETS, file);
      state.secretAccess.push(relative);
      return path.join(root, relative);
    },
    leases: [],
    activeLease: null,
    async lease(options, operation) {
      state.leases.push(options.port);
      state.activeLease = options.port;
      try { return await operation(); } finally { state.activeLease = null; }
    },
    chrome: {
      views: [], scheduled: [], kept: null, releases: 0,
      open(page) { state.chrome.scheduled.push(page); return page; },
      async use(chromeRuntime, view, operation) {
        state.chrome.views.push({ ...view, runtime: chromeRuntime, lease: state.activeLease });
        let page;
        if (view.page === 'current') {
          if (!state.chrome.kept) throw Object.assign(Error('no kept DOM tab'), { code: 'DOM_PAGE_NOT_KEPT' });
          page = state.chrome.kept;
        } else {
          page = state.chrome.scheduled.shift();
          if (!page) throw Error('The test scheduled no synthetic page for this browser call.');
        }
        const result = await operation({ synthetic: 'session' }, page);
        if (view.page === 'retain' && view.window === 'hidden') state.chrome.kept = page;
        return result;
      },
      async release() { state.chrome.releases++; state.chrome.kept = null; },
    },
    sharedChrome: { calls: [],
      readCookies: async (...args) => { state.sharedChrome.calls.push(['cookies', ...args]); chromeUnavailable(); },
      writeCookies: async () => chromeUnavailable(),
      readLocalStorage: async (...args) => { state.sharedChrome.calls.push(['storage', ...args]); chromeUnavailable(); } },
    activations: 0,
    // One native activation attempt; a page may clear its own check in response.
    async activate(page, activation) {
      state.activations++;
      activation.attempted = true;
      activation.clicked = Boolean(page.clearChallenge?.());
    },
    requests: [],
    respond: null,
    async http(options) {
      state.requests.push(options);
      if (!state.respond) throw Error('Unexpected network request in an offline test.');
      return state.respond(options);
    },
    // Private-file fixtures, written with the owner-only modes the real files use.
    writeSecret(relative, content) {
      const file = path.join(root, relative);
      mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
      writeFileSync(file, typeof content === 'string' ? content : JSON.stringify(content), { mode: 0o600 });
    },
    // The saved value without the file's terminal newline, or null when absent.
    readSecret(relative) {
      const file = path.join(root, relative);
      return existsSync(file) ? readFileSync(file, 'utf8').trim() : null;
    },
    secretMode(relative) { return statSync(path.join(root, relative)).mode & 0o777; },
    removeSecret(relative) { rmSync(path.join(root, relative), { force: true, recursive: true }); },
    reset() {
      rmSync(root, { recursive: true, force: true });
      mkdirSync(root, { mode: 0o700 });
      Object.assign(state, { secretAccess: [], leases: [], requests: [], respond: null, activations: 0 });
      Object.assign(state.chrome, { views: [], scheduled: [] });
      state.sharedChrome.calls = [];
    },
    cleanup() { if (owned) rmSync(root, { recursive: true, force: true }); },
  };
  globalThis.__offlineRuntime = state;
  registerHooks({ resolve(specifier, context, next) {
    if (Object.hasOwn(replaced, specifier)) return { url: dataUrl(replaced[specifier]), shortCircuit: true };
    if (Object.hasOwn(wrapped, specifier)) {
      return { url: dataUrl(wrapped[specifier](JSON.stringify(next(specifier, context).url))), shortCircuit: true };
    }
    return next(specifier, context);
  } });
  if (owned) process.once('exit', () => state.cleanup());
  return state;
}

// Run a page callback in this realm with page globals defined for its duration,
// so coverage and assertions apply to the real callback rather than a copy.
export function withGlobals(values, operation) {
  const saved = Object.keys(values).map(name => [name, Object.getOwnPropertyDescriptor(globalThis, name)]);
  for (const [name, value] of Object.entries(values)) Object.defineProperty(globalThis, name, { value, configurable: true, writable: true });
  try { return operation(); } finally {
    for (const [name, descriptor] of saved) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor); else delete globalThis[name];
    }
  }
}
