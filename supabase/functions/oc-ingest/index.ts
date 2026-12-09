// Recibe correos de Gmail (los manda el script de Google de Adonis) y arma las OC por obra.
// Acciones: "pendientes" (revisiones pedidas desde la app), "correos" (mensajes con PDFs), "hecho".
import { createClient } from "npm:@supabase/supabase-js@2";
import { lineasPDF, parseOC } from "./parse_oc.ts";

type Adjunto = { nombre: string; b64: string };
type Msg = {
  id: string; threadId: string; de: string; para?: string; fecha: string; asunto: string; cuerpo: string;
  adjuntos?: Adjunto[];
};

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const YOVANY = /yovany/i;
const norm = (s: string) =>
  s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/\b(sa|de|cv|s\.a\.|c\.v\.)\b/g, "")
    .replace(/[^a-z0-9]+/g, " ").trim();
const b64ToBytes = (b: string) => Uint8Array.from(atob(b), (c) => c.charCodeAt(0));

async function config(clave: string) {
  const { data } = await db.from("avisos_config").select("valor").eq("clave", clave).maybeSingle();
  return data?.valor as string | undefined;
}

// Trozo del cuerpo que habla de una OC: desde "OC 11407" hasta la siguiente "OC nnnn".
function trozoOC(cuerpo: string, num: string) {
  const re = new RegExp(`OC\\s*0*${num}\\b`, "i");
  const m = cuerpo.match(re);
  if (!m || m.index === undefined) return null;
  const resto = cuerpo.slice(m.index + m[0].length);
  const sig = resto.search(/\bOC\s*\d{3,7}\b/i);
  return m[0] + (sig >= 0 ? resto.slice(0, sig) : resto.slice(0, 300));
}

// "OC 11407 - Cot 5920004 - Transportes Lock @Adonis Castillo" → "Transportes Lock"
function proyectoDeTrozo(t: string) {
  const antes = t.split("@")[0].replace(/[*_]/g, " ");
  const partes = antes.split(/\s[-–]\s/).map((p) => p.trim()).filter(Boolean);
  const p = partes.filter((x) => !/^OC\s*\d/i.test(x) && !/^Cot\.?\s/i.test(x)).pop();
  return p && p.length > 2 ? p.replace(/\s+/g, " ") : null;
}

function estadoDe(m: Msg): "pagada" | "pedida" | null {
  if (!YOVANY.test(m.de)) return null;
  if (/pago/i.test(m.asunto) || /\bpagad[oa]s?\b/i.test(m.cuerpo.slice(0, 600))) return "pagada";
  if (/pedido|orden/i.test(m.asunto) || /\bOC\b/.test(m.cuerpo)) return "pedida";
  return null;
}

