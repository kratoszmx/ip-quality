#!/usr/bin/env node
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { buildToolDescription, textResult } from "@myutils/mcp-server";
import { z } from "zod/v4";

import { getIpqsAccountUsage, lookupIpqs, type ApiParameterValue } from "./api.js";
import {
  applySettingChange,
  closeBrowser,
  enableIpqsTotp,
  finishIpqsTotp,
  finishInteractiveLogin,
  importApiKeyFromDashboard,
  loginWithSavedCredentials,
  localStatus,
  openInteractiveDashboard,
  prepareSettingChange,
  readDashboard,
  startInteractiveLogin,
} from "./browser.js";
import { probeHttpAuth } from "./http-auth.js";
import { getTimeoutMs } from "./config.js";
import { sanitizedError } from "./redaction.js";

// Sent as the MCP instructions and appended to every tool description.
export const SERVER_INSTRUCTIONS = [
  "Private local IPQS MCP for text-first dashboard inspection, confirmation-gated low-risk account preference changes, API-key import into an ignored owner-only file, and official read-only JSON API calls.",
  "The IPQS login lives in the shared Chrome profile (the text browser's saved profile). Use the official API and HTTP auth checks with that profile's cookies without opening a page. Dashboard/login operations use hidden tabs of the one dedicated Chrome on that profile. Normal checkbox verification uses myutils native input; its verification workflow can assist remaining image/slider challenges. One authorized saved-credential login may complete its reviewed TOTP challenge. Email verification and passkeys retain their own recovery flow. A visible window requires an explicit visible=true request and is never an automatic fallback.",
  "Saved credential values and paths never enter MCP inputs or outputs. Do not retry a failed saved login automatically, and do not read the bundle when the shared profile is already authenticated.",
  "Never return or log API keys, passwords, cookies, localStorage, browser-profile data, raw session state, hidden form values, or private account identifiers.",
  "Dashboard reads default to one bounded GET with the shared profile's IPQS cookies and inert HTML text extraction, without page navigation/rendering. Use mode=controls for rendered DOM and value-free control metadata; text mode is not proof of rendered visibility. API-key import writes the selected visible key directly to the configured private secret file and returns only a fingerprint.",
  "Account preference changes use a short-lived prepare/apply flow, exact field matching, an allowlisted control policy, a safe submit label, and the literal apply confirmation. Password, email, MFA, billing, subscription, deletion, and API-key lifecycle changes are excluded from that generic setting tool.",
  "Dedicated ipqs_enable_totp requires usable API evidence before one enrollment and saves the exact-account textual seed and emergency backup code privately. ipqs_complete_totp and authorized saved login use one reviewed challenge; existing factors and durable enrollment receipts are preserved. Never log or return authenticator codes, provisioning URIs or backup codes.",
  "Official API calls are GET-only: reputation lookups use the ipqs-key header, while account usage uses the documented credential-in-path endpoint internally. Never return either credential or request URL. Reject redirects and oversized or non-JSON responses; never retry a lookup automatically because retries can consume credits. HTTP failures cannot prove authentication; insufficient credits alone does not identify a duplicate-account restriction.",
  "Do not enable or register this MCP in live Codex config unless the task explicitly requests it and the login/recovery boundary has been reviewed.",
  "Read package AGENTS.md before changing browser, dashboard mutation, secret-file, or API behavior.",
].join("\n");

const server = new McpServer({
  name: "codex-ipqs-mcp",
  version: "0.1.0",
}, {
  instructions: SERVER_INSTRUCTIONS,
});


