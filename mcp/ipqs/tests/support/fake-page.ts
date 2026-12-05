import { runInNewContext } from "node:vm";

// A small synthetic DOM and Playwright page for offline browser-flow tests.
// Page callbacks normally run directly against it, so coverage reaches them;
// `serialize: true` instead runs a callback from its source text in a fresh
// realm, as a browser would, which proves it is self-contained. Only the DOM,
// selector and locator features the IPQS pages use exist; anything else throws.

export type FakeNode = FakeElement | FakeText;
export type FakeChild = FakeNode | string | false | null | undefined;
type Handler = (context: { page: FakePage; element: FakeElement }) => unknown;

const BLOCK = new Set(["body", "div", "p", "form", "section", "article", "nav", "header", "footer", "main",
  "ul", "ol", "li", "table", "tr", "td", "th", "h1", "h2", "h3", "fieldset", "pre"]);
const UNRENDERED = new Set(["head", "title", "script", "style", "noscript", "template"]);

export class FakeText {
  readonly nodeType = 3;
  parentElement: FakeElement | null = null;
  constructor(public data: string) {}
  get textContent() { return this.data; }
}

export class FakeElement {
  readonly nodeType = 1;
  parentElement: FakeElement | null = null;
  readonly childNodes: FakeNode[] = [];
  readonly attributeMap = new Map<string, string>();
  onClick?: Handler;
  onFill?: Handler;
  enabledWhen?: () => boolean;
  document?: FakeDocument;
  constructor(readonly localName: string) {}
  get tagName() { return this.localName.toUpperCase(); }
  get id() { return this.getAttribute("id") ?? ""; }
  get name() { return this.getAttribute("name") ?? ""; }
  get disabled() { return this.hasAttribute("disabled"); }
  get required() { return this.hasAttribute("required"); }
  getAttribute(name: string) { return this.attributeMap.get(name.toLowerCase()) ?? null; }
  hasAttribute(name: string) { return this.attributeMap.has(name.toLowerCase()); }
  setAttribute(name: string, value: string) { this.attributeMap.set(name.toLowerCase(), String(value)); }
  appendChild<T extends FakeNode>(node: T) { node.parentElement = this; this.childNodes.push(node); return node; }
  get textContent(): string { return this.childNodes.map((node) => node.textContent).join(""); }
  get innerText(): string { return rendered(this) ? renderedText(this) : this.textContent; }
  get style() { return parseStyle(this.getAttribute("style")); }
  getClientRects() { return rendered(this) ? [{ width: 100, height: 20 }] : []; }
  get offsetWidth() { return rendered(this) ? 100 : 0; }
  get offsetHeight() { return rendered(this) ? 20 : 0; }
  querySelectorAll(selector: string) {
    const list = parseSelectorList(selector);
    return descendants(this).filter((element) => matchesList(element, list));
  }
  querySelector(selector: string) { return this.querySelectorAll(selector)[0] ?? null; }
  closest(selector: string) {
    const list = parseSelectorList(selector);
    for (let current: FakeElement | null = this; current; current = current.parentElement) {
      if (matchesList(current, list)) return current;
    }
    return null;
  }
}

class FakeInputElement extends FakeElement {
  private current?: string;
  private currentChecked?: boolean;
  get type() { return (this.getAttribute("type") || "text").toLowerCase(); }
  get value() { return this.current ?? this.getAttribute("value") ?? (this.type === "checkbox" || this.type === "radio" ? "on" : ""); }
  set value(value: string) { this.current = value; }
  get checked() { return this.currentChecked ?? this.hasAttribute("checked"); }
  set checked(value: boolean) { this.currentChecked = value; }
  get labels() { return labelsFor(this); }
}

class FakeTextAreaElement extends FakeElement {
  private current?: string;
  get type() { return "textarea"; }
  get value() { return this.current ?? this.textContent; }
  set value(value: string) { this.current = value; }
  get labels() { return labelsFor(this); }
}

class FakeOptionElement extends FakeElement {
  selected = false;
  get text() { return this.textContent.replace(/\s+/g, " ").trim(); }
  get value() { return this.getAttribute("value") ?? this.text; }
}

