#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root y vt_real_home los define harness.sh
# tests/test-cli.sh — el CLI `vitals` y el badge 3IA de la statusline.
#
# Lo que esto vigila, por orden:
#   A  vitals_fmt_age: días a partir de 48 h, una sola definición (la de la
#      librería), y el plugin de barra de menú cargándola sin romperse
#   B  subcomandos: `help` ayuda, uno desconocido falla en voz alta
#   C  el listado sin procesos por archivo: líneas vacías o ausentes, cwd con
#      espacios, el contrato de 5 campos de --porcelain, el recorte del nombre
#   D  `vitals ai --live`: la sonda de claude lleva VITALS_PROBE=1, un fallo
#      se reintenta una vez, el detalle queda en el cache sin la API key, y la
#      línea 1 del cache no cambia de formato
#   E  la statusline: un cache con fallos se refresca a los
#      VITALS_AI_RETRY_MINUTES, uno sano espera sus horas
#   F  la reconciliación no pregunta a herdr por las sesiones de iTerm2 puro
#   G  `vitals watch`: sin terminal imprime una vez y sale, el intervalo se
#      valida, sin sesiones no muere, y en una terminal repinta sin `clear` y
#      deja el cursor como estaba
#
# NINGUNA prueba llama a una IA real: `claude`, `codex` y `curl` son dobles en
# $VT_JAIL/bin, que va primero en el PATH de la jaula, y antes de cada corrida
# se comprueba que es ahí donde resuelven. El `vitals` que la statusline lanza
# para refrescar es también un doble.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

uuid_falso="6F9619FF-8B86-D011-B42D-00C04FC964FF"
tab=$(printf '\t')

# Un binario cuyo entorno SÍ enseña `ps` (ver herdr_pending_cwds): macOS lo
# oculta para los binarios de Apple (sleep, bash, perl), así que hace falta uno
# de terceros para hacer de `claude`. Se busca con el PATH de verdad, antes de
# que la jaula lo recorte. Si no hay ninguno, la tanda F se salta y lo dice.
vt_envbin=""; vt_envargs=()
for cand in python3 node; do
  b=$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v "$cand" 2>/dev/null) || continue
  case "$cand" in
    python3) args=(-c 'import time; time.sleep(120)') ;;
    *)       args=(-e 'setTimeout(function () {}, 120000)') ;;
  esac
  "$b" "${args[@]}" >/dev/null 2>&1 &
  probe=$!
  sleep 0.4
  case " $(ps eww -o command= -p "$probe" 2>/dev/null) " in
    *" PATH="*) vt_envbin="$b"; vt_envargs=("${args[@]}") ;;
  esac
  kill "$probe" 2>/dev/null; wait "$probe" 2>/dev/null
  [ -n "$vt_envbin" ] && break
done

# ---- A: fmt_age --------------------------------------------------------------
# La función vive en la librería y en ningún otro sitio. Antes había tres
# copias y esta prueba vigilaba que fueran idénticas; ahora vigila que no
# vuelva a haber ninguna.
edades="0 59 60 3599 3600 172799 172800 1398180"
esperado="0s 59s 1m 59m 1h00m 47h59m 2d00h 16d04h "
out=$(bash -c '. "$1/vitals-lib.sh"; for s in $2; do vitals_fmt_age "$s"; printf " "; done' \
  _ "$vt_root" "$edades")
vt_assert_eq "A: segundos, minutos, horas, y días desde las 48 h (388h23m → 16d04h)" \
  "$esperado" "$out"
for f in vitals menubar/vitals.5s.sh; do
  vt_assert_eq "A: $f no define su propia copia de fmt_age" "0" \
    "$(grep -c '^fmt_age() {' "$vt_root/$f")"
done
# vitals.sh todavía trae la suya mientras se integra el cambio. Si sigue ahí,
# tiene que dar exactamente lo mismo; cuando se quite, esto no tiene nada que
# comparar y pasa igual.
f_sl=$(sed -n '/^fmt_age() {/,/^}/p' "$vt_root/vitals.sh")
if [ -n "$f_sl" ]; then
  out=$(bash -c 'eval "$1"; for s in $2; do fmt_age "$s"; printf " "; done' _ "$f_sl" "$edades")
  vt_assert_eq "A: la copia que queda en vitals.sh da byte a byte lo mismo" "$esperado" "$out"
fi

