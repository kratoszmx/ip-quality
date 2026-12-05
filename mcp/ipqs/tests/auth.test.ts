import assert from "node:assert/strict";
import test from "node:test";

import { classifyIpqsAuthSignals, inspectIpqsAuthPage, submitIpqsCredentialsOnce } from "../src/auth.js";
import type { Page } from "playwright-core";
import { FakeDocument, FakePage, h, type FakeChild, type FakeElement } from "./support/fake-page.js";

const base = { trustedOrigin: true, path: "/login", authenticatedMarkerCount: 0, loginFormPresent: false,
  secondaryVerification: false, credentialError: false, totpChallengePresent: false };

test("IPQS authentication needs trusted dashboard markers and never ignores login, MFA or errors", () => {
  const cases: [Partial<typeof base>, string][] = [
    [{ loginFormPresent: true }, "login"],
    [{ path: "/user/settings", authenticatedMarkerCount: 6 }, "authenticated"],
    [{ path: "/user/settings", authenticatedMarkerCount: 6, trustedOrigin: false }, "unknown"],
    // An HTTP 200 dashboard URL that renders the exact login form is expired authentication.
    [{ path: "/user/dashboard", loginFormPresent: true }, "login"],
    [{ path: "/user/dashboard", loginFormPresent: true, authenticatedMarkerCount: 3 }, "login"],
    [{ path: "/user/dashboard", loginFormPresent: true, trustedOrigin: false }, "unknown"],
    [{ path: "/user/dashboard", loginFormPresent: true, secondaryVerification: true }, "secondary-verification"],
    [{ secondaryVerification: true }, "secondary-verification"],
    [{ loginFormPresent: true, credentialError: true }, "credential-error"],
    // MFA challenges cannot become authenticated because dashboard navigation is present.
    [{ path: "/user/settings", authenticatedMarkerCount: 5, totpChallengePresent: true }, "secondary-verification"],
  ];
  for (const [change, expected] of cases) {
    assert.equal(classifyIpqsAuthSignals({ ...base, ...change }), expected, JSON.stringify(change));
  }
});

const ORIGIN = "https://www.ipqualityscore.com";
const at = (path: string, ...children: FakeChild[]) => new FakeDocument(`${ORIGIN}${path}`, "IPQS", ...children);
const nav = () => h("nav", {}, h("a", { href: "/user/dashboard" }, "Dashboard"), " ",
  h("a", { href: "/user/api-keys" }, "API Keys"), " ", h("a", { href: "/logout" }, "Logout"));
const loginButton = (attributes: Record<string, unknown> = {}, label = "Login") => h("button", { type: "submit", ...attributes }, label);
const loginForm = (attributes: Record<string, unknown> = {}, button: FakeElement = loginButton(), passwordType = "password") =>
  h("form", { class: "login", action: "/login/submit", method: "post", ...attributes },
    h("input", { name: "email", type: "email" }), " ", h("input", { name: "password", type: passwordType }), " ", button);
const browserCheck = (value: string) => h("input", { name: "cf-turnstile-response", type: "hidden", value });
const pageWith = (document: FakeDocument, options: ConstructorParameters<typeof FakePage>[1] = {}) => {
  const page = new FakePage({ route: () => document }, options);
  page.show(document);
  return page;
};

test("rendered pages classify login, dashboard, MFA, browser checks and errors from self-contained callbacks", async () => {
  const cases: [string, FakeDocument, string, Record<string, unknown>?][] = [
    ["reviewed login form", at("/login", loginForm()), "login", { loginFormPresent: true }],
    ["expired dashboard rendering the login form", at("/user/dashboard", nav(), loginForm()), "login", { authenticatedMarkerCount: 3 }],
    ["hidden login form", at("/login", loginForm({ style: "display:none" })), "unknown", { loginFormPresent: false }],
    ["foreign form action", at("/login", loginForm({ action: "https://foreign.invalid/login/submit" })), "unknown"],
    ["GET form", at("/login", loginForm({ method: "get" })), "unknown"],
    ["unparseable form action", at("/login", loginForm({ action: "http://[" })), "unknown"],
    ["password field that is not a password input", at("/login", loginForm({}, loginButton(), "text")), "unknown"],
    ["credential error", at("/login", h("p", {}, "Incorrect email or password."), loginForm()), "credential-error", { credentialError: true }],
    // Dashboard text about MFA or password policy is not a pending challenge.
    ["dashboard describing two-factor settings", at("/user/settings", nav(), h("p", {}, "Enable two-factor authentication.")),
      "authenticated", { secondaryVerification: false, authenticatedMarkerCount: 3 }],
    ["dashboard describing invalid password attempts", at("/user/settings", nav(), h("p", {}, "Invalid password attempts are logged.")),
      "authenticated", { credentialError: false }],
    ["TOTP challenge under dashboard navigation", at("/user/dashboard", nav(), h("form", { method: "post" },
      h("input", { name: "2fa", inputmode: "numeric" }), " ", h("button", { type: "submit" }, "Finish login"))), "secondary-verification"],
    ["foreign origin dashboard", new FakeDocument("https://foreign.invalid/user/settings", "IPQS", nav()), "unknown", { authenticatedMarkerCount: 3 }],
    // A completed browser check does not require human action while TOTP remains independently pending.
    ["completed CAPTCHA", at("/login", h("p", {}, "Protected by CAPTCHA"), browserCheck("synthetic-response")), "unknown"],
    ["pending robot check", at("/login", h("p", {}, "Verify you are not a robot"), browserCheck("")), "secondary-verification"],
    ["completed CAPTCHA with pending TOTP", at("/login", h("p", {}, "Protected by CAPTCHA. Enter your authenticator verification code."),
      browserCheck("synthetic-response")), "secondary-verification"],
  ];
  for (const [name, document, stage, evidence = {}] of cases) {
    const direct = await inspectIpqsAuthPage(pageWith(document) as unknown as Page);
    // The browser runs the callback from its source; the same result proves it closes over nothing.
    assert.deepEqual(await inspectIpqsAuthPage(pageWith(document, { serialize: true }) as unknown as Page), direct, name);
    assert.equal(direct.stage, stage, name);
    assert.equal(direct.authenticated, stage === "authenticated", name);
    for (const [key, value] of Object.entries(evidence)) assert.equal(direct.evidence[key as keyof typeof direct.evidence], value, name);
    assert.equal(JSON.stringify(direct).includes("synthetic-response"), false, name);
  }
  const titled = new FakeDocument(`${ORIGIN}/user/dashboard`, "owner@example.invalid · Dashboard", nav());
  assert.equal((await inspectIpqsAuthPage(pageWith(titled) as unknown as Page)).title, "[redacted email] · Dashboard");
});

