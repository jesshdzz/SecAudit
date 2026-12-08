# Genera un reporte HTML5 autocontenido (sin JS ni recursos externos).
# Uso: awk -v host=H -v fecha=F -v distro=D -f report_html.awk summary.txt results.tsv > report.html
#   summary.txt  salida de stats.awk (clave=valor)
#   results.tsv  7 campos por tab: id modulo severidad estado titulo detalle sugerencia
BEGIN {
  FS = "\t"
  nsev = split("CRITICA ALTA MEDIA BAJA", SEV, " ")
  nst = split("FAIL WARN OK SKIP", ST, " ")
  nm = n = 0
}

# Se distingue por nombre de archivo: NR==FNR falla si el primero está vacío.
FILENAME == ARGV[1] {
  i = index($0, "=")
  if (i == 0) next
  k = substr($0, 1, i - 1)
  val = substr($0, i + 1)
  if (k ~ /^mod_/) { nm++; mods[nm] = substr(k, 5); modn[nm] = val + 0 }
  else sm[k] = val
  next
}
NF == 7 {
  n++
  for (i = 1; i <= 7; i++) f[n, i] = $i
}

function esc(t) {
  gsub(/&/, "\\&amp;", t)
  gsub(/</, "\\&lt;", t)
  gsub(/>/, "\\&gt;", t)
  gsub(/"/, "\\&quot;", t)
  gsub(/'/, "\\&#39;", t)
  return t
}
function txt(t) { return t == "-" ? "" : esc(t) }
function mcol(q) { return q <= 7 ? "var(--m" q ")" : "var(--ink2)" }
# v >= 0 con dos decimales y punto: printf "%.2f" usa la coma del locale (es_*) y rompe el CSS/SVG.
function dec(v) { v = int(v * 100 + 0.5); return int(v / 100) "." sprintf("%02d", v % 100) }

function fila(r) {
  print "<tr><td>" esc(f[r, 1]) "</td>" \
    "<td><span class=\"dot sev-" esc(f[r, 3]) "\"></span>" esc(f[r, 3]) "</td>" \
    "<td><span class=\"dot st-" esc(f[r, 4]) "\"></span>" esc(f[r, 4]) "</td>" \
    "<td>" esc(f[r, 2]) "</td>" \
    "<td><strong>" esc(f[r, 5]) "</strong><div class=\"sec2\">" txt(f[r, 6]) "</div></td>" \
    "<td>" txt(f[r, 7]) "</td></tr>"
}
function cabecera() {
  print "<div class=\"scroll\"><table><thead><tr><th>ID</th><th>Severidad</th><th>Estado</th><th>Módulo</th><th>Check</th><th>Sugerencia</th></tr></thead><tbody>"
}
function pie() { print "</tbody></table></div>" }

# Fila de barra horizontal; etq ya viene escapada, clase da el color (--c), pct es el ancho en %.
function brow(etq, clase, pct, val) {
  print "<div class=\"brow\" title=\"" etq ": " val "\"><span class=\"blabel\">" etq "</span><div class=\"lane\"><div class=\"bar " clase "\" style=\"width:" dec(pct) "%\"><span class=\"bval\">" val "</span></div></div></div>"
}

function tarjeta(punto, etiqueta, valor) {
  print "<div class=\"card\"><div class=\"lbl\">" (punto == "" ? "" : "<span class=\"dot st-" punto "\"></span>") etiqueta "</div><div class=\"num\">" valor "</div></div>"
}

function css() {
  print ":root{--bg:#f9f9f9;--surface:#ffffff;--ink:#191919;--ink2:#666666;--grid:#e7e7e7;--hair:rgba(11,11,11,.10);"
  print "--critica:#dc3c3d;--alta:#f18a59;--media:#fbb315;--baja:#257de0;"
  print "--fail:#dc3c3d;--warn:#fbb315;--ok:#0aac23;--skip:#9c9c9c;"
  print "--m1:#257de0;--m2:#f47230;--m3:#00b894;--m4:#f2a600;--m5:#ee7fac;--m6:#008a17;--m7:#6a4ce2}"
  print "@media (prefers-color-scheme:dark){:root{--bg:#0b0b0b;--surface:#191919;--ink:#efefef;--ink2:#9c9c9c;--grid:#303030;--hair:rgba(255,255,255,.10);"
  print "--m1:#338ced;--m2:#e76624;--m3:#00a888;--m4:#d28e05;--m5:#e24d8b;--m6:#0aac23;--m7:#9887ef}}"
  print "*{box-sizing:border-box}"
  print "body{margin:0;background:var(--bg);color:var(--ink);font-family:system-ui,-apple-system,\"Segoe UI\",sans-serif;line-height:1.45}"
  print ".wrap{max-width:1100px;margin:0 auto;padding:24px 16px}"
  print "h1{margin:0 0 4px;font-size:1.6rem}h2{font-size:1.15rem;margin:0 0 12px}"
  print ".sec2{color:var(--ink2);font-size:.9rem}"
  print "header,footer{margin-bottom:20px}footer{margin:28px 0 0;color:var(--ink2);font-size:.85rem}"
  print "section{margin-bottom:24px}"
  print ".cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:12px}"
  print ".card,figure.fig{background:var(--surface);border:1px solid var(--hair);border-radius:10px;padding:16px;margin:0}"
  print ".hero{grid-column:span 2}"
  print ".lbl{color:var(--ink2);font-size:.9rem;display:flex;align-items:center;gap:6px}"
  print ".num{font-size:1.8rem;font-weight:600}"
  print ".big{font-size:3.5rem;font-weight:700;line-height:1}.of{color:var(--ink2);font-size:1.2rem;margin-left:6px}"
  print ".tag{font-weight:600;margin:6px 0 10px}"
  print ".meter{height:8px;border-radius:4px;background:var(--grid);overflow:hidden}"
  print ".fill{height:100%;border-radius:4px}"
  print ".dot{display:inline-block;width:10px;height:10px;border-radius:50%;background:var(--c);margin-right:6px;flex:none}"
  print ".sev-CRITICA{--c:var(--critica)}.sev-ALTA{--c:var(--alta)}.sev-MEDIA{--c:var(--media)}.sev-BAJA{--c:var(--baja)}"
  print ".st-FAIL{--c:var(--fail)}.st-WARN{--c:var(--warn)}.st-OK{--c:var(--ok)}.st-SKIP{--c:var(--skip)}"
  print ".figs{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(420px,100%),1fr));gap:12px}"
  print "figure.wide{grid-column:1/-1}"
  print "figcaption{font-weight:600;margin-bottom:12px}"
  print ".brow{display:flex;align-items:center;gap:10px;margin-bottom:10px}"
  print ".blabel{width:80px;flex:none;font-size:.9rem}"
  print ".lane{flex:1;min-width:0;padding-right:3em}"
  print ".bar{position:relative;height:20px;border-radius:0 4px 4px 0;background:var(--c)}"
  print ".bval{position:absolute;left:100%;top:0;margin-left:6px;line-height:20px;color:var(--ink)}"
  print ".donut{display:flex;flex-wrap:wrap;align-items:center;gap:16px}"
  print ".donut svg{width:180px;height:180px;flex:none}"
  print ".dn{fill:var(--ink);font-size:7px;font-weight:700;text-anchor:middle}.dl{fill:var(--ink2);font-size:3px;text-anchor:middle}"
  print ".legend{list-style:none;margin:0;padding:0;flex:1;min-width:140px}"
  print ".legend li{display:flex;align-items:center;gap:8px;margin-bottom:6px}"
  print ".legend.inline{display:flex;flex-wrap:wrap;gap:16px;margin-bottom:12px}.legend.inline li{margin:0}"
  print ".sw{width:12px;height:12px;border-radius:3px;flex:none;background:var(--c)}"
  print ".stack{display:flex;gap:2px;background:none}.stack>i{display:block;height:100%;background:var(--c)}.stack>i:last-of-type{border-radius:0 4px 4px 0}"
  print ".scroll{overflow-x:auto}"
  print "table{width:100%;border-collapse:collapse;font-size:.9rem}"
  print "th,td{text-align:left;vertical-align:top;padding:8px 10px;border-bottom:1px solid var(--hair);overflow-wrap:anywhere}"
  print "th{color:var(--ink2);font-weight:600;white-space:nowrap}"
  print "td:nth-child(-n+4){white-space:nowrap}"
  print "details{background:var(--surface);border:1px solid var(--hair);border-radius:10px;padding:12px 16px}"
  print "summary{cursor:pointer;font-weight:600}"
  print "@keyframes grow{from{width:0}}"
  print "@keyframes seg{from{stroke-dasharray:0 100}}"
  print "@keyframes rise{from{opacity:0;transform:translateY(8px)}}"
  print ".fill,.bar{animation:grow .8s ease-out both}"
  print ".seg{animation:seg .8s ease-out both}"
  print ".card,figure.fig,.wrap>section{animation:rise .5s ease-out both}"
  print ".cards>:nth-child(2){animation-delay:.05s}.cards>:nth-child(3){animation-delay:.1s}.cards>:nth-child(4){animation-delay:.15s}"
  print ".cards>:nth-child(5){animation-delay:.2s}.cards>:nth-child(6){animation-delay:.25s}"
  print ".figs>:nth-child(2){animation-delay:.1s}.figs>:nth-child(3){animation-delay:.15s}.figs>:nth-child(4){animation-delay:.2s}.figs>:nth-child(5){animation-delay:.25s}"
  print ".wrap>section:nth-of-type(2){animation-delay:.1s}.wrap>section:nth-of-type(3){animation-delay:.2s}.wrap>section:nth-of-type(4){animation-delay:.3s}"
  print "@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation:none !important}}"
}

END {
  sc = sm["score"]
  hall = sm["hallazgos"] + 0
  print "<!DOCTYPE html>"
  print "<html lang=\"es\"><head><meta charset=\"utf-8\">"
  print "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
  print "<title>Reporte de auditoría — " esc(host) "</title>"
  print "<style>"
  css()
  print "</style></head><body><div class=\"wrap\">"

  # 1. cabecera
  subt = ""
  if (host != "") subt = esc(host)
  if (distro != "") subt = subt (subt == "" ? "" : " · ") esc(distro)
  if (fecha != "") subt = subt (subt == "" ? "" : " · ") esc(fecha)
  print "<header><h1>Reporte de auditoría de seguridad</h1><div class=\"sec2\">" subt "</div></header>"

  # 2. tarjetas
  print "<section class=\"cards\">"
  if (sc == "" || sc == "-") {
    print "<div class=\"card hero\"><div class=\"lbl\">Puntaje global</div><div><span class=\"big\">—</span></div></div>"
  } else {
    s = sc + 0
    if (s >= 80) { et = "Bueno"; col = "var(--ok)" }
    else if (s >= 50) { et = "Mejorable"; col = "var(--warn)" }
    else { et = "Deficiente"; col = "var(--fail)" }
    print "<div class=\"card hero\"><div class=\"lbl\">Puntaje global</div><div><span class=\"big\">" s "</span><span class=\"of\">/ 100</span></div>" \
      "<div class=\"tag\">" et "</div><div class=\"meter\"><div class=\"fill\" style=\"width:" s "%;background:" col "\"></div></div></div>"
  }
  tarjeta("", "Checks evaluados", (sm["total"] + 0) - (sm["skip"] + 0))
  tarjeta("FAIL", "Fallos", sm["fail"] + 0)
  tarjeta("WARN", "Advertencias", sm["warn"] + 0)
  tarjeta("OK", "Correctos", sm["ok"] + 0)
  tarjeta("SKIP", "Omitidos", sm["skip"] + 0)
  print "</section>"

  # 3. figuras
  print "<section class=\"figs\">"
  max = 1
  for (i = 1; i <= nst; i++) if (sm[tolower(ST[i])] + 0 > max) max = sm[tolower(ST[i])] + 0
  print "<figure class=\"fig\"><figcaption>Resultado de los checks</figcaption>"
  for (i = 1; i <= nst; i++) {
    c = sm[tolower(ST[i])] + 0
    brow(ST[i], "st-" ST[i], 100 * c / max, c)
  }
  print "</figure>"

  max = 1
  for (i = 1; i <= nsev; i++) if (sm["sev_" SEV[i]] + 0 > max) max = sm["sev_" SEV[i]] + 0
  print "<figure class=\"fig\"><figcaption>Hallazgos por severidad</figcaption>"
  for (i = 1; i <= nsev; i++) {
    c = sm["sev_" SEV[i]] + 0
    brow(SEV[i], "sev-" SEV[i], 100 * c / max, c)
  }
  print "</figure>"

  print "<figure class=\"fig\"><figcaption>Hallazgos por módulo</figcaption>"
  if (hall == 0) print "<p>Sin hallazgos</p>"
  else {
    print "<div class=\"donut\"><svg viewBox=\"0 0 42 42\" role=\"img\" aria-label=\"Hallazgos por módulo\">"
    print "<circle cx=\"21\" cy=\"21\" r=\"15.91549430918954\" fill=\"none\" style=\"stroke:var(--grid)\" stroke-width=\"6\"/>"
    print "<g transform=\"rotate(-90 21 21)\">"
    seg = 0
    for (i = 1; i <= nm; i++) if (modn[i] > 0) seg++
    acc = 0
    for (i = 1; i <= nm; i++) {
      if (modn[i] <= 0) continue
      p = 100 * modn[i] / hall
      L = p - (seg > 1 ? 0.5 : 0)
      off = acc > 0 ? "-" dec(acc) : "0"
      printf "<circle class=\"seg\" cx=\"21\" cy=\"21\" r=\"15.91549430918954\" fill=\"none\" style=\"stroke:%s\" stroke-width=\"6\" stroke-dasharray=\"%s %s\" stroke-dashoffset=\"%s\"><title>%s: %d hallazgos (%d%%)</title></circle>\n", mcol(i), dec(L), dec(100 - L), off, esc(mods[i]), modn[i], int(p + 0.5)
      acc += p
    }
    print "</g>"
    print "<text class=\"dn\" x=\"21\" y=\"22\">" hall "</text><text class=\"dl\" x=\"21\" y=\"26.5\">hallazgos</text></svg>"
    print "<ul class=\"legend\">"
    for (i = 1; i <= nm; i++)
      print "<li><span class=\"sw\" style=\"background:" mcol(i) "\"></span>" esc(mods[i]) " — " modn[i] "</li>"
    print "</ul></div>"
  }
  print "</figure>"

  print "<figure class=\"fig\"><figcaption>Puntaje por módulo</figcaption>"
  if (nm == 0) print "<p>Sin datos</p>"
  for (i = 1; i <= nm; i++) {
    v = sm["score_" mods[i]]
    if (v ~ /^[0-9]+$/) { v += 0; brow(esc(mods[i]), v >= 80 ? "st-OK" : v >= 50 ? "st-WARN" : "st-FAIL", v, v) }
    else brow(esc(mods[i]), "", 0, "—")
  }
  print "</figure>"

  print "<figure class=\"fig wide\"><figcaption>Estado por módulo</figcaption>"
  if (nm == 0) print "<p>Sin datos</p>"
  else {
    print "<ul class=\"legend inline\">"
    for (a = 1; a <= nst; a++) print "<li><span class=\"sw st-" ST[a] "\"></span>" ST[a] "</li>"
    print "</ul>"
    max = 1
    for (i = 1; i <= nm; i++) {
      tot[i] = 0
      for (a = 1; a <= nst; a++) cnt[i, a] = 0
      for (r = 1; r <= n; r++)
        if (f[r, 2] == mods[i])
          for (a = 1; a <= nst; a++) if (f[r, 4] == ST[a]) { cnt[i, a]++; tot[i]++ }
      if (tot[i] > max) max = tot[i]
    }
    for (i = 1; i <= nm; i++) {
      printf "<div class=\"brow\"><span class=\"blabel\">%s</span><div class=\"lane\"><div class=\"bar stack\" style=\"width:%s%%\">", esc(mods[i]), dec(100 * tot[i] / max)
      for (a = 1; a <= nst; a++)
        if (cnt[i, a] > 0) printf "<i class=\"st-%s\" style=\"flex:%d\" title=\"%s: %d\"></i>", ST[a], cnt[i, a], ST[a], cnt[i, a]
      print "<span class=\"bval\">" tot[i] "</span></div></div></div>"
    }
  }
  print "</figure></section>"

  # 4. hallazgos
  print "<section><h2>Hallazgos y sugerencias</h2>"
  if (hall == 0) print "<p>No se encontraron hallazgos</p>"
  else {
    cabecera()
    for (a = 1; a <= 2; a++)
      for (b = 1; b <= nsev; b++)
        for (i = 1; i <= n; i++)
          if (f[i, 4] == ST[a] && f[i, 3] == SEV[b]) fila(i)
    pie()
  }
  print "</section>"

  # 5. sin hallazgos
  print "<section><details><summary>Checks sin hallazgos (" (sm["ok"] + 0) + (sm["skip"] + 0) ")</summary>"
  cabecera()
  for (a = 3; a <= nst; a++)
    for (i = 1; i <= n; i++)
      if (f[i, 4] == ST[a]) fila(i)
  pie()
  print "</details></section>"

  # 6. pie
  print "<footer>Generado por auditor-linux</footer>"
  print "</div></body></html>"
}