# El plugin de barra de menú carga la librería. SwiftBar lo ejecuta a través
# de un enlace y con un entorno mínimo, así que se prueba por las tres puertas:
# directo, enlace absoluto y enlace relativo lanzado desde otro directorio.
vt_mkjail
mkdir -p "$VT_JAIL/proj/mb" "$VT_JAIL/plugins"
vt_state_v2 mb1 waiting "$VT_JAIL/proj/mb" "$uuid_falso" "$$"
touch -t "$(date -v-90S +%Y%m%d%H%M.%S)" "$(vt_state_dir)/mb1"
out=$(bash "$vt_root/menubar/vitals.5s.sh" 2>&1); rc=$?
vt_assert_eq       "A: el plugin sale con 0" "0" "$rc"
vt_assert_contains "A: el plugin pinta la antigüedad con vitals_fmt_age" "🔴 mb · 1m" "$out"
ln -s "$vt_root/menubar/vitals.5s.sh" "$VT_JAIL/plugins/abs.5s.sh"
out=$(cd / && bash "$VT_JAIL/plugins/abs.5s.sh" 2>&1)
vt_assert_contains "A: ...también por un enlace absoluto" "🔴 mb · 1m" "$out"
# Un árbol propio para el enlace relativo: plugins/ y repo/ hermanos.
mkdir -p "$VT_JAIL/repo/menubar"
cp "$vt_root/menubar/vitals.5s.sh" "$VT_JAIL/repo/menubar/"
cp "$vt_root/vitals" "$vt_root/vitals-lib.sh" "$VT_JAIL/repo/"
ln -s "../repo/menubar/vitals.5s.sh" "$VT_JAIL/plugins/rel.5s.sh"
out=$(cd / && bash "$VT_JAIL/plugins/rel.5s.sh" 2>&1)
vt_assert_contains "A: ...y por un enlace relativo, lanzado desde otro directorio" "🔴 mb · 1m" "$out"
# Sin la librería la barra no se rompe ni miente «Sin sesiones»: lo dice.
rm -f "$VT_JAIL/repo/vitals-lib.sh"
out=$(bash "$VT_JAIL/repo/menubar/vitals.5s.sh" 2>&1); rc=$?
vt_assert_eq           "A: sin vitals-lib.sh el plugin sale con 0 (no rompe la barra)" "0" "$rc"
vt_assert_contains     "A: ...y dice qué falta" "no puedo cargar vitals-lib.sh" "$out"
vt_assert_not_contains "A: ...en vez de afirmar que no hay sesiones" "Sin sesiones" "$out"
vt_rmjail

# ---- B: subcomandos ----------------------------------------------------------
vt_mkjail
out=$("$vt_root/vitals" help 2>/dev/null); rc=$?
vt_assert_eq       "B: vitals help sale con 0" "0" "$rc"
vt_assert_contains "B: vitals help muestra la ayuda" "vitals go [n|nombre]" "$out"
vt_assert_eq       "B: --help da lo mismo que help" "$out" "$("$vt_root/vitals" --help 2>/dev/null)"

out=$("$vt_root/vitals" goo 2>/dev/null); rc=$?
err=$("$vt_root/vitals" goo 2>&1 >/dev/null)
vt_assert_eq       "B: un subcomando desconocido sale con código ≠ 0" "2" "$rc"
vt_assert_eq       "B: ...y no escribe nada por stdout (no lista en silencio)" "" "$out"
vt_assert_contains "B: ...dice el error por stderr" "no conozco el subcomando 'goo'" "$err"
vt_assert_contains "B: ...y muestra la ayuda" "vitals --porcelain" "$err"

out=$("$vt_root/vitals" 2>&1); rc=$?
vt_assert_eq "B: sin argumentos sigue listando (aquí, que no hay sesiones)" \
  "0|No hay sesiones de Claude Code activas." "$rc|$out"
vt_rmjail

# ---- C: el listado -----------------------------------------------------------
vt_mkjail
sd=$(vt_state_dir)
printf '{"result":{"panes":[]}}\n' >"$VT_JAIL/fakes/pane-list.json"
true & muerto=$!; wait "$muerto"

vt_state_v2 c1 working "$VT_JAIL/proj/Reportes. DataOffice." "w9:p1" "$$"
printf 'idle\n%s\n' "$VT_JAIL/proj/dos-lineas" >"$sd/c2"                 # sin id ni PID
printf '\n%s\nw9:p3\n%s\nv2\n' "$VT_JAIL/proj/sin-estado" "$$" >"$sd/c3"  # línea 1 vacía
printf 'idle\n\nw9:p4\n%s\nv2\n' "$$" >"$sd/c4"                           # cwd vacío
printf 'idle\n%s\nw9:p5\n%s' "$VT_JAIL/proj/sin-salto" "$$" >"$sd/c5"     # sin salto final
vt_state_v2 c6 idle "$VT_JAIL/proj/Reclutamiento - Gerente AI Automations" "w9:p6" "$$"
vt_state_v2 c7 idle "$VT_JAIL/proj/barra-final/" "w9:p7" "$$"
vt_state_v2 c8 idle "$VT_JAIL/proj/añadidó" "w9:p8" "$$"
vt_state_v2 c9 waiting "$VT_JAIL/proj/muerta" "w9:p9" "$muerto"
# Lo que comparte directorio con las sesiones y no lo es: caches, el cache
# global y un candado (un directorio). El `stat` único los ve a todos, y su
# salida tiene que seguir casando con el archivo que toca.
: >"$sd/c1.git"; : >"$sd/c6.audit"; : >"$sd/c0.tok"; mkdir "$sd/ai-refresh.lock"
printf 'claude:OK:1 codex:OK:1 gemini:OK:1 \n' >"$sd/ai-health"
hace_1h=$(date -v-1H '+%Y%m%d%H%M.%S')
for s in c1 c6 c8; do touch -m -t "$hace_1h" "$sd/$s"; done