async function procesar(uid: string, m: Msg) {
  const fecha = new Date(m.fecha);
  const dia = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Mexico_City" }).format(fecha);
  const estado = estadoDe(m);
  const { data: grupos } = await db.from("groups").select("id,name,codigo").eq("user_id", uid).eq("space", "w");
  const obras = (grupos ?? []).filter((g) => g.codigo);
  const tocadas = new Set<string>();
  const log: string[] = [];

  // 1) PDFs de OC adjuntos
  for (const a of m.adjuntos ?? []) {
    if (!/\.pdf$/i.test(a.nombre)) continue;
    let oc;
    const bytes = b64ToBytes(a.b64);
    try { oc = parseOC(await lineasPDF(bytes)); } catch (_) { continue; }
    if (!oc.numero || (oc.partidas.length === 0 && !oc.total)) continue;
    const trozo = trozoOC(m.cuerpo, oc.numero);
    const mia = (trozo && /adonis/i.test(trozo)) || oc.notas.some((n: string) => /adonis/i.test(n)) ||
      (oc.obra && obras.some((g) => g.codigo === oc.obra));
    if (!mia) { log.push(`OC ${oc.numero}: no es tuya`); continue; }
    const proyecto = trozo ? proyectoDeTrozo(trozo) : null;

    // Obra: por número en el PDF, si no por nombre del proyecto en el correo
    let obra = oc.obra ? obras.find((g) => g.codigo === oc.obra) : undefined;
    if (!obra && oc.obra) {
      // Obra nueva: "para O0060 C3240 P01 Nombre del cliente"
      const n = oc.notas.join(" ").match(/para\s+(O0\d{3})\s+(C\d+)?\s*(P\d+)?\s*(.*)$/i);
      const nombre = (n?.[4] || proyecto || oc.obra).replace(/\s{2,}.*$/, "").trim();
      const { data: g } = await db.from("groups").insert({
        id: `obra-${oc.obra}`, user_id: uid, name: nombre, space: "w", color: "#475569",
        codigo: oc.obra, cliente: n?.[2] ?? null, propuesta: n?.[3] ?? null,
      }).select("id,name,codigo").single();
      if (g) { obra = g; obras.push(g); log.push(`obra nueva ${oc.obra}`); }
    }
    if (!obra && proyecto) {
      const p = norm(proyecto);
      obra = obras.find((g) => norm(g.name).includes(p) || p.includes(norm(g.name)));
    }

    const { data: prev } = await db.from("ocs").select("id,estado_auto,group_id,pdf_path").eq("user_id", uid)
      .eq("numero", oc.numero).maybeSingle();
    const path = `${uid}/OC ${oc.numero}.pdf`;
    await db.storage.from("oc-pdf").upload(path, bytes, { contentType: "application/pdf", upsert: true });
    const fila: Record<string, unknown> = {
      user_id: uid, numero: oc.numero, proveedor: oc.proveedor, fecha: oc.fecha, total: oc.total, moneda: oc.moneda,
      cotizacion: oc.cotizacion, obra_codigo: oc.obra ?? obra?.codigo ?? null, proyecto_txt: proyecto,
      gmail_thread: m.threadId, pdf_path: path, updated_at: new Date().toISOString(),
    };
    if (!prev?.group_id && obra) fila.group_id = obra.id;
    if (estado && !(prev?.estado_auto === "pagada" && estado === "pedida")) {
      fila.estado_auto = estado; fila.estado_auto_at = dia; fila.estado_auto_fuente = m.asunto.slice(0, 200);
    }
    const { data: guardada, error } = await db.from("ocs").upsert(fila, { onConflict: "user_id,numero" })
      .select("id").single();
    if (error || !guardada) { log.push(`OC ${oc.numero}: error ${error?.message}`); continue; }
    const { count } = await db.from("oc_partidas").select("pos", { count: "exact", head: true }).eq("oc_id", guardada.id);
    if (!count) {
      await db.from("oc_partidas").insert(oc.partidas.map((p: any, i: number) => ({
        oc_id: guardada.id, pos: i + 1, user_id: uid, clave: p.clave, descripcion: p.descripcion, cantidad: p.cantidad,
      })));
    }
    tocadas.add(guardada.id);
    log.push(`OC ${oc.numero}${prev ? " actualizada" : " nueva"}${obra ? " → " + obra.codigo : " (sin obra)"}`);
  }

  // 2) Correos sin PDF: mismo hilo o que mencionan una OC que ya es tuya
  const nums = [...new Set([...(m.asunto + "\n" + m.cuerpo).matchAll(/\bOC\s*0*(\d{4,6})\b/gi)].map((x) => x[1]))];
  const { data: rel } = await db.from("ocs").select("id,numero,estado_auto").eq("user_id", uid)
    .or(`gmail_thread.eq.${m.threadId}${nums.length ? `,numero.in.(${nums.join(",")})` : ""}`);
  for (const o of rel ?? []) {
    tocadas.add(o.id);
    if (estado === "pagada" && o.estado_auto !== "pagada" && nums.includes(o.numero)) {
      await db.from("ocs").update({ estado_auto: "pagada", estado_auto_at: dia, estado_auto_fuente: m.asunto.slice(0, 200) })
        .eq("id", o.id);
      log.push(`OC ${o.numero}: pagada`);
    }
  }
  const snippet = m.cuerpo.replace(/\s+/g, " ").replace(/^(buen(os)? d[ií]as?|buenas tardes|hola)[,.!\s]*/i, "").slice(0, 220);
  for (const id of tocadas) {
    await db.from("oc_correos").upsert({
      oc_id: id, msg_id: m.id, user_id: uid, de: m.de.slice(0, 200), fecha: fecha.toISOString(),
      asunto: m.asunto.slice(0, 300), snippet, thread_id: m.threadId,
    }, { onConflict: "oc_id,msg_id" });
    const { data: o } = await db.from("ocs").select("ultimo_correo").eq("id", id).single();
    if (!o?.ultimo_correo || new Date(o.ultimo_correo) < fecha) {
      await db.from("ocs").update({ ultimo_correo: fecha.toISOString() }).eq("id", id);
    }
  }
  return log;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("no", { status: 405 });
  const token = req.headers.get("x-gmail-token") ?? "";
  const [esperado, uid] = await Promise.all([config("gmail_token"), config("gmail_user_id")]);
  if (!esperado || token !== esperado || !uid) return new Response("no", { status: 401 });
  try {
    const body = await req.json();
    if (body.accion === "pendientes") {
      const { data } = await db.from("oc_revisiones").select("id,consulta").eq("user_id", uid).is("tomado", null)
        .order("creado").limit(10);
      const out = [];
      for (const r of data ?? []) {
        await db.from("oc_revisiones").update({ tomado: new Date().toISOString() }).eq("id", r.id);
        let q = r.consulta.trim();
        const g = /^O0\d{3}$/i.test(q)
          ? (await db.from("groups").select("name").eq("user_id", uid).eq("codigo", q.toUpperCase()).maybeSingle()).data
          : null;
        if (/^\d{3,7}$/.test(q)) q = `"OC ${q}" OR "OC${q}" OR "OC-${q}"`;
        else if (g) q = `"${r.consulta}" OR "${g.name}"`;
        out.push({ id: r.id, gmail: `(${q}) newer_than:365d` });
      }
      return Response.json({ revisiones: out });
    }
    if (body.accion === "hecho") {
      await db.from("oc_revisiones").update({ hecho: new Date().toISOString(), resultado: String(body.resultado ?? "").slice(0, 500) })
        .eq("id", body.id).eq("user_id", uid);
      return Response.json({ ok: true });
    }
    if (body.accion === "correos") {
      const log: string[] = [];
      for (const m of (body.mensajes ?? []) as Msg[]) log.push(...await procesar(uid, m));
      return Response.json({ ok: true, log });
    }
    return new Response("accion desconocida", { status: 400 });
  } catch (e) {
    console.error(e);
    return new Response(String((e as Error).message ?? e), { status: 500 });
  }
});
