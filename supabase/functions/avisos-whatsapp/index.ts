// Avisos por Telegram (la función conserva el nombre avisos-whatsapp): resumen de las 8 am y recordatorios de tareas con hora.
// Lo dispara pg_cron con un token interno; el token del bot vive como secreto de Supabase.
import { createClient } from "npm:@supabase/supabase-js@2";

const TZ = "America/Mexico_City";
const fmtDia = (d: Date) => new Intl.DateTimeFormat("en-CA", { timeZone: TZ }).format(d);
const addD = (ymd: string, n: number) => {
  const [y, m, d] = ymd.split("-").map(Number);
  const x = new Date(Date.UTC(y, m - 1, d + n));
  return x.toISOString().slice(0, 10);
};
const largo = (ymd: string) => {
  const [y, m, d] = ymd.split("-").map(Number);
  const s = new Intl.DateTimeFormat("es-MX", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" })
    .format(new Date(Date.UTC(y, m - 1, d)));
  return s[0].toUpperCase() + s.slice(1);
};
const minutosAhora = () => {
  const p = new Intl.DateTimeFormat("en-GB", { timeZone: TZ, hour: "2-digit", minute: "2-digit", hour12: false })
    .format(new Date()).split(":").map(Number);
  return (p[0] % 24) * 60 + p[1];
};

type T = {
  id: string; title: string; space: string; group_id: string | null; date: string | null; time: string | null;
  rem: number | null; prio: string; status: string; done: boolean; done_at: string | null; waiting_since: string | null;
};

// Telegram: el bot se crea con @BotFather y su token va en el secreto TELEGRAM_TOKEN.
// El chat se descubre solo la primera vez (el primer chat privado que le escribió al bot) y se guarda en avisos_config.
type DB = ReturnType<typeof createClient>;
const tg = async (metodo: string, body?: Record<string, unknown>) => {
  const token = Deno.env.get("TELEGRAM_TOKEN");
  if (!token) throw new Error("Falta el secreto TELEGRAM_TOKEN");
  const r = await fetch(`https://api.telegram.org/bot${token}/${metodo}`, {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body ?? {}),
  });
  const j = await r.json();
  if (!j.ok) throw new Error(`Telegram respondió: ${j.description ?? r.status}`);
  return j.result;
};
async function chatId(db: DB): Promise<string> {
  const env = Deno.env.get("TELEGRAM_CHAT_ID");
  if (env) return env;
  const { data } = await db.from("avisos_config").select("valor").eq("clave", "telegram_chat").maybeSingle();
  if (data?.valor) return data.valor;
  const ups = (await tg("getUpdates")) as Array<{ message?: { chat?: { id: number; type: string } } }>;
  const chat = ups.map((u) => u.message?.chat).find((c) => c?.type === "private");
  if (!chat) throw new Error("Todavía nadie le ha escrito al bot: mándale /start en Telegram");
  await db.from("avisos_config").upsert({ clave: "telegram_chat", valor: String(chat.id) });
  return String(chat.id);
}
const esc = (x: string) => x.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
let DBREF: DB;
async function enviar(texto: string) {
  const html = esc(texto.slice(0, 4000)).replace(/\*([^*\n]+)\*/g, "<b>$1</b>");
  await tg("sendMessage", { chat_id: await chatId(DBREF), text: html, parse_mode: "HTML" });
}