test("saved login submits the reviewed form at most once and clears fields unless it authenticates", async t => {
  t.mock.timers.enable({ apis: ["Date"], now: 1_800_000_000_000 });
  const credentials = { email: "agent@example.invalid", password: "fixture-password-1234" };
  const filled = ["fill email=agent@example.invalid", "fill password=fixture-password-1234"];
  const cleared = ["fill email=", "fill password="];
  const dashboard = at("/user/dashboard", nav());
  const clickTo = (outcome: "dashboard" | "error" | "stay" | "detach") => ({ $click: ({ page }: { page: FakePage }) => {
    if (outcome === "detach") throw new Error("element detached");
    if (outcome === "dashboard") page.show(dashboard);
    if (outcome === "error") page.show(at("/login", h("p", {}, "Incorrect email or password."), loginForm()));
  } });
  const reviewedWithoutClass = () => h("form", { action: "/login/submit", method: "post" },
    h("input", { name: "email" }), h("input", { name: "password", type: "password" }));
  const cases: { name: string; document: () => FakeDocument; actions: string[]; stage?: string; error?: RegExp; waits?: number }[] = [
    { name: "one submission reaches the dashboard", document: () => at("/login", loginForm({}, loginButton(clickTo("dashboard")))),
      actions: [...filled, "click Login"], stage: "authenticated" },
    { name: "the button enables after a bounded wait", waits: 1, stage: "authenticated", actions: [...filled, "click Login"],
      document: () => {
        const start = Date.now();
        return at("/login", loginForm({}, loginButton({ ...clickTo("dashboard"), $enabled: () => Date.now() - start >= 250 })));
      } },
    { name: "a credential error is returned, not retried", document: () => at("/login", loginForm({}, loginButton(clickTo("error")))),
      actions: [...filled, "click Login", ...cleared], stage: "credential-error" },
    { name: "a page that stays on the form is waited out once", document: () => at("/login", loginForm({}, loginButton(clickTo("stay")))),
      actions: [...filled, "click Login", ...cleared], stage: "login", waits: 4 },
    { name: "a button that never enables is not clicked", document: () => at("/login", loginForm({}, loginButton({ $enabled: () => false }))),
      actions: [...filled, ...cleared], error: /stopped safely after at most one reviewed credential submission/, waits: 4 },
    { name: "a failed click is not repeated", document: () => at("/login", loginForm({}, loginButton(clickTo("detach")))),
      actions: [...filled, "click Login", ...cleared], error: /stopped safely after at most one reviewed credential submission/ },
    { name: "a dashboard URL is not the reviewed login page", document: () => at("/user/dashboard", loginForm()),
      actions: [], error: /requires the reviewed official login page/ },
    { name: "two visible login forms", document: () => at("/login", loginForm(), loginForm()),
      actions: [], error: /the reviewed login form was not uniquely visible/ },
    { name: "a renamed submit button", document: () => at("/login", loginForm({}, loginButton({}, "Sign in"))),
      actions: [], error: /the Login button was not uniquely visible/ },
    { name: "a login-class form posting elsewhere", document: () => at("/login", reviewedWithoutClass(), loginForm({ action: "https://foreign.invalid/login/submit" })),
      actions: [], error: /visible form action was not reviewed/ },
    { name: "a login-class form using GET", document: () => at("/login", reviewedWithoutClass(), loginForm({ method: "get" })),
      actions: [], error: /visible form action was not reviewed/ },
  ];
  for (const { name, document, actions, stage, error, waits = 0 } of cases) {
    const page = pageWith(document(), { clock: milliseconds => t.mock.timers.tick(milliseconds) });
    let output: string;
    if (error) {
      const failure = await submitIpqsCredentialsOnce(page as unknown as Page, credentials, 1000).then(() => undefined, (cause: Error) => cause);
      assert.match(failure?.message ?? "resolved", error, name);
      output = failure!.message;
    } else {
      const result = await submitIpqsCredentialsOnce(page as unknown as Page, credentials, 1000);
      assert.equal(result.stage, stage, name);
      assert.equal(result.authenticated, stage === "authenticated", name);
      assert.deepEqual(result.credentialSubmissions, { email: 1, password: 1 }, name);
      assert.equal(result.retryAutomatically, false, name);
      output = JSON.stringify(result);
    }
    assert.deepEqual(page.log("fill", "click"), actions, name);
    assert.equal(page.log("wait").length, waits, name);
    assert.doesNotMatch(output, /agent@example|fixture-password/, name);
  }
});
