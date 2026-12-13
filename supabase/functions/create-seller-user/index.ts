// Supabase Edge Function: create-seller-user
// Invites a seller only when the caller is an active administrator.
// Deploy with: supabase functions deploy create-seller-user
// Uses the platform-provided SUPABASE_SERVICE_ROLE_KEY; never expose it to the browser.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://emilianowz.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "Método no permitido." });

  try {
    const authorization = req.headers.get("Authorization") || "";
    if (!authorization.startsWith("Bearer ")) {
      return json(401, { error: "Falta la sesión de administrador." });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !anonKey || !serviceKey) {
      throw new Error("La función no está configurada correctamente en Supabase.");
    }

    const callerClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userError } = await callerClient.auth.getUser();
    if (userError || !userData.user) return json(401, { error: "La sesión no es válida." });

    const adminClient = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: profile, error: profileError } = await adminClient
      .from("profiles").select("role,active").eq("id", userData.user.id).single();

    if (profileError || !profile || profile.role !== "admin" || profile.active !== true) {
      return json(403, { error: "Solo un administrador activo puede crear vendedores." });
    }

    const body = await req.json();
    const email = String(body.email || "").trim().toLowerCase();
    const fullName = String(body.full_name || "").trim().slice(0, 120);
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return json(400, { error: "Ingresá un correo electrónico válido." });
    }
    if (!fullName) return json(400, { error: "Ingresá el nombre del vendedor." });

    const redirectTo = "https://emilianowz.github.io/lacteos_la_union/gestion/";
    const { data: invited, error: inviteError } = await adminClient.auth.admin.inviteUserByEmail(
      email,
      { data: { full_name: fullName }, redirectTo },
    );
    if (inviteError) {
      const message = inviteError.message.toLowerCase().includes("already")
        ? "Ese correo ya tiene una cuenta. No se creó otra invitación."
        : inviteError.message;
      return json(400, { error: message });
    }

    return json(200, {
      ok: true,
      user_id: invited.user?.id,
      email,
      message: "Invitación enviada. El vendedor debe abrir el correo y establecer su contraseña.",
    });
  } catch (error) {
    console.error("create-seller-user:", error);
    return json(500, { error: error instanceof Error ? error.message : "No se pudo crear el vendedor." });
  }
});
