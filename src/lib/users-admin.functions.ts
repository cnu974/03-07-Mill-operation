// Client-only user management functions (no longer using TanStack Start)
// These use Supabase client directly

type CreateInput = { email: string; password: string; full_name: string; role: string };

const ALLOWED_ROLES = new Set([
  "owner","procurement_manager","procurement_manager","production_operator","sales_executive","accounts",
]);

function validateCreateInput(input: CreateInput) {
  if (!input?.email) throw new Error("Username or email required");
  const raw = input.email.trim();
  const email = raw.includes("@") ? raw : `${raw.toLowerCase()}@mill.local`;
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error("Invalid username/email");
  if (!input?.password || input.password.length < 6) throw new Error("Password must be at least 6 characters");
  if (!input?.full_name || input.full_name.length < 1) throw new Error("Full name required");
  if (!ALLOWED_ROLES.has(input.role)) throw new Error("Invalid role");
  return { ...input, email };
}

export async function ownerCreateUser(input: CreateInput) {
  const validated = validateCreateInput(input);
  const response = await fetch("/api/admin/users", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      email: validated.email,
      password: validated.password,
      full_name: validated.full_name,
      role: validated.role,
    }),
  });

  if (!response.ok) {
    const body = await response.json().catch(() => null);
    throw new Error(body?.error || body?.message || "Failed to create user");
  }

  return await response.json();
}

export async function ownerDeleteUser(input: { user_id: string }) {
  if (!input?.user_id) throw new Error("user_id required");

  const response = await fetch(`/api/admin/users/${input.user_id}`, {
    method: "DELETE",
  });

  if (!response.ok) {
    const body = await response.json().catch(() => null);
    throw new Error(body?.error || body?.message || "Failed to delete user");
  }

  return { ok: true };
}