porc=$("$vt_root/vitals" --porcelain 2>&1)
campo() { printf '%s\n' "$porc" | awk -F'\t' -v p="$1" -v n="$2" '$2 == p {print $n; exit}'; }

vt_assert_eq "C: --porcelain da 5 campos en TODAS las líneas" "" \
  "$(printf '%s\n' "$porc" | awk -F'\t' 'NF != 5 {print NF ": " $0}')"
vt_assert_eq "C: una línea por sesión viva (la del PID muerto no sale)" "8" \
  "$(printf '%s\n' "$porc" | wc -l | tr -d ' ')"
vt_assert_not_contains "C: la sesión muerta no aparece" "muerta" "$porc"
vt_assert_eq "C: cwd con espacios y punto final: nombre completo" \
  "working${tab}Reportes. DataOffice.${tab}w9:p1" \
  "$(campo "Reportes. DataOffice." 1)$tab$(campo "Reportes. DataOffice." 2)$tab$(campo "Reportes. DataOffice." 4)"
vt_assert_eq "C: archivo de 2 líneas: sale, con identidad vacía" "idle|" \
  "$(campo dos-lineas 1)|$(campo dos-lineas 4)"
vt_assert_eq "C: línea 1 vacía: conserva su proyecto y su identidad" "|w9:p3" \
  "$(campo sin-estado 1)|$(campo sin-estado 4)"
vt_assert_eq "C: cwd vacío: proyecto '¿?' y la identidad no se corre de columna" "idle|w9:p4" \
  "$(campo '¿?' 1)|$(campo '¿?' 4)"
vt_assert_eq "C: última línea sin salto final: el PID se lee igual" "idle|w9:p5" \
  "$(campo sin-salto 1)|$(campo sin-salto 4)"
vt_assert_eq "C: cwd con barra final: el nombre es el último componente" "w9:p7" \
  "$(campo barra-final 4)"
vt_assert_eq "C: --porcelain entrega el nombre largo COMPLETO" "w9:p6" \
  "$(campo "Reclutamiento - Gerente AI Automations" 4)"
secs=$(campo "Reportes. DataOffice." 3)
if [ "${secs:-0}" -ge 3600 ] && [ "${secs:-0}" -lt 3700 ]; then
  vt_ok "C: los segundos salen del mtime de SU archivo (1 h)"
else
  vt_bad "C: los segundos salen del mtime de SU archivo — esperado ~3600, obtenido [$secs]"
fi
secs=$(campo sin-salto 3)
if [ "${secs:-999}" -lt 60 ]; then vt_ok "C: ...y el vecino recién escrito no hereda ese mtime"
else vt_bad "C: el vecino recién escrito heredó un mtime ajeno — [$secs]"; fi

# El listado humano: mismas columnas con nombre corto, largo y con acentos.
# Se corre también con locale "C" (el de SwiftBar y cron), donde bash cuenta
# bytes: ahí un recorte ingenuo parte un carácter y descuadra el relleno.
for loc in es_MX.UTF-8 C; do
  lst=$(LC_ALL="$loc" LANG="$loc" "$vt_root/vitals" 2>&1)
  vt_assert_contains "C[$loc]: el nombre largo se recorta al ancho de la columna con …" \
    "Reclutamiento - Gerente AI … 1h00m" "$lst"
  vt_assert_not_contains "C[$loc]: ...y no sale entero en el listado humano" \
    "Gerente AI Automations" "$lst"
  vt_assert_contains "C[$loc]: el nombre corto conserva su columna" \
    "Reportes. DataOffice.        1h00m" "$lst"
  vt_assert_contains "C[$loc]: un nombre con acentos se rellena por caracteres, no por bytes" \
    "añadidó                      1h00m" "$lst"
done
vt_rmjail

# ---- dobles de las IAs -------------------------------------------------------
# Cada doble sigue un guion: fakes/<ia>.plan trae un resultado por línea y la
# llamada N usa la línea N (la última se repite). Cada llamada queda en
# <ia>-calls.log con el valor de VITALS_PROBE que le llegó.
ia_dobles() {
  local ia
  for ia in claude codex curl; do
    cat >"$VT_JAIL/bin/$ia" <<'SH'
#!/usr/bin/env bash
jail="${VITALS_JAIL:?el doble solo corre dentro de la jaula}"
yo="${0##*/}"
[ "${1:-}" = "--version" ] && { echo "doble 1.0"; exit 0; }
cfg=""; [ "$yo" = curl ] && cfg=$(cat)
printf 'VITALS_PROBE=%s args=%s\n' "${VITALS_PROBE-sin-definir}" "$*" >>"$jail/$yo-calls.log"
n=$(wc -l <"$jail/$yo-calls.log" | tr -d ' ')
plan=$(sed -n "${n}p" "$jail/fakes/$yo.plan" 2>/dev/null)
[ -n "$plan" ] || plan=$(tail -n 1 "$jail/fakes/$yo.plan" 2>/dev/null)
case "$yo:$plan" in
  curl:ok)   printf '{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}\n' ;;
  curl:eco)  # una API que devuelve en eco la key que recibió, y otra con forma de key
    key=$(printf '%s' "$cfg" | sed -n 's/.*x-goog-api-key: \([^"]*\)".*/\1/p')
    printf '{"error":{"message":"API key not valid: %s (ni AIzaSyA1234567890abcdefghijklmnopqrstuv)"}}\n' "$key" ;;
  curl:red)  echo "curl: (6) Could not resolve host: generativelanguage.googleapis.com" >&2; exit 6 ;;
  codex:ok)  echo "OpenAI Codex v0 (doble)" >&2; echo "OK" ;;
  codex:*)   printf 'OpenAI Codex v0 (doble)\n--------\nERROR: token expirado, corre codex login\nmás ruido\n' >&2; exit 3 ;;
  claude:ok) echo "OK" ;;
  claude:*)  printf '\n\033[31mboom: API Error 529 overloaded\033[0m %s\nsegunda línea\n' \
               "$(printf 'x%.0s' $(seq 1 400))"; exit 3 ;;
