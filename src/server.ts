import "./lib/error-capture";

import { readFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { consumeLastCapturedError } from "./lib/error-capture";
import { renderErrorPage } from "./lib/error-page";
import { supabaseAdmin } from "./integrations/supabase/client.server";

function loadDotEnvFile(filePath: string) {
  if (!existsSync(filePath)) return;
  const contents = readFileSync(filePath, "utf8");
  for (const rawLine of contents.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;
    const idx = line.indexOf("=");
    if (idx <= 0) continue;
    const key = line.slice(0, idx).trim();
    let value = line.slice(idx + 1).trim();
    if ((value.startsWith("\"") && value.endsWith("\"")) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    if (process.env[key] === undefined) {
      process.env[key] = value;
    }
  }
}

function ensureServerEnv() {
  const root = process.cwd();
  loadDotEnvFile(join(root, ".env"));
  loadDotEnvFile(join(root, ".env.local"));
}

ensureServerEnv();

type ServerEntry = {
  fetch: (request: Request, env: unknown, ctx: unknown) => Promise<Response> | Response;
};

let serverEntryPromise: Promise<ServerEntry> | undefined;

async function getServerEntry(): Promise<ServerEntry> {
  if (!serverEntryPromise) {
    serverEntryPromise = import("@tanstack/react-start/server-entry").then(
      (m) => (m.default ?? m) as ServerEntry,
    );
  }
  return serverEntryPromise;
}

// h3 swallows in-handler throws into a normal 500 Response with body
// {"unhandled":true,"message":"HTTPError"} — try/catch alone never fires for those.
async function normalizeCatastrophicSsrResponse(response: Response): Promise<Response> {
  if (response.status < 500) return response;
  const contentType = response.headers.get("content-type") ?? "";
  if (!contentType.includes("application/json")) return response;

  const body = await response.clone().text();
  if (!body.includes('"unhandled":true') || !body.includes('"message":"HTTPError"')) {
    return response;
  }

  console.error(consumeLastCapturedError() ?? new Error(`h3 swallowed SSR error: ${body}`));
  return new Response(renderErrorPage(), {
    status: 500,
    headers: { "content-type": "text/html; charset=utf-8" },
  });
}

async function handleAdminUserCreate(request: Request) {
  const body = await request.json().catch(() => null);
  if (!body?.email || !body?.password || !body?.full_name || !body?.role) {
    return new Response(JSON.stringify({ error: "Missing required fields" }), { status: 400, headers: { "content-type": "application/json" } });
  }

  if (!process.env.SUPABASE_URL || !process.env.SUPABASE_SERVICE_ROLE_KEY) {
    return new Response(JSON.stringify({ error: "Server configuration missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY" }), { status: 500, headers: { "content-type": "application/json" } });
  }

  const { email, password, full_name, role } = body;
  const { data: created, error } = await supabaseAdmin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name, requested_role: role === "owner" ? null : role },
  });

  if (error || !created?.user) {
    return new Response(JSON.stringify({ error: error?.message || "User creation failed" }), { status: 500, headers: { "content-type": "application/json" } });
  }

  await supabaseAdmin.from("profiles").insert({ id: created.user.id, username: email.split("@")[0], full_name, email }).onConflict("id").merge();
  if (role && role !== "owner") {
    await supabaseAdmin.from("user_roles").insert({ user_id: created.user.id, role }).onConflict("user_id").merge();
  }

  return new Response(JSON.stringify({ id: created.user.id, email: created.user.email }), { status: 200, headers: { "content-type": "application/json" } });
}

async function handleAdminUserDelete(request: Request, user_id: string) {
  const { error } = await supabaseAdmin.auth.admin.deleteUser(user_id);
  if (error) {
    return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: { "content-type": "application/json" } });
  }
  return new Response(JSON.stringify({ ok: true }), { status: 200, headers: { "content-type": "application/json" } });
}

export default {
  async fetch(request: Request, env: unknown, ctx: unknown) {
    try {
      const url = new URL(request.url);
      if (url.pathname.startsWith("/api/admin/users")) {
        if (request.method === "POST" && url.pathname === "/api/admin/users") {
          return await handleAdminUserCreate(request);
        }
        if (request.method === "DELETE") {
          const match = url.pathname.match(/^\/api\/admin\/users\/(.+)$/);
          if (match) {
            return await handleAdminUserDelete(request, decodeURIComponent(match[1]));
          }
        }
        return new Response(JSON.stringify({ error: "Not found" }), { status: 404, headers: { "content-type": "application/json" } });
      }

      const handler = await getServerEntry();
      const response = await handler.fetch(request, env, ctx);
      return await normalizeCatastrophicSsrResponse(response);
    } catch (error) {
      console.error(error);
      return new Response(renderErrorPage(), {
        status: 500,
        headers: { "content-type": "text/html; charset=utf-8" },
      });
    }
  },
};