class FakeSelectElement extends FakeElement {
  get type() { return "select-one"; }
  get options() { return this.querySelectorAll("option") as FakeOptionElement[]; }
  get value() { return (this.options.find((option) => option.selected) ?? this.options[0])?.value ?? ""; }
  get labels() { return labelsFor(this); }
}

class FakeButtonElement extends FakeElement {
  get type() { return (this.getAttribute("type") || "submit").toLowerCase(); }
  get value() { return this.getAttribute("value") ?? ""; }
}

class FakeFormElement extends FakeElement {
  get action() { return this.getAttribute("action") ?? rootOf(this).document?.url ?? ""; }
  get method() {
    const method = (this.getAttribute("method") || "").toLowerCase();
    return method === "post" || method === "dialog" ? method : "get";
  }
}

class FakeImageElement extends FakeElement {
  get src() { return this.getAttribute("src") ?? ""; }
}

const ELEMENTS: Record<string, new (localName: string) => FakeElement> = {
  input: FakeInputElement, textarea: FakeTextAreaElement, select: FakeSelectElement, option: FakeOptionElement,
  button: FakeButtonElement, form: FakeFormElement, img: FakeImageElement,
};

/** Build an element; `$click`, `$fill` and `$enabled` attach page behavior instead of attributes. */
export function h(tag: string, attributes: Record<string, unknown> = {}, ...children: FakeChild[]) {
  const element = new (ELEMENTS[tag] ?? FakeElement)(tag);
  for (const [name, value] of Object.entries(attributes)) {
    if (name === "$click") element.onClick = value as Handler;
    else if (name === "$fill") element.onFill = value as Handler;
    else if (name === "$enabled") element.enabledWhen = value as () => boolean;
    else if (value === true) element.setAttribute(name, "");
    else if (typeof value === "string") element.setAttribute(name, value);
  }
  for (const child of children) {
    if (child === false || child === null || child === undefined) continue;
    element.appendChild(typeof child === "string" ? new FakeText(child) : child);
  }
  return element;
}

export class FakeDocument {
  readonly documentElement = new FakeElement("html");
  readonly body: FakeElement;
  constructor(readonly url: string, readonly title: string, ...children: FakeChild[]) {
    this.documentElement.document = this;
    this.body = this.documentElement.appendChild(h("body", {}, ...children));
  }
  get location() {
    const url = new URL(this.url);
    return { href: url.href, origin: url.origin, pathname: url.pathname };
  }
  get forms() { return this.documentElement.querySelectorAll("form"); }
  querySelectorAll(selector: string) { return this.documentElement.querySelectorAll(selector); }
  querySelector(selector: string) { return this.documentElement.querySelector(selector); }
  getElementById(id: string) { return descendants(this.documentElement).find((element) => element.id === id) ?? null; }
  createTreeWalker(root: FakeElement) {
    const nodes: FakeText[] = [];
    const visit = (node: FakeNode) => {
      if (node instanceof FakeText) nodes.push(node);
      else node.childNodes.forEach(visit);
    };
    root.childNodes.forEach(visit);
    let index = -1;
    return { nextNode: () => nodes[++index] ?? null };
  }
}

function descendants(element: FakeElement): FakeElement[] {
  return element.childNodes.flatMap((node) => node instanceof FakeElement ? [node, ...descendants(node)] : []);
}

function rootOf(element: FakeElement) {
  let root = element;
  while (root.parentElement) root = root.parentElement;
  return root;
}

function labelsFor(element: FakeElement) {
  const labels: FakeElement[] = [];
  const wrapping = element.parentElement?.closest("label");
  if (wrapping) labels.push(wrapping);
  if (element.id) {
    for (const label of rootOf(element).querySelectorAll("label")) {
      if (label.getAttribute("for") === element.id && !labels.includes(label)) labels.push(label);
    }
  }
  return labels;
}

function parseStyle(text: string | null) {
  const style: Record<string, string> = {};
  for (const declaration of (text ?? "").split(";")) {
    const [property, ...value] = declaration.split(":");
    if (property?.trim() && value.length) style[property.trim().toLowerCase()] = value.join(":").trim();
  }
  return style;
}