esac
SH
    chmod +x "$VT_JAIL/bin/$ia"
  done
}
plan() { printf '%s\n' "${@:2}" >"$VT_JAIL/fakes/$1.plan"; }   # $1 = ia, resto = guion
ncalls() { wc -l <"$VT_JAIL/$1-calls.log" 2>/dev/null | tr -d ' '; }
# Corre `vitals ai --live` SOLO si las tres IAs resuelven a los dobles.
ai_live_doble() {
  local c
  for c in claude codex curl; do
    case "$(command -v "$c")" in
      "$VT_JAIL/bin/$c") ;;
      *) vt_bad "$c no resuelve al doble de la jaula: no se corre ai --live"; return 1 ;;
    esac
  done
  GEMINI_API_KEY="clave-SECRETA-de-prueba-123456" VITALS_AI_TIMEOUT=5 VITALS_AI_RETRY_WAIT=0 \
    "$vt_root/vitals" ai --live 2>&1
}
linea1_ok='^claude:(OK|FAIL):[0-9]+ codex:(OK|FAIL):[0-9]+ gemini:(OK|FAIL):[0-9]+ $'

# ---- D1: las tres responden --------------------------------------------------
vt_mkjail; ia_dobles
sd=$(vt_state_dir)
plan claude ok; plan codex ok; plan curl ok
out=$(ai_live_doble)
IFS= read -r l1 <"$sd/ai-health"
vt_assert_contains "D1: la sonda de claude recibe VITALS_PROBE=1" "VITALS_PROBE=1 " \
  "$(cat "$VT_JAIL/claude-calls.log" 2>/dev/null)"
vt_assert_contains "D1: ...y solo ella: codex no la hereda" "VITALS_PROBE=sin-definir" \
  "$(cat "$VT_JAIL/codex-calls.log" 2>/dev/null)"
vt_assert_contains "D1: ...ni curl" "VITALS_PROBE=sin-definir" \
  "$(cat "$VT_JAIL/curl-calls.log" 2>/dev/null)"
if [[ "$l1" =~ $linea1_ok ]]; then vt_ok "D1: la línea 1 del cache conserva su formato exacto"
else vt_bad "D1: formato de la línea 1 — [$l1]"; fi
vt_assert_eq "D1: las tres en OK, con su espacio final" "claude:OK codex:OK gemini:OK " \
  "$(printf '%s' "$l1" | sed 's/:[0-9]* / /g')"
vt_assert_eq "D1: una sola llamada por IA cuando responden" "1 1 1" \
  "$(ncalls claude) $(ncalls codex) $(ncalls curl)"
vt_assert_eq "D1: la línea 2 es la hora de la prueba" "1" \
  "$(sed -n 2p "$sd/ai-health" | grep -c '^ts:[0-9][0-9]*$')"
vt_assert_eq "D1: sin fallos no hay líneas de detalle" "2" "$(wc -l <"$sd/ai-health" | tr -d ' ')"
vt_assert_eq "D1: la escritura atómica no deja temporales" "" \
  "$(find "$sd" -name 'ai-health.*' | head -n 1)"
vt_assert_contains "D1: la salida humana sigue igual" "Claude   ✅ respondió en" "$out"

# `vitals ai` (sin --live) enseña ese resultado
out=$("$vt_root/vitals" ai 2>&1)
vt_assert_contains "D1: vitals ai dice hace cuánto fue la última prueba real" \
  "Última prueba real (hace " "$out"
vt_assert_contains "D1: ...y el resultado de cada IA" "Gemini   ✅ respondió en" "$out"
vt_rmjail

# ---- D2: claude falla una vez y luego responde -------------------------------
vt_mkjail; ia_dobles
sd=$(vt_state_dir)
plan claude falla ok; plan codex ok; plan curl ok
out=$(ai_live_doble)
IFS= read -r l1 <"$sd/ai-health"
vt_assert_eq "D2: un fallo pasajero se reintenta y queda en OK" "claude:OK codex:OK gemini:OK " \
  "$(printf '%s' "$l1" | sed 's/:[0-9]* / /g')"
vt_assert_eq "D2: claude se llamó dos veces; las demás, una" "2 1 1" \
  "$(ncalls claude) $(ncalls codex) $(ncalls curl)"
vt_assert_eq "D2: el reintento también lleva VITALS_PROBE=1" "2" \
  "$(grep -c '^VITALS_PROBE=1 ' "$VT_JAIL/claude-calls.log")"