const dashboardPageSchema = z.enum(["home", "settings", "api_keys"]);
server.registerTool("ipqs_enable_totp", {
  description: buildToolDescription("Enable the existing IPQS account authenticator once after usable API proof. Saves the textual setup URI and emergency backup code privately before submission. Existing factors and enrollment attempts are preserved.", SERVER_INSTRUCTIONS),
  inputSchema: { confirm: z.literal("ENABLE_IPQS_TOTP") },
}, () => safeResult(enableIpqsTotp));
server.registerTool("ipqs_complete_totp", {
  description: buildToolDescription("Complete one reviewed IPQS authenticator challenge using its private saved seed. Requires task authorization; never returns or logs codes and never retries automatically.", SERVER_INSTRUCTIONS),
  inputSchema: { confirm: z.literal("USE_SAVED_IPQS_TOTP") },
}, () => safeResult(finishIpqsTotp));
const parameterScalarSchema = z.union([z.string().max(1000), z.number().finite(), z.boolean()]);
const parameterValueSchema = z.union([parameterScalarSchema, z.array(parameterScalarSchema).max(20)]);
const parametersSchema = z.record(z.string(), parameterValueSchema).default({});

async function safeResult(operation: () => Promise<unknown>) {
  try {
    return textResult({ ok: true, result: await operation() });
  } catch (error) {
    return textResult({ ok: false, error: sanitizedError(error) });
  }
}

server.registerTool(
  "ipqs_status",
  {
    title: "IPQS Status",
    description: buildToolDescription("Report sanitized shared-profile and API credential readiness. probeBrowser=true checks HTTP authentication with the shared Chrome profile's IPQS cookies, without opening a page.", SERVER_INSTRUCTIONS),
    inputSchema: {
      probeBrowser: z.boolean().default(false),
    },
  },
  async ({ probeBrowser }) => safeResult(async () => ({
    ...(await localStatus()),
    browser: probeBrowser
      ? await probeHttpAuth()
      : { probed: false, note: "Set probeBrowser=true to verify HTTP authentication with the shared Chrome profile's cookies." },
    safety: {
      apiKeyReturned: false,
      browserProfileExported: false,
      lookupRetries: false,
      liveCodexRegistrationChanged: false,
    },
  })),
);

server.registerTool(
  "ipqs_open_login",
  {
    title: "Open IPQS Login",
    description: buildToolDescription("Open the login in a kept hidden tab of the shared Chrome. visible=true is only for explicitly requested human verification; there is no automatic GUI fallback.", SERVER_INSTRUCTIONS),
    inputSchema: { visible: z.boolean().default(false) },
  },
  async ({ visible }) => safeResult(() => startInteractiveLogin(visible)),
);

server.registerTool(
  "ipqs_finish_login",
  {
    title: "Finish IPQS Login",
    description: buildToolDescription("Verify the shared profile's dashboard session after human authentication; keepBrowser keeps the hidden tab for the next call.", SERVER_INSTRUCTIONS),
    inputSchema: {
      keepBrowser: z.boolean().default(false),
    },
  },
  async ({ keepBrowser }) => safeResult(() => finishInteractiveLogin(keepBrowser)),
);

server.registerTool(
  "ipqs_login_with_saved_credentials",
  {
    title: "Login To IPQS With Saved Credentials",
    description: buildToolDescription("Use the fixed owner-only two-line IPQS credential bundle for one bounded login attempt after explicit task authorization; never accepts or returns credential values.", SERVER_INSTRUCTIONS),
    inputSchema: {
      confirm: z.literal("USE_SAVED_IPQS_CREDENTIALS"),
      keepBrowser: z.boolean().default(true),
    },
  },
  async ({ keepBrowser }) => safeResult(() => loginWithSavedCredentials({
    confirmedUseSavedCredentials: true,
    keepBrowser,
  })),
);

server.registerTool(
  "ipqs_open_dashboard",
  {
    title: "Open IPQS Dashboard",
    description: buildToolDescription("Open one allowlisted dashboard in a kept hidden tab of the shared Chrome. visible=true explicitly requests a human window.", SERVER_INSTRUCTIONS),
    inputSchema: {
      page: dashboardPageSchema.default("home"),
      visible: z.boolean().default(false),
    },
  },
  async ({ page, visible }) => safeResult(() => openInteractiveDashboard(page, visible)),
);