function hiddenBox(element: FakeElement) {
  return element.hasAttribute("hidden") || element.style.display === "none";
}

function visibility(element: FakeElement | null) {
  for (let current = element; current; current = current.parentElement) {
    const value = current.style.visibility;
    if (value) return value;
  }
  return "visible";
}

function rendered(element: FakeElement) {
  let current: FakeElement | null = element;
  for (; current; current = current.parentElement) {
    if (hiddenBox(current) || UNRENDERED.has(current.localName)) return false;
    if (!current.parentElement) return current.document !== undefined;
  }
  return false;
}

function renderedText(element: FakeElement) {
  const parts: string[] = [];
  const visit = (node: FakeNode) => {
    if (node instanceof FakeText) {
      if (visibility(node.parentElement) === "visible") parts.push(node.data.replace(/\s+/g, " "));
      return;
    }
    if (UNRENDERED.has(node.localName) || node.localName === "textarea" || hiddenBox(node)) return;
    const block = BLOCK.has(node.localName);
    if (block) parts.push("\n");
    node.childNodes.forEach(visit);
    if (block) parts.push("\n");
  };
  element.childNodes.forEach(visit);
  return parts.join("").split("\n").map((line) => line.trim()).filter(Boolean).join("\n");
}

export function computedStyle(element: FakeElement) {
  const style = element.style;
  return {
    display: hiddenBox(element) ? "none" : style.display || (BLOCK.has(element.localName) ? "block" : "inline"),
    visibility: visibility(element),
    opacity: style.opacity || "1",
  };
}

interface Compound {
  tag?: string;
  id?: string;
  classes: string[];
  attributes: { name: string; value?: string }[];
  not: Compound[];
}

const selectorCache = new Map<string, Compound[][]>();

function parseSelectorList(selector: string) {
  let parsed = selectorCache.get(selector);
  if (!parsed) {
    parsed = splitTopLevel(selector, ",").map((part) => splitTopLevel(part.trim(), " ").filter(Boolean).map(parseCompound));
    selectorCache.set(selector, parsed);
  }
  return parsed;
}

function splitTopLevel(text: string, separator: string) {
  const parts: string[] = [];
  let depth = 0, quote = "", start = 0;
  for (let index = 0; index < text.length; index += 1) {
    const character = text[index]!;
    if (quote) {
      if (character === quote) quote = "";
    } else if (character === '"' || character === "'") quote = character;
    else if (character === "[" || character === "(") depth += 1;
    else if (character === "]" || character === ")") depth -= 1;
    else if (depth === 0 && (separator === " " ? /\s/.test(character) : character === separator)) {
      parts.push(text.slice(start, index));
      start = index + 1;
    }
  }
  parts.push(text.slice(start));
  return parts;
}

function parseCompound(text: string): Compound {
  const compound: Compound = { classes: [], attributes: [], not: [] };
  const tag = /^(?:\*|[a-zA-Z][\w-]*)/.exec(text);
  if (tag && tag[0] !== "*") compound.tag = tag[0].toLowerCase();
  let rest = text.slice(tag?.[0].length ?? 0);
  while (rest) {
    let match: RegExpExecArray | null;
    if ((match = /^\.([\w-]+)/.exec(rest))) compound.classes.push(match[1]!);
    else if ((match = /^#([\w-]+)/.exec(rest))) compound.id = match[1]!;
    else if ((match = /^\[\s*([\w-]+)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\]\s]+)))?\s*\]/.exec(rest))) {
      compound.attributes.push({ name: match[1]!.toLowerCase(), value: match[2] ?? match[3] ?? match[4] });
    } else if ((match = /^:not\(([^()]*)\)/.exec(rest))) compound.not.push(parseCompound(match[1]!.trim()));
    else throw new Error(`Fake DOM does not support the selector ${JSON.stringify(text)}.`);
    rest = rest.slice(match[0].length);
  }
  return compound;
}