Deno.serve(async (req) => {
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  DBREF = db;
  const token = req.headers.get("x-avisos-token") ?? "";
  const { data: ok } = await db.rpc("avisos_token_ok", { t: token });
  if (!ok) return new Response("no", { status: 401 });

  const tipo = new URL(req.url).searchParams.get("tipo") ?? "";
  const hoy = fmtDia(new Date());
  try {
    if (tipo === "prueba") {
      await enviar("✅ *Listo, Adonis.* Ya te puedo escribir por aquí.\nRecibirás el resumen a las 8 am y los recordatorios de tus tareas con hora.");
      return new Response("ok");
    }

    const { data: grupos } = await db.from("groups").select("id,name");
    const gName = new Map((grupos ?? []).map((g) => [g.id, g.name]));
    const linea = (t: T, conFecha = false) =>
      `• ${t.time ? t.time + " " : ""}${t.title}` +
      (t.group_id && gName.get(t.group_id) ? ` (${gName.get(t.group_id)})` : "") +
      (t.prio === "alta" && !t.done ? " ‼️" : "") +
      (conFecha && t.date ? ` — ${t.date.slice(8)}/${t.date.slice(5, 7)}` : "");

    if (tipo === "recordatorios") {
      const { data } = await db.from("tasks").select("*").eq("date", hoy).eq("done", false).not("time", "is", null);
      const ahora = minutosAhora();
      const toca = ((data ?? []) as T[]).filter((t) => {
        const [h, m] = (t.time ?? "").split(":").map(Number);
        if (isNaN(h)) return false;
        const aviso = h * 60 + m - (t.rem ?? 15);
        return aviso <= ahora && aviso > ahora - 15; // ventana de 15 min por si el programador se retrasa
      });
      if (!toca.length) return new Response("nada");
      const { data: ya } = await db.from("avisos_enviados").select("task_id").eq("fecha", hoy)
        .in("task_id", toca.map((t) => t.id));
      const enviados = new Set((ya ?? []).map((x) => x.task_id));
      for (const t of toca.filter((t) => !enviados.has(t.id))) {
        const [h, m] = (t.time ?? "").split(":").map(Number);
        const faltan = h * 60 + m - ahora;
        await enviar(`⏰ ${faltan > 0 ? `En ${faltan} min` : "Ahora"}: ${t.title} (${t.time})` +
          (t.group_id && gName.get(t.group_id) ? `\n${gName.get(t.group_id)}` : ""));
        await db.from("avisos_enviados").insert({ task_id: t.id, fecha: hoy });
      }
      return new Response("ok");
    }

    if (tipo === "resumen") {
      const ayer = addD(hoy, -1);
      const { data } = await db.from("tasks").select("*")
        .or(`done.eq.false,date.eq.${ayer},done_at.gte.${ayer}T06:00:00Z`);
      const ts = (data ?? []) as T[];
      const orden = (a: T, b: T) => (a.time ?? "99").localeCompare(b.time ?? "99") || a.title.localeCompare(b.title);
      const hechasAyer = ts.filter((t) => t.done && (t.date === ayer ||
        (t.done_at && fmtDia(new Date(t.done_at)) === ayer)));
      const quedaron = ts.filter((t) => !t.done && t.date === ayer);
      const out: string[] = [`☀️ *Buenos días, Adonis* — ${largo(hoy)}`];
      out.push(`\n*AYER*\n✅ Hechas: ${hechasAyer.length}` +
        (hechasAyer.length ? "\n" + hechasAyer.slice(0, 8).map((t) => linea(t)).join("\n") : ""));
      if (quedaron.length) out.push(`⏳ Quedaron pendientes:\n${quedaron.slice(0, 10).map((t) => linea(t)).join("\n")}`);
      for (const [sp, nombre] of [["w", "TRABAJO"], ["p", "PERSONAL"]]) {
        const hoyT = ts.filter((t) => t.space === sp && !t.done && t.date === hoy).sort(orden);
        const atras = ts.filter((t) => t.space === sp && !t.done && t.date && t.date < ayer).sort(orden);
        let s = `\n*${nombre}*`;
        s += hoyT.length ? `\n${hoyT.map((t) => linea(t)).join("\n")}` : "\nNada para hoy.";
        if (atras.length) s += `\nAtrasados (${atras.length}):\n${atras.slice(0, 8).map((t) => linea(t, true)).join("\n")}`;
        out.push(s);
      }
      const esperando = ts.filter((t) => !t.done && t.status === "waiting")
        .sort((a, b) => (a.waiting_since ?? "").localeCompare(b.waiting_since ?? ""));
      if (esperando.length) {
        out.push(`\n⌛ *Esperando respuesta*\n${esperando.slice(0, 8).map((t) => {
          const dias = t.waiting_since
            ? Math.round((Date.parse(hoy) - Date.parse(t.waiting_since)) / 864e5) : 0;
          return `• ${t.title} — ${dias} día${dias === 1 ? "" : "s"}`;
        }).join("\n")}`);
      }
      await enviar(out.join("\n"));
      return new Response("ok");
    }
    return new Response("tipo desconocido", { status: 400 });
  } catch (e) {
    console.error(String((e as Error).message ?? e));
    return new Response(String((e as Error).message ?? e), { status: 500 });
  }
});
