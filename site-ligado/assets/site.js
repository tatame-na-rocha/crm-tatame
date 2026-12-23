/* Liga o site ao CRM: conta acessos e cliques no WhatsApp e registra quem preenche o formulário.
   Não usa cookies e não identifica visitantes. Se o CRM estiver fora do ar, o site continua igual. */
(function () {
  var me = document.currentScript, url = me && me.getAttribute("data-url"), key = me && me.getAttribute("data-key");
  if (!url || !key) return;
  function send(fn, p) {
    try { fetch(url + "/rest/v1/rpc/" + fn, { method: "POST", keepalive: true, headers: { apikey: key, "Content-Type": "application/json" }, body: JSON.stringify({ p: p }) }).catch(function () {}); } catch (e) { /* o site não pode parar por causa disso */ }
  }
  var s; try { s = sessionStorage.getItem("tnr_s"); } catch (e) { s = null; }
  if (!s) { s = (Date.now().toString(36) + Math.random().toString(36).slice(2, 12)).slice(0, 40); try { sessionStorage.setItem("tnr_s", s); } catch (e) { /* sem armazenamento */ } }
  function origem() {
    var q = new URLSearchParams(location.search), u = q.get("utm_source"); if (u) return u.slice(0, 60);
    if (q.get("fbclid")) return "Facebook ou Instagram"; if (q.get("gclid")) return "Google Ads";
    var h = ""; try { h = document.referrer ? new URL(document.referrer).hostname.replace(/^www\./, "") : ""; } catch (e) { h = ""; }
    if (!h || h === location.hostname.replace(/^www\./, "")) return "";
    if (/instagram/.test(h)) return "Instagram"; if (/facebook|fb\./.test(h)) return "Facebook"; if (/google\./.test(h)) return "Google"; if (/whatsapp|wa\.me/.test(h)) return "WhatsApp"; return h;
  }
  var src = origem();
  function track(ev) { send("site_track", { session: s, event: ev, path: location.pathname, referrer: document.referrer.split("?")[0], source: src, device: matchMedia("(pointer:coarse)").matches ? "celular" : "computador" }); }
  track("visita");
  document.addEventListener("click", function (e) { var a = e.target.closest && e.target.closest('a[href*="wa.me"],a[href*="api.whatsapp.com"]'); if (a) track("whatsapp"); }, true);

  // o formulário do site guarda as escolhas só no JavaScript dele; aqui acompanhamos os mesmos cliques
  var form = document.querySelector("#formulario"); if (!form) return;
  var esc = { tipo: "exp", turma: "", dia: "" };
  form.addEventListener("click", function (e) {
    var b = e.target.closest && e.target.closest('button[type="button"]'); if (!b) return;
    if (b.hasAttribute("data-tipo")) esc.tipo = b.getAttribute("data-tipo"); else if (b.hasAttribute("data-turma")) esc.turma = b.getAttribute("data-turma");
    else if (b.hasAttribute("data-dia")) { var d = b.getAttribute("data-dia"); esc.dia = esc.dia === d ? "" : d; }
  }, true);
  form.addEventListener("submit", function () {
    function v(n) { var i = form.querySelector('[name="' + n + '"]'); return i ? i.value.trim() : ""; }
    var menor = esc.turma === "Kids" || esc.turma === "Infantil"; if (!esc.turma || !v("nome") || (menor && !v("resp"))) return; // o próprio site mostra o erro
    track("formulario");
    send("site_lead", { name: v("nome"), age: (v("idade").match(/\d+/) || [""])[0], guardian: menor ? v("resp") : "", phone: v("telefone"), interest: esc.tipo === "exp" ? "Aula experimental" : "Matrícula", class_name: esc.turma, day: esc.tipo === "exp" ? esc.dia : "" });
  }, true);
})();