function matchesCompound(element: FakeElement, compound: Compound): boolean {
  const classes = (element.getAttribute("class") ?? "").split(/\s+/);
  return (!compound.tag || element.localName === compound.tag)
    && (!compound.id || element.id === compound.id)
    && compound.classes.every((name) => classes.includes(name))
    && compound.attributes.every(({ name, value }) => element.hasAttribute(name)
      && (value === undefined || element.getAttribute(name) === value))
    && compound.not.every((inner) => !matchesCompound(element, inner));
}

function matchesList(element: FakeElement, list: Compound[][]) {
  return list.some((chain) => {
    if (!matchesCompound(element, chain[chain.length - 1]!)) return false;
    let index = chain.length - 2;
    for (let current = element.parentElement; current && index >= 0; current = current.parentElement) {
      if (matchesCompound(current, chain[index]!)) index -= 1;
    }
    return index < 0;
  });
}

const normalize = (value: string) => value.replace(/\s+/g, " ").trim();

function textMatches(value: string, expected: string | RegExp) {
  return typeof expected === "string"
    ? normalize(value).toLowerCase().includes(normalize(expected).toLowerCase())
    : expected.test(normalize(value));
}

function accessibleName(element: FakeElement) {
  return normalize(element.textContent) || (element.localName === "input" ? (element as FakeInputElement).value : "");
}

function describe(element: FakeElement) {
  return element.name || accessibleName(element) || element.localName;
}

export interface FakeSite {
  route(url: string): FakeDocument;
  /** In-page fetch; without it any page request fails. */
  fetch?(url: string, init?: RequestInit): Promise<Response>;
  onWait?(page: FakePage, milliseconds: number): void;
}

export interface FakeAction { kind: string; target?: string; value?: string; at: number }

const refuseRequest = async () => { throw new Error("The synthetic page has no network."); };

export class FakePage {
  document = new FakeDocument("about:blank", "");
  readonly actions: FakeAction[] = [];
  constructor(readonly site: FakeSite, readonly options: { serialize?: boolean; clock?: (milliseconds: number) => void } = {}) {}

  record(kind: string, target?: string, value?: string) { this.actions.push({ kind, target, value, at: Date.now() }); }
  /** Actions as `kind target=value` lines, optionally limited to some kinds. */
  log(...kinds: string[]) {
    return this.actions.filter((action) => !kinds.length || kinds.includes(action.kind))
      .map((action) => `${action.kind}${action.target === undefined ? "" : ` ${action.target}`}${action.value === undefined ? "" : `=${action.value}`}`);
  }
  show(document: FakeDocument) { this.document = document; }
  url() { return this.document.url; }
  async goto(url: string) {
    this.record("goto", new URL(url).pathname);
    this.document = this.site.route(url);
    return null;
  }
  async waitForLoadState() {}
  async waitForTimeout(milliseconds: number) {
    this.record("wait", undefined, String(milliseconds));
    this.options.clock?.(milliseconds);
    this.site.onWait?.(this, milliseconds);
  }
  async waitForFunction(predicate: (argument: unknown) => unknown, argument?: unknown) {
    if (!await this.evaluate(predicate, argument)) throw new Error("Synthetic page condition was not met.");
  }
  locator(selector: string) { return new FakeLocator(this, () => this.document.querySelectorAll(selector), selector); }

  globals() {
    const document = this.document;
    const location = document.location;
    return {
      document, location, window: { document, location, getComputedStyle: computedStyle },
      getComputedStyle: computedStyle, NodeFilter: { SHOW_TEXT: 4 },
      HTMLInputElement: FakeInputElement, HTMLSelectElement: FakeSelectElement, HTMLTextAreaElement: FakeTextAreaElement,
      HTMLButtonElement: FakeButtonElement, HTMLFormElement: FakeFormElement,
      fetch: this.site.fetch ? this.site.fetch.bind(this.site) : refuseRequest,
    };
  }

  async evaluate<A, R>(callback: (argument: A) => R | Promise<R>, argument?: A): Promise<R> {
    if (!this.options.serialize) return this.inPage(() => callback(argument as A));
    const result = await runInNewContext(`(${callback.toString()})(argument)`, { ...this.globals(), URL, argument });
    return result === undefined ? result : JSON.parse(JSON.stringify(result));
  }