vt_assert_contains "D2: el motivo del primer fallo queda anotado" \
  "retry:claude:rc=3: boom: API Error 529 overloaded" "$(cat "$sd/ai-health")"
vt_assert_not_contains "D2: ...pero no como caída" "fail:" "$(cat "$sd/ai-health")"
vt_assert_contains "D2: vitals ai lo cuenta" "al 2º intento" "$("$vt_root/vitals" ai 2>&1)"
vt_rmjail

# ---- D3: fallan dos veces → FAIL con detalle, y sin la API key ---------------
vt_mkjail; ia_dobles
sd=$(vt_state_dir)
plan claude falla; plan codex falla; plan curl eco
out=$(ai_live_doble)
cache=$(cat "$sd/ai-health")
IFS= read -r l1 <"$sd/ai-health"
if [[ "$l1" =~ $linea1_ok ]]; then vt_ok "D3: con fallos, la línea 1 conserva su formato exacto"
else vt_bad "D3: formato de la línea 1 — [$l1]"; fi
vt_assert_eq "D3: las tres en FAIL" "claude:FAIL codex:FAIL gemini:FAIL " \
  "$(printf '%s' "$l1" | sed 's/:[0-9]* / /g')"
vt_assert_eq "D3: cada una se intentó exactamente dos veces" "2 2 2" \
  "$(ncalls claude) $(ncalls codex) $(ncalls curl)"
vt_assert_contains "D3: detalle de claude: primera línea no vacía, sin colores" \
  "fail:claude:rc=3: boom: API Error 529 overloaded xxx" "$cache"
vt_assert_not_contains "D3: ...solo la primera línea" "segunda línea" "$cache"
vt_assert_eq "D3: ...sin caracteres de control" "0" \
  "$(printf '%s' "$cache" | LC_ALL=C tr -d '\n' | LC_ALL=C tr -cd '\000-\037\177' | wc -c | tr -d ' ')"
largo=$(printf '%s\n' "$cache" | awk '/^fail:claude:/ {print length($0)}')
# tope: "fail:claude:" + "rc=3: " + los 200 del detalle
if [ "${largo:-999}" -le 220 ]; then vt_ok "D3: ...y acotado en largo ($largo)"
else vt_bad "D3: el detalle no está acotado — $largo caracteres"; fi
vt_assert_contains "D3: detalle de codex sacado de su stderr, no del banner" \
  "fail:codex:rc=3: ERROR: token expirado, corre codex login" "$cache"
vt_assert_contains "D3: detalle de gemini: el mensaje de la API" \
  "fail:gemini:ERROR: API key not valid" "$cache"
vt_assert_not_contains "D3: la API key de Gemini NO está en el cache" "clave-SECRETA" "$cache"
vt_assert_not_contains "D3: ...ni otra cosa con forma de key de Google" "AIzaSy" "$cache"
vt_assert_not_contains "D3: ...ni en lo que se imprime" "clave-SECRETA" "$out"
vt_assert_contains "D3: la salida dice por qué" "Codex    ❌ FALLÓ tras" "$out"

out=$("$vt_root/vitals" ai 2>&1)
vt_assert_contains "D3: vitals ai enseña cuál falló y el detalle" \
  "s — rc=3: ERROR: token expirado, corre codex login" \
  "$(printf '%s\n' "$out" | grep 'Codex    ❌ FALLÓ tras')"
vt_assert_not_contains "D3: ...sin la key" "clave-SECRETA" "$out"

