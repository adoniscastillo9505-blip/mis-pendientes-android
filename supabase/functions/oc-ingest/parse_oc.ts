// Lee el PDF de una OC del ERP de M+R: líneas por posición y campos por patrón.
import { getDocumentProxy } from "npm:unpdf@1";
export async function lineasPDF(bytes: Uint8Array) {
  const pdf = await getDocumentProxy(bytes);
  const out: string[] = [];
  for (let p = 1; p <= pdf.numPages; p++) {
    const page = await pdf.getPage(p);
    const tc = await page.getTextContent();
    const items = (tc.items as any[]).filter((i: any) => i.str && i.str.trim()).map((i: any) => ({ x: i.transform[4], y: i.transform[5], s: i.str, w: i.width }));
    items.sort((a, b) => b.y - a.y || a.x - b.x);
    const filas: { y: number; items: any[] }[] = [];
    for (const it of items) {
      const f = filas.find((r) => Math.abs(r.y - it.y) < 2.5);
      if (f) f.items.push(it); else filas.push({ y: it.y, items: [it] });
    }
    for (const f of filas) {
      f.items.sort((a, b) => a.x - b.x);
      let txt = '', fin = null;
      for (const it of f.items) {
        if (fin !== null) txt += it.x - fin > 6 ? '  ' : (it.x - fin > 0.8 ? ' ' : '');
        txt += it.s; fin = it.x + it.w;
      }
      out.push(txt.replace(/\s+$/, ''));
    }
  }
  return out;
}

const num = (s: string) => Number(String(s).replace(/,/g, ''));

export function parseOC(lineas: string[]) {
  const todo = lineas.join('\n');
  const r: any = { numero: null, fecha: null, proveedor: null, total: null, moneda: null, obra: null, cotizacion: null, partidas: [], notas: [] };
  const mNum = todo.match(/ORDEN\s*No\.?\s*:?\s*(\d{3,7})/i); if (mNum) r.numero = mNum[1];
  const mF = todo.match(/Fecha:\s*(\d{1,2})\/(\d{1,2})\/(\d{4})/); if (mF) r.fecha = `${mF[3]}-${mF[2].padStart(2, '0')}-${mF[1].padStart(2, '0')}`;
  const iProv = lineas.findIndex((l) => /^\s*Proveedor:/i.test(l));
  if (iProv >= 0) r.proveedor = (lineas[iProv + 1] || '').split(/\s{2,}/)[0].trim() || null;
  const mT = todo.match(/\bTotal\s+([\d,]+\.\d{2})/); if (mT) r.total = num(mT[1]);
  if (/D[ÓO]LARES|\bUSD\b/i.test(todo)) r.moneda = 'USD'; else if (/PESOS|M\.N\./i.test(todo)) r.moneda = 'MXN';
  const mO = todo.match(/\bO0\d{3}\b/); if (mO) r.obra = mO[0];
  const mC = todo.match(/Cotizaci[oó]n\s+([A-Z0-9-]+)/i) || todo.match(/\b(CVMX-\d+)/); if (mC) r.cotizacion = mC[1];
  const mSol = todo.match(/Material solicitado por ([^\n]+?) para ([^\n]+)/i); if (mSol) r.notas.push(mSol[0].trim());
  // Partidas: "9.0000 ACC-AUN-05  Abrazadera ...  0.00  6.920000  62.28"
  const reP = /^\s*([\d,]+\.\d{2,4})\s+([A-Z]{2,4}-[A-Z0-9]{2,4}-\d{1,3})\s+(.+?)\s+([\d.]+)\s+([\d,]+\.\d+)\s+([\d,]+\.\d{2})\s*$/;
  for (const l of lineas) {
    const m = l.match(reP);
    if (!m) continue;
    if (/^SV-/.test(m[2])) continue; // fletes y servicios fuera
    r.partidas.push({ clave: m[2], descripcion: m[3].trim(), cantidad: num(m[1]) });
  }
  return r;
}