  async inPage<R>(run: () => R | Promise<R>): Promise<R> {
    const values = this.globals();
    const target = globalThis as Record<string, unknown>;
    const saved = Object.keys(values).map((name) => [name, Object.getOwnPropertyDescriptor(target, name)] as const);
    for (const [name, value] of Object.entries(values)) {
      Object.defineProperty(target, name, { value, configurable: true, writable: true });
    }
    try {
      return await run();
    } finally {
      for (const [name, descriptor] of saved) {
        if (descriptor) Object.defineProperty(target, name, descriptor);
        else delete target[name];
      }
    }
  }
}

export class FakeLocator {
  constructor(private readonly owner: FakePage, private readonly query: () => FakeElement[], readonly selector?: string) {}

  private one(action: string) {
    const elements = this.query();
    if (elements.length !== 1) throw new Error(`Synthetic ${action} needs exactly one element, found ${elements.length}.`);
    return elements[0]!;
  }

  async count() { return this.query().length; }
  nth(index: number) {
    return new FakeLocator(this.owner, () => {
      const element = this.query()[index];
      return element ? [element] : [];
    });
  }
  locator(selector: string) {
    return new FakeLocator(this.owner, () => [...new Set(this.query().flatMap((element) => element.querySelectorAll(selector)))]);
  }
  filter(options: { hasText?: string | RegExp; has?: FakeLocator }) {
    if (options.has && !options.has.selector) throw new Error("Synthetic filter({has}) needs a page-level locator.");
    return new FakeLocator(this.owner, () => this.query().filter((element) =>
      (options.hasText === undefined || textMatches(element.textContent, options.hasText))
      && (!options.has || element.querySelectorAll(options.has.selector!).length > 0)));
  }
  getByRole(role: string, options: { name?: string | RegExp } = {}) {
    if (role !== "button") throw new Error(`Synthetic role ${role} is not supported.`);
    return new FakeLocator(this.owner, () => [...new Set(this.query().flatMap((element) =>
      element.querySelectorAll('button, input[type="submit"], input[type="button"]')))]
      .filter((element) => options.name === undefined || textMatches(accessibleName(element), options.name)));
  }
  async isVisible() {
    const elements = this.query();
    if (elements.length > 1) throw new Error("Synthetic isVisible matched several elements.");
    return elements.length === 1 && rendered(elements[0]!) && visibility(elements[0]!) === "visible";
  }
  async isEnabled() {
    const element = this.one("isEnabled");
    return element.enabledWhen ? element.enabledWhen() : !element.disabled;
  }
  async getAttribute(name: string) { return this.one("getAttribute").getAttribute(name); }
  async innerText() { return this.one("innerText").innerText; }
  async fill(value: string) {
    const element = this.one("fill") as FakeInputElement;
    this.owner.record("fill", describe(element), value);
    await element.onFill?.({ page: this.owner, element });
    element.value = value;
  }
  async click() {
    const element = this.one("click");
    this.owner.record("click", describe(element));
    await element.onClick?.({ page: this.owner, element });
  }
  async check() { this.setChecked(true); }
  async uncheck() { this.setChecked(false); }
  private setChecked(checked: boolean) {
    const element = this.one(checked ? "check" : "uncheck") as FakeInputElement;
    this.owner.record(checked ? "check" : "uncheck", describe(element));
    element.checked = checked;
  }
  async selectOption(choice: string | { label: string }) {
    const element = this.one("selectOption") as FakeSelectElement;
    const option = element.options.find((candidate) => typeof choice === "string" ? candidate.value === choice : candidate.text === choice.label);
    if (!option) throw new Error("Synthetic select has no such option.");
    for (const candidate of element.options) candidate.selected = candidate === option;
    this.owner.record("select", describe(element), option.value);
    return [option.value];
  }
  async evaluate<R>(callback: (element: any) => R | Promise<R>) {
    const element = this.one("evaluate");
    return this.owner.inPage(() => callback(element));
  }
  page() { return this.owner; }
}
