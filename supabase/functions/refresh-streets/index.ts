// Edge Function: descarga el callejero oficial de granada.org y sincroniza
// la tabla "streets" (solo cambian las calles nuevas o renombradas). Solo la
// puede ejecutar un administrador: la comprobación la hace la función SQL
// sync_streets() con el token del usuario.

import { createClient } from "npm:@supabase/supabase-js@2";

const SOURCE_URL = "https://www.granada.org/plano.nsf/callesGranada2.csv";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// Parser CSV con soporte de comillas (equivalente a Utilities.parseCsv).
function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = "";
  let quoted = false;

  for (let i = 0; i < text.length; i++) {
    const c = text[i];

    if (quoted) {
      if (c === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i++;
        } else {
          quoted = false;
        }
      } else {
        field += c;
      }
    } else if (c === '"') {
      quoted = true;
    } else if (c === ",") {
      row.push(field);
      field = "";
    } else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = "";
    } else {
      field += c;
    }
  }

  if (field !== "" || row.length) {
    row.push(field);
    rows.push(row);
  }

  return rows;
}

// "ABAD, CALLE" -> "Calle Abad" (misma transformación que el Apps Script).
function formatStreet(raw: string): string {
  const parts = raw.split(",");
  const name = parts.length > 1
    ? `${parts[1].trim()} ${parts[0].trim()}`
    : parts[0].trim();

  return name
    .toLocaleLowerCase("es-ES")
    .split(" ")
    .map((word) => word.charAt(0).toUpperCase() + word.slice(1))
    .join(" ");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization) {
    return json({ error: "No autorizado" }, 401);
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authorization } } },
  );

  const { data: isAdmin, error: adminError } = await supabase.rpc("is_admin");
  if (adminError || !isAdmin) {
    return json({ error: "No autorizado" }, 403);
  }

  // granada.org rechaza (403) peticiones sin cabeceras de navegador.
  const res = await fetch(SOURCE_URL, {
    headers: {
      "User-Agent":
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
      Accept: "text/csv,text/plain,*/*",
      "Accept-Language": "es-ES,es;q=0.9",
      Referer: "https://www.granada.org/plano.nsf",
    },
  });
  if (!res.ok) {
    return json({ error: `granada.org respondió ${res.status}` }, 502);
  }

  const text = new TextDecoder("iso-8859-1").decode(await res.arrayBuffer());

  // Columnas: "Calle", "Código", "Entidad de población"
  const items = parseCsv(text)
    .slice(1)
    .filter((row) => row[0]?.trim() && row[1]?.trim())
    .map((row) => ({ code: row[1].trim(), name: formatStreet(row[0]) }));

  const { data, error } = await supabase.rpc("sync_streets", { items });

  if (error) {
    return json({ error: error.message }, 500);
  }

  return json(data);
});
