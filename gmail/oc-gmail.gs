/**
 * Mis Pendientes · OC desde Gmail
 * Corre en TU cuenta de Google (script.google.com). Cada 10 min busca los correos de Yovany
 * sobre órdenes de compra y se los manda a tu Supabase, que lee el PDF y arma la OC.
 * También atiende los botones "Volver a revisar" de la app.
 *
 * Instalación: pega el token en TOKEN, guarda y ejecuta una vez "instalar".
 */
const URL_FN = 'https://gvlzrdydgcbsitlcznmh.supabase.co/functions/v1/oc-ingest';
const TOKEN = 'PEGA_AQUI_EL_TOKEN';
const BUSQUEDA = 'from:yovany.trejo@grupomr.mx (OC OR "orden de compra" OR pago OR pagos OR pedido)';
const MAX_PDF = 5 * 1024 * 1024;

function instalar() {
  ScriptApp.getProjectTriggers().forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('cada10min').timeBased().everyMinutes(10).create();
  // Primera carga: los últimos 4 meses (si se corta por tiempo, vuelve a ejecutar "instalar")
  const n = sincronizar_(BUSQUEDA + ' newer_than:120d', false);
  Logger.log('Listo. Correos enviados: ' + n);
}

function cada10min() {
  sincronizar_(BUSQUEDA + ' newer_than:3d', false);
  revisiones_();
}

// Atiende "Volver a revisar esta OC / toda la obra" pedidos desde la app
function revisiones_() {
  const r = llamar_({ accion: 'pendientes' });
  (r.revisiones || []).forEach(rev => {
    let log = [];
    try { log = sincronizar_(rev.gmail, true, true); }
    catch (e) { log = ['error: ' + e]; }
    llamar_({ accion: 'hecho', id: rev.id, resultado: (log.length ? log.join(' · ') : 'Sin correos nuevos') });
  });
}

function sincronizar_(consulta, forzar, devolverLog) {
  const props = PropertiesService.getScriptProperties();
  const hilos = GmailApp.search(consulta, 0, 100);
  const inicio = Date.now();
  let lote = [], tam = 0, enviados = 0, log = [];
  const vaciar = () => {
    if (!lote.length) return;
    try {
      const res = llamar_({ accion: 'correos', mensajes: lote });
      (res.log || []).forEach(l => log.push(l));
      lote.forEach(m => props.setProperty('m_' + m.id, '1'));
      enviados += lote.length;
    } catch (e) {
      // Si un correo falla no detiene los demás; se reintenta en la siguiente vuelta
      Logger.log('Falló "' + lote[0].asunto + '": ' + e);
      log.push('error en ' + lote[0].asunto);
    }
    lote = []; tam = 0;
  };
  hilos.forEach(h => h.getMessages().forEach(msg => {
    const id = msg.getId();
    if (!forzar && props.getProperty('m_' + id)) return;
    if (Date.now() - inicio > 4.5 * 60 * 1000) return; // Google corta a los 6 min; lo que falte va en la siguiente vuelta
    const adjuntos = msg.getAttachments({ includeInlineImages: false })
      .filter(a => /\.pdf$/i.test(a.getName()) && a.getSize() < MAX_PDF)
      .map(a => ({ nombre: a.getName(), b64: Utilities.base64Encode(a.getBytes()) }));
    const m = {
      id: id, threadId: h.getId(), de: msg.getFrom(), para: msg.getTo() + ' ' + msg.getCc(),
      fecha: msg.getDate().toISOString(), asunto: msg.getSubject() || '',
      cuerpo: (msg.getPlainBody() || '').slice(0, 20000), adjuntos: adjuntos,
    };
    const peso = adjuntos.reduce((s, a) => s + a.b64.length, 0) + m.cuerpo.length;
    if (tam + peso > 4 * 1024 * 1024) vaciar();
    lote.push(m); tam += peso;
    if (adjuntos.length || lote.length >= 8) vaciar(); // con PDF, de uno en uno (el servidor tiene poco tiempo por llamada)
  }));
  vaciar();
  return devolverLog ? log : enviados;
}

function llamar_(cuerpo) {
  const r = UrlFetchApp.fetch(URL_FN, {
    method: 'post', contentType: 'application/json', payload: JSON.stringify(cuerpo),
    headers: { 'x-gmail-token': TOKEN }, muteHttpExceptions: true,
  });
  if (r.getResponseCode() !== 200) throw new Error('Supabase ' + r.getResponseCode() + ': ' + r.getContentText());
  return JSON.parse(r.getContentText());
}