server.registerTool(
  "ipqs_read_dashboard",
  {
    title: "Read IPQS Dashboard",
    description: buildToolDescription("Read one allowlisted dashboard as HTTP text with the shared Chrome profile's cookies by default, without a page or page scripts. Use mode=controls for a hidden tab's rendered DOM text and value-free controls.", SERVER_INSTRUCTIONS),
    inputSchema: {
      page: dashboardPageSchema.default("home"),
      textLimit: z.number().int().min(500).max(50_000).default(12_000),
      mode: z.enum(["text", "controls"]).default("text"),
    },
  },
  async ({ page, textLimit, mode }) => safeResult(() => readDashboard(page, textLimit, mode)),
);

server.registerTool(
  "ipqs_import_api_key",
  {
    title: "Import IPQS API Key",
    description: buildToolDescription("Select one visible dashboard API key and write it directly to the private local secret file without returning it.", SERVER_INSTRUCTIONS),
    inputSchema: {
      labelContains: z.string().max(160).optional(),
      revealIfNeeded: z.boolean().default(true),
      replaceExisting: z.boolean().default(false),
      confirm: z.literal("IMPORT_IPQS_API_KEY"),
    },
  },
  async ({ labelContains, revealIfNeeded, replaceExisting }) => safeResult(() => importApiKeyFromDashboard({
    labelContains,
    revealIfNeeded,
    replaceExisting,
  })),
);

server.registerTool(
  "ipqs_prepare_setting_change",
  {
    title: "Prepare IPQS Setting Change",
    description: buildToolDescription("Prepare but do not apply one exact low-risk account preference change with a safe submit button.", SERVER_INSTRUCTIONS),
    inputSchema: {
      field: z.string().min(1).max(240),
      value: z.union([z.string().max(512), z.boolean()]),
      submitLabel: z.string().min(1).max(160).optional(),
    },
  },
  async ({ field, value, submitLabel }) => safeResult(() => prepareSettingChange({ field, value, submitLabel })),
);

server.registerTool(
  "ipqs_apply_setting_change",
  {
    title: "Apply IPQS Setting Change",
    description: buildToolDescription("Revalidate and submit one unexpired prepared low-risk account preference change exactly once.", SERVER_INSTRUCTIONS),
    inputSchema: {
      changeId: z.string().uuid(),
      confirm: z.literal("APPLY_IPQS_ACCOUNT_SETTING"),
    },
  },
  async ({ changeId }) => safeResult(() => applySettingChange(changeId)),
);

server.registerTool(
  "ipqs_account_usage",
  {
    title: "IPQS Account Usage",
    description: buildToolDescription("Read IPQS credits and current billing-period usage through the official read-only account API.", SERVER_INSTRUCTIONS),
    inputSchema: {
      timeoutMs: z.number().int().min(1000).max(60_000).default(getTimeoutMs()),
    },
  },
  async ({ timeoutMs }) => safeResult(() => getIpqsAccountUsage(timeoutMs)),
);

server.registerTool(
  "ipqs_lookup",
  {
    title: "IPQS Reputation Lookup",
    description: buildToolDescription("Perform one explicit official IP, email, phone, or URL reputation lookup without automatic retries.", SERVER_INSTRUCTIONS),
    inputSchema: {
      kind: z.enum(["ip", "email", "phone", "url"]),
      lookup: z.string().min(1).max(4096),
      parameters: parametersSchema,
      timeoutMs: z.number().int().min(1000).max(60_000).default(getTimeoutMs()),
    },
  },
  async ({ kind, lookup, parameters, timeoutMs }) => safeResult(() => lookupIpqs(
    kind,
    lookup,
    parameters as Record<string, ApiParameterValue>,
    timeoutMs,
  )),
);

server.registerTool(
  "ipqs_close_browser",
  {
    title: "Close IPQS Browser",
    description: buildToolDescription("Release this server's kept tab and attachment to the shared Chrome after login or dashboard review; the shared Chrome keeps its own idle close.", SERVER_INSTRUCTIONS),
    inputSchema: {},
  },
  async () => safeResult(closeBrowser),
);

async function main() {
  const transport = new StdioServerTransport();
  server.server.onclose = () => { void closeBrowser().catch(() => {}); };
  await server.connect(transport);
  console.error("codex-ipqs-mcp running on stdio");
}

main().catch((error) => {
  console.error(sanitizedError(error));
  process.exit(1);
});
