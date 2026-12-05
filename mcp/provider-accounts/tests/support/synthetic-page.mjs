// A synthetic page with the small Playwright surface the account flows use,
// over a static HTML fixture parsed with htmlparser2. Locators resolve CSS
// selectors, roles and text against that document; page callbacks run in this
// realm with `document`/`location` defined (see withGlobals). Every fill, click,
// navigation and browser-context request is recorded for assertions.
import { parseDocument, DomUtils } from 'htmlparser2';
import { withGlobals } from './offline-runtime.mjs';

const BLOCK = new Set(['address', 'article', 'aside', 'blockquote', 'body', 'dd', 'div', 'dl', 'dt', 'fieldset', 'figure',
  'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section', 'table', 'tr', 'ul']);
const isTag = node => node?.type === 'tag';
const normalize = text => text.replace(/\s+/g, ' ').trim();

function visible(node) {
  for (let current = node; current && current.type !== 'root'; current = current.parent) {
    if (!isTag(current)) continue;
    if (current.name === 'template' || current.attribs.hidden !== undefined || /display:\s*none/.test(current.attribs.style || '')) return false;
    if (current.name === 'input' && current.attribs.type === 'hidden') return false;
  }
  return true;
}

function innerText(node) {
  const parts = [];
  const walk = current => {
    if (current.type === 'text') { parts.push(current.data.replace(/\s+/g, ' ')); return; }
    if (!isTag(current) && current.type !== 'root') return;
    if (isTag(current) && !visible(current)) return;
    if (current.name === 'br') { parts.push('\n'); return; }
    const block = BLOCK.has(current.name);
    if (block) parts.push('\n');
    for (const child of current.children) walk(child);
    if (block) parts.push('\n');
  };
  walk(node);
  return parts.join('').split('\n').map(line => line.trim()).filter(Boolean).join('\n');
}

// CSS subset: selector lists, descendant/child combinators, tag, *, #id, .class,
// [attr], [attr=v], [attr*=v], [attr^=v], [attr$=v], :scope and Playwright's :visible.
function parseSelector(text) {
  return text.split(/,(?![^[]*\])/).map(complex => {
    const parts = [];
    let combinator = ' ';
    for (const token of complex.trim().split(/\s*(>)\s*|\s+(?![^[]*\])/).filter(Boolean)) {
      if (token === '>') { combinator = '>'; continue; }
      const compound = { attributes: [], classes: [] };
      const pattern = /^(\*|[a-zA-Z][\w-]*)|#([\w-]+)|\.([\w-]+)|\[([\w-]+)(?:([*^$]?=)(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\]|:(scope|visible)/y;
      let index = 0;
      while (index < token.length) {
        pattern.lastIndex = index;
        const match = pattern.exec(token);
        if (!match || (match[1] && index !== 0)) throw Error(`Unsupported synthetic selector: ${text}`);
        if (match[1] && match[1] !== '*') compound.tag = match[1].toLowerCase();
        if (match[2]) compound.id = match[2];
        if (match[3]) compound.classes.push(match[3]);
        if (match[4]) compound.attributes.push([match[4], match[5], match[6] ?? match[7] ?? match[8]]);
        if (match[9] === 'scope') compound.scope = true;
        if (match[9] === 'visible') compound.visible = true;
        index = pattern.lastIndex;
      }
      parts.push({ combinator, compound });
      combinator = ' ';
    }
    return parts;
  });
}

function matchesCompound(node, compound, scope) {
  if (compound.scope) return node === scope;
  if (!isTag(node)) return false;
  if (compound.tag && node.name !== compound.tag) return false;
  if (compound.id && node.attribs.id !== compound.id) return false;
  const classes = (node.attribs.class || '').split(/\s+/);
  if (!compound.classes.every(name => classes.includes(name))) return false;
  if (compound.visible && !visible(node)) return false;
  return compound.attributes.every(([name, operator, expected]) => {
    const value = node.attribs[name];
    if (value === undefined) return false;
    if (!operator) return true;
    return operator === '=' ? value === expected : operator === '*=' ? value.includes(expected)
      : operator === '^=' ? value.startsWith(expected) : value.endsWith(expected);
  });
}

