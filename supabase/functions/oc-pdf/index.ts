// Abre o descarga los PDF de OC desde la app de Windows, que no tiene sesión de Supabase.
// La app crea por SQL un enlace de un solo uso en oc_links (vale 10 minutos) y abre
// /oc-pdf?t=TOKEN: con oc_id redirige al PDF; con group_id descarga un ZIP con los PDF de la obra.
import { createClient } from "npm:@supabase/supabase-js@2";
import { zipSync } from "npm:fflate@0.8";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const txt = (m: string, status = 400) =>
  new Response(`<meta charset="utf-8"><p style="font:16px system-ui;padding:24px">${m}</p>`, {
    status,
    headers: { "content-type": "text/html; charset=utf-8" },
  });

Deno.serve(async (req) => {
  const t = new URL(req.url).searchParams.get("t") ?? "";
  if (!/^[a-z0-9]{24,64}$/.test(t)) return txt("Enlace inválido.");
  const { data: l } = await db.from("oc_links").select("user_id,oc_id,group_id,creado").eq("token", t).maybeSingle();
  if (!l || Date.now() - new Date(l.creado).getTime() > 10 * 60 * 1000) {
    return txt("Este enlace ya venció. Vuelve a tocar el botón en la app.", 410);
  }
  await db.from("oc_links").delete().lt("creado", new Date(Date.now() - 60 * 60 * 1000).toISOString());

  if (l.oc_id) {
    const { data: o } = await db.from("ocs").select("pdf_path").eq("id", l.oc_id).eq("user_id", l.user_id).maybeSingle();
    if (!o?.pdf_path) return txt("Esta OC no tiene PDF guardado.", 404);
    const { data: s } = await db.storage.from("oc-pdf").createSignedUrl(o.pdf_path, 600);
    if (!s?.signedUrl) return txt("No encontré el PDF.", 404);
    return Response.redirect(s.signedUrl, 302);
  }

  const { data: g } = await db.from("groups").select("codigo,name").eq("id", l.group_id).eq("user_id", l.user_id).maybeSingle();
  const { data: ocs } = await db.from("ocs").select("numero,proveedor,pdf_path").eq("group_id", l.group_id)
    .eq("user_id", l.user_id).not("pdf_path", "is", null);
  if (!ocs?.length) return txt("Esta obra no tiene PDF de OC.", 404);
  const files: Record<string, Uint8Array> = {};
  for (const o of ocs) {
    const { data } = await db.storage.from("oc-pdf").download(o.pdf_path!);
    if (!data) continue;
    const prov = (o.proveedor ?? "").replace(/[,.].*$/, "").replace(/[^\p{L}\p{N} ]/gu, "").trim().slice(0, 30);
    files[`OC ${o.numero}${prov ? " " + prov : ""}.pdf`] = new Uint8Array(await data.arrayBuffer());
  }
  const nombre = `${g?.codigo ?? "Obra"} ${(g?.name ?? "").replace(/[^\p{L}\p{N} ]/gu, "").trim()} OC.zip`.trim();
  return new Response(zipSync(files, { level: 0 }), {
    headers: {
      "content-type": "application/zip",
      "content-disposition": `attachment; filename*=UTF-8''${encodeURIComponent(nombre)}`,
    },
  });
});