# curl que ni conecta: el motivo es el de curl
rm -f "$VT_JAIL"/*-calls.log
plan claude ok; plan codex ok; plan curl red
out=$(ai_live_doble)
vt_assert_contains "D3: un fallo de red de curl queda explicado" \
  "fail:gemini:curl: (6) Could not resolve host" "$(cat "$sd/ai-health")"
vt_rmjail

# ---- D4: sin cache, y con uno de una versión anterior ------------------------
vt_mkjail; ia_dobles
sd=$(vt_state_dir)
vt_assert_contains "D4: sin cache, vitals ai dice que no hay prueba real" \
  "Última prueba real: ninguna todavía" "$("$vt_root/vitals" ai 2>&1)"
printf 'claude:FAIL:9 codex:OK:6 gemini:OK:5 \n' >"$sd/ai-health"   # formato viejo: 1 línea
touch -m -t "$(date -v-2H '+%Y%m%d%H%M.%S')" "$sd/ai-health"
out=$("$vt_root/vitals" ai 2>&1)
vt_assert_contains "D4: un cache viejo de una línea se lee: la edad sale del mtime" \
  "Última prueba real (hace 2h00m)" "$out"
vt_assert_contains "D4: ...y el fallo sin detalle se dice tal cual" \
  "Claude   ❌ FALLÓ tras 9s — sin detalle guardado" "$out"
vt_rmjail

# ---- E: la statusline decide cuándo refrescar --------------------------------
# vitals.sh lanza el `vitals` que vive junto a su librería: se copian los dos a
# la jaula y a su lado se pone un doble que solo anota que lo llamaron.
vt_mkjail
sd=$(vt_state_dir)
mkdir -p "$VT_JAIL/sl" "$VT_JAIL/proj/e"
cp "$vt_root/vitals.sh" "$vt_root/vitals-lib.sh" "$VT_JAIL/sl/"
cat >"$VT_JAIL/sl/vitals" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${VITALS_JAIL:?}/refresh.log"
SH
chmod +x "$VT_JAIL/sl/vitals"

sano='claude:OK:5 codex:OK:6 gemini:OK:5 '
roto='claude:FAIL:9 codex:OK:6 gemini:OK:5 '
# $1 = línea 1 del cache  $2 = antigüedad (para date -v-)  resto = entorno extra
sline_ai() {
  local l1="$1" edad="$2"; shift 2
  rm -f "$VT_JAIL/refresh.log"
  printf '%s\nts:1\nfail:claude:rc=1: detalle que la statusline debe ignorar\n' "$l1" >"$sd/ai-health"
  touch -m -t "$(date -v-"$edad" '+%Y%m%d%H%M.%S')" "$sd/ai-health"
  printf '{"model":{"display_name":"M"},"session_id":"e1","workspace":{"current_dir":"%s"}}\n' \
    "$VT_JAIL/proj/e" | env VITALS_AI_BADGE=1 "$@" "$VT_JAIL/sl/vitals.sh"
}
refresco() { # espera hasta 3 s a que el doble de vitals anote la llamada
  local i=0
  while [ $i -lt 30 ]; do
    [ -s "$VT_JAIL/refresh.log" ] && { cat "$VT_JAIL/refresh.log"; return 0; }
    sleep 0.1; i=$((i + 1))
  done
  printf 'ninguno'
}
sin_refresco() { sleep 0.6; cat "$VT_JAIL/refresh.log" 2>/dev/null || printf 'ninguno'; }

out=$(sline_ai "$roto" 20M)
vt_assert_eq       "E1: cache en fallo y más viejo que el reintento (20 min > 15) → refresca" \
  "ai --live" "$(refresco)"
vt_assert_contains "E1: el badge sigue leyendo solo la línea 1" "3IA ✗ claude" "$out"
vt_assert_not_contains "E1: ...y no enseña las líneas de detalle" "detalle" "$out"

out=$(sline_ai "$roto" 5M)
vt_assert_eq "E2: cache en fallo pero reciente (5 min) → no refresca" "ninguno" "$(sin_refresco)"

out=$(sline_ai "$sano" 20M)
vt_assert_eq       "E3: cache sano de 20 min → no refresca (espera sus 5 h)" "ninguno" "$(sin_refresco)"
vt_assert_contains "E3: badge en verde" "3IA ✓" "$out"

out=$(sline_ai "$sano" 6H)
vt_assert_eq "E4: cache sano más viejo que VITALS_AI_TTL_HOURS → refresca como siempre" \
  "ai --live" "$(refresco)"

out=$(sline_ai "$roto" 20M VITALS_AI_RETRY_MINUTES=30)
vt_assert_eq "E5: VITALS_AI_RETRY_MINUTES=30 se respeta (20 min < 30)" "ninguno" "$(sin_refresco)"

out=$(sline_ai "$roto" 20M VITALS_AI_RETRY_MINUTES=0)
vt_assert_eq "E6: VITALS_AI_RETRY_MINUTES=0 desactiva el reintento rápido" "ninguno" "$(sin_refresco)"

sleep 0.3; rmdir "$sd/ai-refresh.lock" 2>/dev/null
mkdir "$sd/ai-refresh.lock"
out=$(sline_ai "$roto" 20M)
vt_assert_eq "E7: con el candado tomado por otra sesión no se lanza un segundo refresco" \
  "ninguno" "$(sin_refresco)"
rmdir "$sd/ai-refresh.lock" 2>/dev/null
vt_rmjail

# ---- F: a herdr no se le pregunta por las sesiones de iTerm2 puro ------------
# La reconciliación de identidad existe para la sesión quieta que vive en un
# panel con un UUID viejo. Una de iTerm2 puro tiene la misma pinta en su línea
# 3, y lo que las separa es el entorno del proceso: HERDR_ENV=1 o no.
# El socket al que preguntar sale del sidecar de OTRA sesión que sí vive en un
# panel, como en la máquina real: sin ninguno, no habría a quién preguntar.
f_fakes() { # $1 = pid que herdr dice tener en primer plano del panel w9:p5
  mkdir -p "$VT_JAIL/proj/vecina"
  vt_state_v2 vecina idle "$VT_JAIL/proj/vecina" "w9:p1" "$$"
  vt_sidecar vecina "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
  printf '{"result":{"panes":[{"pane_id":"w9:p5","cwd":"%s"}]}}\n' "$VT_JAIL/proj/f" \
    >"$VT_JAIL/fakes/pane-list.json"
  printf '{"result":{"process_info":{"pane_id":"w9:p5","foreground_processes":[{"pid":%s,"argv0":"claude","cwd":"%s"}]}}}\n' \
    "$1" "$VT_JAIL/proj/f" >"$VT_JAIL/fakes/process-info.json"
}
f_id() { "$vt_root/vitals" --porcelain 2>/dev/null | awk -F'\t' '$2 == "f" {print $4; exit}'; }

if [ -n "$vt_envbin" ]; then
  # F1: el caso que la reconciliación resuelve tiene que seguir resolviéndose
  vt_mkjail; mkdir -p "$VT_JAIL/proj/f"
  HERDR_ENV=1 "$vt_envbin" "${vt_envargs[@]}" >/dev/null 2>&1 & fpid=$!
  sleep 0.4
  vt_state_v2 f1 idle "$VT_JAIL/proj/f" "$uuid_falso" "$fpid"
  f_fakes "$fpid"
  vt_assert_eq "F1: sesión quieta DENTRO de un panel con identidad vieja → se reata al panel" \
    "w9:p5" "$(f_id)"
  vt_assert_contains "F1: ...preguntándole a herdr" "pane process-info --pane w9:p5" \
    "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
  kill "$fpid" 2>/dev/null; wait "$fpid" 2>/dev/null
  vt_rmjail

  # F2: mismo estado, mismas respuestas de herdr, pero el proceso nació sin
  # HERDR_ENV: no vive en ningún panel y no se pregunta por él.
  vt_mkjail; mkdir -p "$VT_JAIL/proj/f"
  env -u HERDR_ENV "$vt_envbin" "${vt_envargs[@]}" >/dev/null 2>&1 & fpid=$!
  sleep 0.4
  vt_state_v2 f2 idle "$VT_JAIL/proj/f" "$uuid_falso" "$fpid"
  f_fakes "$fpid"
  vt_assert_eq "F2: sesión de iTerm2 puro → conserva su UUID" "$uuid_falso" "$(f_id)"
  if [ -e "$VT_JAIL/herdr-calls.log" ]; then
    vt_bad "F2: no debía preguntarse nada a herdr — $(cat "$VT_JAIL/herdr-calls.log")"
  else
    vt_ok "F2: ...y a herdr no se le hizo ni una llamada"
  fi
  kill "$fpid" 2>/dev/null; wait "$fpid" 2>/dev/null
  vt_rmjail
else
  echo "  (F1 y F2 saltadas: no hay python3 ni node cuyo entorno enseñe ps)"
fi

# F3: si `ps` NO enseña el entorno (aquí, un binario de Apple), no hay prueba
# de que la sesión esté fuera de herdr y se pregunta como siempre.
vt_mkjail; mkdir -p "$VT_JAIL/proj/f"
env -u HERDR_ENV sleep 60 & fpid=$!
sleep 0.2
if ! ps eww -o command= -p "$fpid" 2>/dev/null | grep -q ' PATH='; then
  vt_state_v2 f3 idle "$VT_JAIL/proj/f" "$uuid_falso" "$fpid"
  f_fakes "$fpid"
  vt_assert_eq "F3: entorno no visible → se pregunta y se reata igual que antes" "w9:p5" "$(f_id)"
else
  echo "  (F3 saltada: en esta máquina ps sí enseña el entorno de sleep)"
fi
kill "$fpid" 2>/dev/null; wait "$fpid" 2>/dev/null
vt_rmjail

# ---- G: vitals watch ---------------------------------------------------------
# El bucle solo existe en una terminal. Sin una (un pipe, un archivo, estas
# pruebas) tiene que comportarse como el listado suelto: una vez y fuera, sin
# un solo escape. VITALS_WATCH_MAX es lo que le pone fin al bucle cuando sí hay
# terminal.
vt_mkjail
printf '{"result":{"panes":[]}}\n' >"$VT_JAIL/fakes/pane-list.json"
esc=$(printf '\033')
cuenta() { printf '%s' "$2" | grep -o "$1" | wc -l | tr -d ' '; }

out=$("$vt_root/vitals" watch 2>&1); rc=$?
vt_assert_eq "G: sin sesiones y sin terminal: imprime una vez y sale con 0" \
  "0|No hay sesiones de Claude Code activas." "$rc|$out"
rmdir "$(vt_state_dir)"
out=$("$vt_root/vitals" watch 2>&1); rc=$?
vt_assert_eq "G: ...y sin directorio de estado, lo mismo que el listado suelto" \
  "0|No hay sesiones de Claude Code registradas." "$rc|$out"
out=$("$vt_root/vitals" 2>&1); rc=$?
vt_assert_eq "G: el listado suelto conserva su mensaje y su 0 sin directorio de estado" \
  "0|No hay sesiones de Claude Code registradas." "$rc|$out"
mkdir -p "$(vt_state_dir)" "$VT_JAIL/proj/panel"
vt_state_v2 g1 waiting "$VT_JAIL/proj/panel" "w9:p1" "$$"

suelto=$("$vt_root/vitals" 2>&1)
for forma in watch --watch; do
  out=$("$vt_root/vitals" "$forma" 2>&1); rc=$?
  vt_assert_eq           "G: vitals $forma sin terminal sale con 0" "0" "$rc"
  vt_assert_eq           "G: ...con lo mismo que el listado suelto" "$suelto" "$out"
  vt_assert_contains     "G: ...que trae la sesión" "esperando   panel" "$out"
  vt_assert_not_contains "G: ...y sin ningún escape que ensucie el pipe" "$esc" "$out"
done
"$vt_root/vitals" watch 5 >/dev/null 2>&1
vt_assert_eq "G: un intervalo válido se acepta" "0" "$?"

for malo in 0 abc 1.5 -3 "2 3"; do
  out=$("$vt_root/vitals" watch "$malo" 2>/dev/null); rc=$?
  err=$("$vt_root/vitals" watch "$malo" 2>&1 >/dev/null)
  vt_assert_eq       "G: intervalo '$malo': código 2 y nada por stdout" "2|" "$rc|$out"
  vt_assert_contains "G: ...y el error dice qué se esperaba" "segundos enteros" "$err"
done

# Con terminal: `script` da un pty. Dos vueltas a 1 s y termina solo.
if command -v script >/dev/null 2>&1; then
  t0=$SECONDS
  out=$(VITALS_WATCH_MAX=2 script -q /dev/null "$vt_root/vitals" watch 1 2>&1); rc=$?
  vt_assert_eq "G: con terminal y VITALS_WATCH_MAX=2 termina solo, con 0" "0" "$rc"
  if [ $((SECONDS - t0)) -le 8 ]; then vt_ok "G: ...en lo que tardan dos vueltas"
  else vt_bad "G: dos vueltas tardaron $((SECONDS - t0))s"; fi
  vt_assert_eq           "G: pinta dos cuadros, cada uno con su cabecera" "2" "$(cuenta 'cada 1s' "$out")"
  vt_assert_eq           "G: ...y su listado" "2" "$(cuenta 'esperando   panel' "$out")"
  vt_assert_contains     "G: repinta con cursor a casa" "${esc}[H" "$out"
  vt_assert_contains     "G: ...y borra hasta el final de la pantalla" "${esc}[J" "$out"
  vt_assert_not_contains "G: sin borrar la pantalla entera, que es lo que parpadea" "${esc}[2J" "$out"
  vt_assert_contains     "G: oculta el cursor" "${esc}[?25l" "$out"
  case "$out" in
    *"${esc}[?25h${esc}[?1049l") vt_ok "G: al salir restaura el cursor y la pantalla" ;;
    *) vt_bad "G: la salida no termina restaurando cursor y pantalla" ;;
  esac
  # Ctrl-C de verdad: un 0x03 escrito en el pty, que es lo que convierte la
  # terminal en SIGINT para todo el grupo. VITALS_WATCH_MAX va solo de red de
  # seguridad, para que una regresión falle en vez de colgar la tanda.
  t0=$SECONDS
  ( sleep 2; printf '\003'; sleep 1 ) |
    VITALS_WATCH_MAX=20 script -q "$VT_JAIL/typescript" "$vt_root/vitals" watch 1 >/dev/null 2>&1
  rc=$?
  out=$(cat "$VT_JAIL/typescript")
  if [ "$rc" -eq 0 ] && [ $((SECONDS - t0)) -le 10 ]; then vt_ok "G: Ctrl-C corta el bucle y sale con 0"
  else vt_bad "G: Ctrl-C no cortó el bucle (rc=$rc, $((SECONDS - t0))s)"; fi
  case "$out" in
    *"${esc}[?25h${esc}[?1049l") vt_ok "G: ...restaurando el cursor y la pantalla" ;;
    *) vt_bad "G: tras Ctrl-C la terminal no queda restaurada" ;;
  esac

  # Un panel más bajo que el listado: el cuadro se recorta a su alto, y lo
  # dice, en vez de desbordarse. 9 sesiones son 12 líneas (con el blanco, el
  # resumen y la pista de `vitals go`); en 7 filas caben la cabecera, su
  # blanco, 4 sesiones y el aviso por las otras 8.
  for i in 2 3 4 5 6 7 8 9; do
    vt_state_v2 "g$i" idle "$VT_JAIL/proj/panel" "w9:p$i" "$$"
  done
  # shellcheck disable=SC2016  # $0 es del bash de dentro
  out=$(VITALS_WATCH_MAX=1 script -q /dev/null bash -c 'stty rows 7 cols 80; exec "$0" watch' \
    "$vt_root/vitals" 2>&1)
  vt_assert_eq "G: en un panel de 7 filas el cuadro son 7 líneas" "7" \
    "$(printf '%s\n' "$out" | grep -c "${esc}\[K")"
  vt_assert_contains     "G: ...avisa de lo que no cabe" "y 8 líneas más" "$out"
  vt_assert_not_contains "G: ...y lo que se pierde es la cola" "9 sesiones" "$out"
  rm -f "$(vt_state_dir)"/g[2-9]

  # Sin sesiones el bucle sigue dando vueltas: antes cmd_summary hacía exit.
  rm -f "$(vt_state_dir)/g1"
  out=$(VITALS_WATCH_MAX=2 script -q /dev/null "$vt_root/vitals" watch 1 2>&1); rc=$?
  vt_assert_eq "G: sin sesiones el bucle no muere: da sus dos vueltas" "0|2|2" \
    "$rc|$(cuenta 'cada 1s' "$out")|$(cuenta 'No hay sesiones' "$out")"
else
  echo "  (G con terminal saltada: no hay \`script\` para dar un pty)"
fi
vt_rmjail

vt_summary "test-cli"