function matchesComplex(node, parts, index, scope) {
  if (!matchesCompound(node, parts[index].compound, scope)) return false;
  if (index === 0) return true;
  if (parts[index].combinator === '>') return !!node.parent && matchesComplex(node.parent, parts, index - 1, scope);
  for (let parent = node.parent; parent; parent = parent.parent) if (matchesComplex(parent, parts, index - 1, scope)) return true;
  return false;
}

export function querySelectorAll(root, selector) {
  const ancestor = /^xpath=ancestor::\*\[\.\/\/(\w+)\]\[1\]$/.exec(selector);
  if (ancestor) {
    for (let parent = root.parent; parent; parent = parent.parent) {
      if (isTag(parent) && DomUtils.findOne(child => child.name === ancestor[1], parent.children)) return [parent];
    }
    return [];
  }
  if (selector.startsWith('xpath=')) throw Error(`Unsupported synthetic selector: ${selector}`);
  const complexes = parseSelector(selector);
  return DomUtils.findAll(() => true, root.children).filter(node => complexes.some(parts => matchesComplex(node, parts, parts.length - 1, root)));
}

function role(node) {
  if (node.attribs.role) return node.attribs.role;
  const type = (node.attribs.type || 'text').toLowerCase();
  if (node.name === 'button' || (node.name === 'input' && ['button', 'submit', 'reset'].includes(type))) return 'button';
  if (node.name === 'input' && ['checkbox', 'radio'].includes(type)) return type;
  if ((node.name === 'input' && ['text', 'email', 'search', 'tel', 'url'].includes(type)) || node.name === 'textarea') return 'textbox';
  if (node.name === 'a' && node.attribs.href !== undefined) return 'link';
  return null;
}
const accessibleName = node => normalize(node.attribs['aria-label'] ?? node.attribs.placeholder ?? DomUtils.textContent(node));
const nameMatches = (actual, expected, exact) => expected === undefined ? true : expected instanceof RegExp ? expected.test(actual)
  : exact ? actual === expected : actual.toLowerCase().includes(expected.toLowerCase());

// Smallest visible elements whose own text matches, as Playwright's text engine does.
function byText(root, text, exact) {
  const candidates = DomUtils.findAll(node => !['script', 'style'].includes(node.name) && visible(node) &&
    nameMatches(normalize(DomUtils.textContent(node)), text, exact), root.children);
  return candidates.filter(node => !candidates.some(other => other !== node && DomUtils.findOne(child => child === other, node.children)));
}

export class SyntheticLocator {
  constructor(page, query, description) { Object.assign(this, { page, query, description }); }
  nodes() { return this.query(this.page.document); }
  one(action) {
    const nodes = this.nodes();
    if (nodes.length !== 1) throw Error(`synthetic ${action}: ${this.description} matched ${nodes.length} elements`);
    return nodes[0];
  }
  chain(query, description) { return new SyntheticLocator(this.page, root => unique(this.query(root).flatMap(query)), `${this.description} >> ${description}`); }
  locator(selector) { return this.chain(node => querySelectorAll(node, selector), selector); }
  getByRole(name, options = {}) { return this.chain(node => byRole(node, name, options), `role=${name}[${options.name}]`); }
  getByText(text, options = {}) { return this.chain(node => byText(node, text, options.exact), `text=${text}`); }
  filter({ has, hasText } = {}) {
    return new SyntheticLocator(this.page, root => this.query(root).filter(node =>
      (!has || has.query(node).length > 0) && (hasText === undefined || nameMatches(normalize(DomUtils.textContent(node)), hasText, false))),
    `${this.description} >> filter`);
  }
  async count() { return this.nodes().length; }
  async getAttribute(name) { return this.one('getAttribute').attribs[name] ?? null; }
  async isEnabled() { return this.one('isEnabled').attribs.disabled === undefined; }
  async isVisible() { const nodes = this.nodes(); if (nodes.length > 1) this.one('isVisible'); return nodes.length === 1 && visible(nodes[0]); }
  async waitFor() { if (!this.nodes().some(visible)) throw Error(`Timeout: ${this.description} is not visible`); }
  async innerText() { return innerText(this.one('innerText')); }
  async allTextContents() { return this.nodes().map(node => DomUtils.textContent(node)); }
  async evaluateAll(callback, argument) { return callback(this.nodes().map(node => this.page.element(node)), argument); }
  async evaluate(callback, argument) { return callback(this.page.element(this.one('evaluate')), argument); }
  async fill(value) {
    const node = this.one('fill');
    if (!['input', 'textarea'].includes(node.name) || node.attribs.disabled !== undefined) throw Error('synthetic fill: not an editable field');
    this.page.events.push(['fill', node.attribs.name || node.attribs.id || accessibleName(node), value]);
    node.attribs.value = value;
  }
  async selectOption(value) {
    const node = this.one('selectOption');
    this.page.events.push(['select', node.attribs.name, value]);
    node.attribs.value = value;
  }
  async click() {
    const node = this.one('click');
    if (node.attribs.disabled !== undefined) throw Error('synthetic click: element is disabled');
    const name = role(node) === 'checkbox' ? `${accessibleName(node)} checkbox` : accessibleName(node);
    this.page.events.push(['click', name]);
    await this.page.dispatchClick(name, node);
  }
}

function byRole(root, name, { name: label, exact } = {}) {
  return DomUtils.findAll(node => role(node) === name && visible(node) && nameMatches(accessibleName(node), label, exact), root.children);
}
const unique = nodes => [...new Set(nodes)];

export class SyntheticPage {
  // `site` maps URLs to { status, html } or a function returning one; `onClick`
  // reacts to a clicked control's accessible name; `request` answers browser-context GETs.
  constructor({ url = 'about:blank', html = '', site = {}, onClick, request, fetch, challenge } = {}) {
    Object.assign(this, { site, onClick, requestHandler: request, fetchHandler: fetch, challenge, events: [], routes: [], waiters: [], wrappers: new Map() });
    this.show(url, html);
  }
  show(url, html) {
    this.currentUrl = url;
    this.document = parseDocument(html);
    this.wrappers = new Map();
  }
  url() { return this.currentUrl; }
  async goto(url) {
    this.events.push(['goto', url]);
    const entry = typeof this.site[url] === 'function' ? this.site[url](this) : this.site[url];
    if (!entry) throw Error(`synthetic navigation to an unexpected URL: ${url}`);
    this.show(entry.url || url, entry.html || '');
    if (entry.challenge !== undefined) this.challenge = entry.challenge;
    return entry.status === null ? null : { status: () => entry.status ?? 200 };
  }
  clearChallenge() { if (!this.challenge?.clears) return false; this.challenge = null; return true; }
  locator(selector) { return new SyntheticLocator(this, root => querySelectorAll(root, selector), selector); }
  getByRole(name, options = {}) { return new SyntheticLocator(this, root => byRole(root, name, options), `role=${name}[${options.name}]`); }
  getByText(text, options = {}) { return new SyntheticLocator(this, root => byText(root, text, options.exact), `text=${text}`); }
  element(node) {
    if (!node) return null;
    if (!this.wrappers.has(node)) {
      const page = this;
      const type = () => node.name === 'input' ? (node.attribs.type || 'text').toLowerCase() : node.name === 'button' ? (node.attribs.type || 'submit') : node.name === 'select' ? 'select-one' : undefined;
      this.wrappers.set(node, {
        node,
        get tagName() { return node.name.toUpperCase(); },
        get type() { return type(); },
        get name() { return node.attribs.name ?? ''; },
        get id() { return node.attribs.id ?? ''; },
        get value() { return node.attribs.value ?? ''; },
        get href() { return node.attribs.href === undefined ? '' : new URL(node.attribs.href, page.url()).href; },
        get method() { return (node.attribs.method || 'get').toLowerCase(); },
        get innerText() { return innerText(node); },
        get textContent() { return DomUtils.textContent(node); },
        getAttribute: name => node.attribs[name] ?? null,
        getClientRects: () => visible(node) ? [{ width: 1, height: 1 }] : [],
        querySelector: selector => page.element(querySelectorAll(node, selector)[0]),
        querySelectorAll: selector => querySelectorAll(node, selector).map(child => page.element(child)),
      });
    }
    return this.wrappers.get(node);
  }
  globals() {
    const page = this, url = new URL(this.currentUrl);
    const body = DomUtils.findOne(node => node.name === 'body', this.document.children) || this.document;
    const challenge = this.challenge;
    return {
      document: {
        get title() { return challenge?.title ?? (DomUtils.findOne(node => node.name === 'title', page.document.children)?.children[0]?.data || ''); },
        body: { ...page.element(body.type === 'root' ? null : body), get innerText() { return [challenge?.text, innerText(body)].filter(Boolean).join('\n'); } },
        querySelector: selector => page.element(querySelectorAll(page.document, selector)[0]),
        querySelectorAll: selector => querySelectorAll(page.document, selector).map(node => page.element(node)),
      },
      location: { href: url.href, origin: url.origin, pathname: url.pathname },
      getComputedStyle: element => ({ visibility: /visibility:\s*hidden/.test(element.node.attribs.style || '') ? 'hidden' : 'visible' }),
      fetch: async (resource, options) => {
        const target = new URL(resource, url).href;
        this.events.push(['fetch', target]);
        const { status = 200, body: content } = await this.fetchHandler(target, options);
        return { status, json: async () => content };
      },
    };
  }
  async evaluate(callback, argument) {
    if (this.closed) throw Error('Target page, context or browser has been closed');
    return withGlobals(this.globals(), () => callback(argument));
  }
  async waitForFunction(callback, argument) {
    const value = await this.evaluate(callback, argument);
    if (!value) throw Error('Timeout: synthetic waitForFunction');
    return value;
  }
  async waitForLoadState() {}
  async waitForTimeout(milliseconds) { await this.pause?.(milliseconds); }
  context() {
    return { request: { get: async (url, options) => {
      this.events.push(['request', url]);
      const { status = 200, contentType = 'application/json', body = '' } = await this.requestHandler(url, options);
      const bytes = Buffer.from(typeof body === 'string' ? body : JSON.stringify(body));
      return { status: () => status, headers: () => ({ 'content-type': contentType }), body: async () => bytes, url: () => url, dispose: async () => {} };
    } } };
  }
  async route(url, handler) { this.routes.push({ url, handler }); this.events.push(['route', url]); }
  async unroute(url, handler) { this.routes = this.routes.filter(route => route.url !== url || route.handler !== handler); this.events.push(['unroute', url]); }
  waitForResponse(predicate) {
    return new Promise((resolve, reject) => this.waiters.push({ predicate, resolve, reject }));
  }
  // A page request through the registered route handlers; a continued request
  // receives `respond(request)` and settles the matching waitForResponse.
  async send(request, respond) {
    const route = this.routes.find(entry => entry.url === request.url);
    let continued = !route;
    if (route) {
      await route.handler({ request: () => ({ url: () => request.url, method: () => request.method, postDataJSON: () => JSON.parse(request.postData) }),
        continue: async () => { continued = true; this.events.push(['continue', request.url]); },
        abort: async reason => { this.events.push(['abort', request.url, reason]); } });
    }
    if (!continued) return;
    const answer = respond(request);
    const bytes = Buffer.from(typeof answer.body === 'string' ? answer.body : JSON.stringify(answer.body));
    const response = { url: () => request.url, status: () => answer.status ?? 200, request: () => ({ method: () => request.method }), body: async () => bytes };
    for (const waiter of this.waiters.filter(entry => entry.predicate(response))) { this.waiters.splice(this.waiters.indexOf(waiter), 1); waiter.resolve(response); }
  }
  async dispatchClick(name, node) {
    await this.onClick?.(name, this, node);
    // A click that produced no matching response leaves the waiters to their timeout.
    for (const waiter of this.waiters.splice(0)) waiter.reject(Error('Timeout: synthetic waitForResponse'));
  }
}
