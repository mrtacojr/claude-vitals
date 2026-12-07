#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root lo define harness.sh
# tests/test-statusline.sh — la línea que pinta vitals.sh.
#
# Lo que esto vigila, por orden:
#   A  con los cuatro interruptores nuevos en 0 la salida es, byte a byte, la de
#      antes de que existieran el color, la barra, el costo por hora y los
#      límites (VITALS_LIMITS=0 apaga el de 5 h y el semanal)
#   B  el color: cada segmento abre con su tono y cierra con reset, las alertas
#      siguen siendo las de siempre, NO_COLOR, y los VITALS_C_* con basura
#   C  el contexto: los tres niveles y sus umbrales, la barra, y `ctx --`
#   D  el costo por hora: cuándo sale y cuándo no
#   E  el límite de 5 h: presente, ausente, y un resets_at del que no fiarse
#      (vencido oculta el segmento; basura lo deja sin cuenta atrás)
#   F  nada de esto se filtra a herdr ni al .tok, que son texto plano
#   G  un campo vacío en medio del payload no corre a los que le siguen
#   H  la línea no termina en salto
#   I  el límite de 7 días: compacto hasta el aviso, con cuenta atrás desde ahí,
#      cada ventana faltando por su cuenta, sus interruptores y su resets_at
#   J  stdin vacío o JSON inválido: una línea mínima, rc 0, nada por stderr y
#      ni un archivo creado o tocado
#   K  el ajuste al ancho: con sitio de sobra no cambia ni un byte; si no cabe,
#      cada paso de la degradación en su orden; lo que está en aviso o alerta no
#      se quita; VITALS_FIT, VITALS_WIDTH y COLUMNS; y el ancho calculado es el
#      real (emoji dobles, escapes que no cuentan, locale que cuenta bytes)
#   L  el registro del costo en vitals-cost/: el formato que lee `vitals cost`,
#      cuándo se cuenta y cuándo solo se rebasa, y que un refresco sin cambio
#      de costo ni reescribe el archivo ni lanza un mv
#
# Las referencias de A NO se regeneran con el vitals.sh de turno: son la salida
# literal de la versión anterior a estos cambios, capturada antes de tocarla.
# Si A falla, lo que cambió es el modo "como antes", no la referencia.
#
# vitals.sh corre siempre dentro de la jaula (CLAUDE_CONFIG_DIR, HOME y herdr
# doblados). Para el badge 3IA se usa una copia en la jaula con un `vitals` de
# mentira a su lado, igual que en test-cli.sh: así ni un cache vencido podría
# disparar una sonda real.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

# El ancho del terminal y los interruptores del ajuste y del registro que el
# shell que lanza las pruebas pudiera traer (COLUMNS lo exporta Claude Code) no
# deben decidir qué se prueba: cada prueba que los quiere se los pasa.
unset COLUMNS VITALS_WIDTH VITALS_FIT VITALS_COST_LOG VT_FAKE_DAY

esc=$'\033'
rst="${esc}[0m"
gris="${esc}[38;5;243m"
menta="${esc}[38;5;115m"
durazno="${esc}[38;5;215m"
rojo="${esc}[1;31m"
sepc="  ${gris}|${rst}  "

vt_mkjail
sd=$(vt_state_dir)
mkdir -p "$VT_JAIL/sl" "$VT_JAIL/proj/s"
cp "$vt_root/vitals.sh" "$vt_root/vitals-lib.sh" "$VT_JAIL/sl/"
cat >"$VT_JAIL/sl/vitals" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${VITALS_JAIL:?}/refresh.log"
SH
chmod +x "$VT_JAIL/sl/vitals"

ahora=$(date +%s)

# $1 = session_id  $2 = JSON extra (empieza con coma, o vacío)  resto = entorno.
# Lo que el shell que lanza las pruebas pudiera traer —una sesión de Claude Code
# exporta varias de estas— se quita: no debe decidir qué se prueba.
sline() {
  local sid="$1" extra="$2"; shift 2
  printf '{"model":{"display_name":"Fable 5.2"},"session_id":"%s","workspace":{"current_dir":"%s"}%s}\n' \
    "$sid" "$VT_JAIL/proj/s" "$extra" |
    env -u NO_COLOR -u SPACECAKE_TERMINAL \
      -u CLAUDE_CODE_BRIDGE_SESSION_ID -u CLAUDE_CODE_REMOTE_SESSION_ID \
      -u VITALS_COLOR -u VITALS_CTX_BAR -u VITALS_CTX_WARN -u VITALS_CTX_ALERT \
      -u VITALS_COST_RATE -u VITALS_LIMITS -u VITALS_LIMITS_WARN -u VITALS_LIMITS_ALERT \
      -u VITALS_LIMITS_WEEK \
      -u VITALS_C_MODEL -u VITALS_C_OK -u VITALS_C_WARN -u VITALS_C_COST -u VITALS_C_GIT \
      -u VITALS_C_AUDIT -u VITALS_C_AI -u VITALS_C_RC -u VITALS_C_SEP \
      VITALS_IDLE_TIME=0 "$@" "$VT_JAIL/sl/vitals.sh"
}
ctx() { printf ',"context_window":{"used_percentage":%s,"remaining_percentage":%s}' "$1" "$((100 - $1))"; }
# El segmento que empieza por $2 dentro de la línea $1, sin los separadores.
seg() {
  local resto="$1" p
  while [ -n "$resto" ]; do
    case "$resto" in
      *"$sepc"*) p="${resto%%"$sepc"*}"; resto="${resto#*"$sepc"}" ;;
      *)         p="$resto"; resto="" ;;
    esac
    case "$p" in *"$2"*) printf '%s' "$p"; return 0 ;; esac
  done
  return 1
}

# ---- A: los interruptores en 0 dan la salida de antes ------------------------
viejo=(VITALS_COLOR=0 VITALS_CTX_BAR=0 VITALS_COST_RATE=0 VITALS_LIMITS=0 VITALS_AI_BADGE=1)
sano='claude:OK:5 codex:OK:6 gemini:OK:5 '
roto='claude:FAIL:9 codex:OK:6 gemini:FAIL:5 '
# $1 = sid  $2 = JSON extra  $3 = cache de git  $4 = cache de auditoría  $5 = cache 3IA
ref() {
  local sid="$1" extra="$2"
  printf '%s' "$3" >"$sd/$sid.git"; printf '%s' "$4" >"$sd/$sid.audit"
  printf '%s\n' "$5" >"$sd/ai-health"
  shift 5
  sline "$sid" "$extra" "$@"
}
lims=',"rate_limits":{"five_hour":{"used_percentage":34,"resets_at":'$((ahora + 4830))'}}'
# Con las dos ventanas. Es el que usa la línea completa, también en A: ahí
# VITALS_LIMITS=0 tiene que callar a las dos, no solo a la de 5 h.
lims2=',"rate_limits":{"five_hour":{"used_percentage":34,"resets_at":'$((ahora + 4830))'},"seven_day":{"used_percentage":41,"resets_at":'$((ahora + 185400))'}}'

full="$(ctx 12),\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":12857000}$lims2"
vt_assert_eq "A1: línea completa sin alertas, idéntica a la versión anterior" \
  "🟡  |  Fable 5.2  |  ctx 12% used | 88% left  |  \$1.50  |  ⎇ main*  |  ⚖ F4  |  3IA ✓  |  📡 rc" \
  "$(ref a1 "$full" "⎇ main*" "F4" "$sano" "${viejo[@]}" CLAUDE_CODE_BRIDGE_SESSION_ID=x)"

vt_assert_eq "A1: ...y VITALS_LIMITS_WEEK=1 explícito no revive al semanal con VITALS_LIMITS=0" \
  "🟡  |  Fable 5.2  |  ctx 12% used | 88% left  |  \$1.50  |  ⎇ main*  |  ⚖ F4  |  3IA ✓  |  📡 rc" \
  "$(ref a1 "$full" "⎇ main*" "F4" "$sano" "${viejo[@]}" VITALS_LIMITS_WEEK=1 CLAUDE_CODE_BRIDGE_SESSION_ID=x)"

vt_assert_eq "A2: ctx alto, STOP y 3IA ✗: las tres alertas rojas, idénticas" \
  "🟡  |  Fable 5.2  |  ${rojo}ctx 85% used | 15% left ⚠${rst}  |  \$12.35  |  ⎇ main  |  ${rojo}⚖ STOP F4${rst}  |  ${rojo}3IA ✗ claude gemini${rst}" \
  "$(ref a2 ',"context_window":{"used_percentage":85.4,"remaining_percentage":14.6},"cost":{"total_cost_usd":12.3456}' \
      "⎇ main" "STOP F4" "$roto" "${viejo[@]}")"

vt_assert_eq "A3: sin contexto ni costo, y el gate en amarillo, idéntico" \
  "🟡  |  Fable 5.2  |  ctx --  |  ${esc}[1;33m⚖ F7 gate${rst}  |  3IA ✓" \
  "$(ref a3 '' "" "F7 gate" "$sano" "${viejo[@]}")"

vt_assert_eq "A4: justo en el umbral de alerta (80), costo cero y auditoría completa, idéntico" \
  "🟡  |  Fable 5.2  |  ${rojo}ctx 80% used | 20% left ⚠${rst}  |  \$0.00  |  ⚖ ✓  |  3IA ✓" \
  "$(ref a4 "$(ctx 80),\"cost\":{\"total_cost_usd\":0}" "" "OK" "$sano" "${viejo[@]}")"

vt_assert_eq "A: ninguna de estas corridas lanzó un refresco de las IAs" \
  "ninguno" "$(sleep 0.3; cat "$VT_JAIL/refresh.log" 2>/dev/null || printf 'ninguno')"

# ---- B: color ----------------------------------------------------------------
out=$(ref b1 "$full" "⎇ main*" "F4" "$sano" VITALS_AI_BADGE=1 CLAUDE_CODE_BRIDGE_SESSION_ID=x)
vt_assert_eq "B1: la línea completa con color, segmento a segmento" \
  "🟡${sepc}${esc}[38;5;117mFable 5.2${rst}${sepc}${menta}ctx ▰▰▱▱▱▱▱▱▱▱ 12%${rst}${sepc}${esc}[38;5;186m\$1.50 (\$0.42/h)${rst}${sepc}${menta}5h 34% ↻1h20m${rst}${sepc}${menta}7d 41%${rst}${sepc}${esc}[38;5;183m⎇ main*${rst}${sepc}${esc}[38;5;152m⚖ F4${rst}${sepc}${esc}[38;5;151m3IA ✓${rst}${sepc}${esc}[38;5;146m📡 rc${rst}" \
  "$out"

# Lo mismo dicho como regla, para que un segmento nuevo sin reset no pase: todo
# lo que hay entre separadores, salvo el semáforo, abre con ESC[ y cierra con
# ESC[0m, y entre medias no queda ningún escape suelto.
malos=""; n=0; resto="$out"
while [ -n "$resto" ]; do
  case "$resto" in
    *"$sepc"*) p="${resto%%"$sepc"*}"; resto="${resto#*"$sepc"}" ;;
    *)         p="$resto"; resto="" ;;
  esac
  n=$((n + 1))
  [ "$n" -eq 1 ] && continue
  case "$p" in "${esc}["*"$rst") : ;; *) malos+="[$p] " ;; esac
  medio="${p#"${esc}["}"; medio="${medio%"$rst"}"
  case "$medio" in *"$esc"*) malos+="[escape suelto en $p] " ;; esac
done
vt_assert_eq "B1: son 10 segmentos" "10" "$n"
vt_assert_eq "B1: cada segmento abre con su color y cierra con reset" "" "$malos"

out=$(ref b2 ',"context_window":{"used_percentage":85.4,"remaining_percentage":14.6},"cost":{"total_cost_usd":12.3456}' \
  "⎇ main" "STOP F4" "$roto" VITALS_AI_BADGE=1)
vt_assert_contains "B2: con color, ctx alto sigue en rojo negrita con ⚠" \
  "${sepc}${rojo}ctx ▰▰▰▰▰▰▰▰▰▱ 85% ⚠${rst}${sepc}" "$out"
vt_assert_contains "B2: ...STOP sigue en rojo negrita" "${sepc}${rojo}⚖ STOP F4${rst}${sepc}" "$out"
vt_assert_contains "B2: ...y 3IA ✗ también" "${sepc}${rojo}3IA ✗ claude gemini${rst}" "$out"
out=$(ref b3 '' "" "F7 gate" "$sano" VITALS_AI_BADGE=1)
vt_assert_contains "B3: el gate sigue en amarillo negrita" "${sepc}${esc}[1;33m⚖ F7 gate${rst}${sepc}" "$out"

con=$(ref b4 "$full" "⎇ main*" "F4" "$sano" VITALS_AI_BADGE=1 VITALS_COLOR=0)
vt_assert_not_contains "B4: VITALS_COLOR=0 sin alertas no deja ni un escape" "$esc" "$con"
vt_assert_eq "B4: ...y conserva la barra, el costo por hora y los dos límites" \
  "🟡  |  Fable 5.2  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  \$1.50 (\$0.42/h)  |  5h 34% ↻1h20m  |  7d 41%  |  ⎇ main*  |  ⚖ F4  |  3IA ✓" "$con"
vt_assert_eq "B5: NO_COLOR no vacía equivale a VITALS_COLOR=0" "$con" \
  "$(ref b4 "$full" "⎇ main*" "F4" "$sano" VITALS_AI_BADGE=1 NO_COLOR=1)"
vt_assert_contains "B5: NO_COLOR vacía no apaga nada" "${esc}[38;5;117mFable 5.2${rst}" \
  "$(sline b5 "$full" NO_COLOR=)"
vt_assert_contains "B5: con NO_COLOR las alertas que ya existían conservan su rojo" \
  "  |  ${rojo}ctx ▰▰▰▰▰▰▰▰▰▱ 85% ⚠${rst}" "$(sline b5 "$(ctx 85)" NO_COLOR=1)"

vt_assert_contains "B6: VITALS_C_MODEL cambia el color del modelo" "${esc}[38;5;208mFable 5.2${rst}" \
  "$(sline b6 "" VITALS_C_MODEL=208)"
for basura in rojo "1;5" 256 "31m${esc}[5" ""; do
  vt_assert_contains "B6: VITALS_C_MODEL=[$basura] no es un color: se usa el default" \
    "${sepc}${esc}[38;5;117mFable 5.2${rst}" "$(sline b6 "" "VITALS_C_MODEL=$basura")"
done
vt_assert_contains "B6: VITALS_C_SEP cambia el de los separadores" "  ${esc}[38;5;250m|${rst}  " \
  "$(sline b6 "" VITALS_C_SEP=250)"

# ---- C: contexto -------------------------------------------------------------
nivel() { seg "$(sline c1 "$(ctx "$1")" "${@:2}")" "ctx "; }
vt_assert_eq "C1: 59 % → menta"   "${menta}ctx ▰▰▰▰▰▰▱▱▱▱ 59%${rst}"   "$(nivel 59)"
vt_assert_eq "C1: 60 % → durazno (VITALS_CTX_WARN)" "${durazno}ctx ▰▰▰▰▰▰▱▱▱▱ 60%${rst}" "$(nivel 60)"
vt_assert_eq "C1: 79 % → durazno" "${durazno}ctx ▰▰▰▰▰▰▰▰▱▱ 79%${rst}" "$(nivel 79)"
vt_assert_eq "C1: 80 % → rojo negrita con ⚠ (VITALS_CTX_ALERT)" \
  "${rojo}ctx ▰▰▰▰▰▰▰▰▱▱ 80% ⚠${rst}" "$(nivel 80)"

vt_assert_eq "C2: barra a 0 %: vacía"    "${menta}ctx ▱▱▱▱▱▱▱▱▱▱ 0%${rst}"  "$(nivel 0)"
vt_assert_eq "C2: barra a 1 %: ya enciende una celda" "${menta}ctx ▰▱▱▱▱▱▱▱▱▱ 1%${rst}" "$(nivel 1)"
vt_assert_eq "C2: barra a 12 %"          "${menta}ctx ▰▰▱▱▱▱▱▱▱▱ 12%${rst}" "$(nivel 12)"
vt_assert_eq "C2: barra a 50 %"          "${menta}ctx ▰▰▰▰▰▱▱▱▱▱ 50%${rst}" "$(nivel 50)"
vt_assert_eq "C2: barra a 100 %: llena"  "${rojo}ctx ▰▰▰▰▰▰▰▰▰▰ 100% ⚠${rst}" "$(nivel 100)"
vt_assert_eq "C2: la barra tiene 10 celdas en un locale que no es UTF-8" \
  "${menta}ctx ▰▰▱▱▱▱▱▱▱▱ 12%${rst}" "$(nivel 12 LC_ALL=C)"

vt_assert_eq "C3: umbrales propios (WARN=50, ALERT=90): 50 es aviso" \
  "${durazno}ctx ▰▰▰▰▰▱▱▱▱▱ 50%${rst}" "$(nivel 50 VITALS_CTX_WARN=50 VITALS_CTX_ALERT=90)"
vt_assert_eq "C3: ...y 85 ya no es alerta" \
  "${durazno}ctx ▰▰▰▰▰▰▰▰▰▱ 85%${rst}" "$(nivel 85 VITALS_CTX_WARN=50 VITALS_CTX_ALERT=90)"
out=$(sline c3 "$(ctx 70)" VITALS_CTX_WARN=mucho VITALS_CTX_ALERT= 2>&1)
vt_assert_eq "C3: WARN y ALERT no numéricos vuelven a 60 y 80, sin ruido por stderr" \
  "🟡${sepc}${esc}[38;5;117mFable 5.2${rst}${sepc}${durazno}ctx ▰▰▰▰▰▰▰▱▱▱ 70%${rst}" "$out"
vt_assert_eq "C3: ...y con ALERT basura el 80 sigue alertando" \
  "${rojo}ctx ▰▰▰▰▰▰▰▰▱▱ 80% ⚠${rst}" "$(nivel 80 VITALS_CTX_ALERT=8x)"

vt_assert_eq "C4: sin datos de contexto → ctx --" "${menta}ctx --${rst}" "$(seg "$(sline c4 "")" "ctx ")"
vt_assert_eq "C4: VITALS_CTX_BAR=0 devuelve el texto de antes, con su nivel" \
  "${durazno}ctx 70% used | 30% left${rst}" \
  "$(sline c4 "$(ctx 70)" VITALS_CTX_BAR=0 VITALS_MODEL=0 VITALS_SEMAFORO=0)"
vt_assert_eq "C4: sin color el nivel de aviso no pinta nada" \
  "🟡  |  Fable 5.2  |  ctx ▰▰▰▰▰▰▰▱▱▱ 70%" "$(sline c4 "$(ctx 70)" VITALS_COLOR=0)"
vt_assert_not_contains "C4: el formato con barra no lleva el | que se confundía con los separadores" \
  "|" "$(sline c4 "$(ctx 70)" VITALS_COLOR=0 VITALS_MODEL=0 VITALS_SEMAFORO=0)"

# ---- D: costo por hora -------------------------------------------------------
costo() { # $1 = contenido del objeto cost; resto = entorno
  sline d1 ",\"cost\":{$1}" VITALS_COLOR=0 VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0 "${@:2}"
}
vt_assert_eq "D1: 3 h 34 min a \$1.50 → \$0.42/h" "\$1.50 (\$0.42/h)" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":12857000')"
vt_assert_eq "D1: 30 min a \$12.3456 → \$24.70/h" "\$12.35 (\$24.70/h)" \
  "$(costo '"total_cost_usd":12.3456,"total_duration_ms":1800000')"
vt_assert_eq "D2: por debajo de 5 min el ritmo no sale" "\$1.50" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":299999')"
vt_assert_eq "D2: a los 5 min justos sí" "\$1.50 (\$18.00/h)" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":300000')"
vt_assert_eq "D3: sin el campo de duración, solo el costo" "\$1.50" "$(costo '"total_cost_usd":1.5')"
vt_assert_eq "D3: duración con decimales: se trunca" "\$1.50 (\$0.42/h)" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":12857000.7')"
for basura in '"mucho"' '""' 'null' '-5' '{"a":1}' '99999999999999999999'; do
  vt_assert_eq "D3: duración $basura: solo el costo, sin ruido" "\$1.50" \
    "$(costo "\"total_cost_usd\":1.5,\"total_duration_ms\":$basura" 2>&1)"
done
vt_assert_eq "D4: VITALS_COST_RATE=0 lo apaga" "\$1.50" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":12857000' VITALS_COST_RATE=0)"
vt_assert_eq "D4: costo cero con duración: \$0.00/h, no un error" "\$0.00 (\$0.00/h)" \
  "$(costo '"total_cost_usd":0,"total_duration_ms":12857000')"
vt_assert_eq "D4: sin costo no hay segmento, aunque haya duración" "" \
  "$(costo '"total_duration_ms":12857000')"
vt_assert_eq "D5: con color, el ritmo va dentro del mismo segmento" \
  "${esc}[38;5;186m\$1.50 (\$0.42/h)${rst}" \
  "$(costo '"total_cost_usd":1.5,"total_duration_ms":12857000' VITALS_COLOR=1)"

# ---- E: límite de 5 h --------------------------------------------------------
# El payload lleva siempre un semanal en alerta y VITALS_LIMITS_WEEK=0: toda
# esta sección comprueba de paso que ese interruptor lo calla, y que el segmento
# de 5 h sale byte a byte como antes de que existiera el semanal (que se prueba
# en I).
lim() { # $1 = contenido del objeto five_hour; resto = entorno
  sline e1 ",\"rate_limits\":{\"five_hour\":{$1},\"seven_day\":{\"used_percentage\":91,\"resets_at\":$((ahora + 400000))}}" \
    VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0 VITALS_LIMITS_WEEK=0 "${@:2}"
}
en80m=$((ahora + 4830))
vt_assert_eq "E1: presente → % usado y tiempo hasta el reinicio" "${menta}5h 34% ↻1h20m${rst}" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$en80m")"
vt_assert_eq "E1: porcentaje con decimales: se redondea" "${menta}5h 35% ↻1h20m${rst}" \
  "$(lim "\"used_percentage\":34.6,\"resets_at\":$en80m")"
vt_assert_eq "E1: falta menos de una hora" "${menta}5h 34% ↻12m${rst}" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$((ahora + 750))")"
vt_assert_eq "E1: falta menos de un minuto: sin segundos que parpadeen" "${menta}5h 34% ↻<1m${rst}" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$((ahora + 40))")"
vt_assert_eq "E2: 60 % → durazno" "${durazno}5h 60% ↻1h20m${rst}" \
  "$(lim "\"used_percentage\":60,\"resets_at\":$en80m")"
vt_assert_eq "E2: 80 % → rojo negrita con ⚠" "${rojo}5h 80% ↻1h20m ⚠${rst}" \
  "$(lim "\"used_percentage\":80,\"resets_at\":$en80m")"
vt_assert_eq "E2: sus umbrales son los suyos, no los del contexto" "${menta}5h 80% ↻1h20m${rst}" \
  "$(lim "\"used_percentage\":80,\"resets_at\":$en80m" VITALS_LIMITS_WARN=90 VITALS_LIMITS_ALERT=95 VITALS_CTX_ALERT=10)"

vt_assert_eq "E3: sin rate_limits no se muestra nada" "" \
  "$(sline e3 "" VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0)"
vt_assert_eq "E3: five_hour sin porcentaje: nada" "" "$(lim "\"resets_at\":$en80m")"
for basura in '"mucho"' '""' 'null' '-3' '[34]' 'true'; do
  vt_assert_eq "E3: porcentaje $basura: nada, y sin ruido" "" \
    "$(lim "\"used_percentage\":$basura,\"resets_at\":$en80m" 2>&1)"
done
vt_assert_eq "E3: rate_limits con otra forma no rompe el resto de la línea" \
  "🟡${sepc}${esc}[38;5;117mFable 5.2${rst}${sepc}${menta}ctx ▰▰▱▱▱▱▱▱▱▱ 12%${rst}" \
  "$(sline e3 "$(ctx 12),\"rate_limits\":\"pronto\"" 2>&1)"
# En una variable: bash 3.2 hace expansión de llaves con un {..,..} escrito
# dentro de un "$(... "...")" anidado, y partiría el JSON en dos.
raro=',"rate_limits":{"five_hour":[1,2]}'
vt_assert_eq "E3: ...ni un five_hour que no es objeto" \
  "🟡${sepc}${esc}[38;5;117mFable 5.2${rst}${sepc}${menta}ctx ▰▰▱▱▱▱▱▱▱▱ 12%${rst}" \
  "$(sline e3 "$(ctx 12)$raro" 2>&1)"

# Claude Code retira la ventana del payload cuando pasa su resets_at: si sigue
# ahí con la fecha vencida, el payload está rancio y el porcentaje es de una
# ventana que ya se reinició. No se muestra, por alto que sea.
vt_assert_eq "E4: resets_at vencido hace 10 min: el segmento se oculta" "" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$((ahora - 600))" 2>&1)"
vt_assert_eq "E4: ...también en alerta: no queda un 95% ⚠ rojo de una ventana ya reiniciada" "" \
  "$(lim "\"used_percentage\":95,\"resets_at\":$((ahora - 600))" 2>&1)"
vt_assert_eq "E4: ...vencido hace un segundo, hace un mes, o como cadena: oculto igual" "||" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$((ahora - 1))")|$(lim "\"used_percentage\":34,\"resets_at\":$((ahora - 2592000))")|$(lim "\"used_percentage\":34,\"resets_at\":\"$((ahora - 600))\"")"
vt_assert_eq "E4: sin resets_at: el % solo" "${menta}5h 34%${rst}" "$(lim '"used_percentage":34')"
# Lo que no es una fecha vencida sino un dato del que no fiarse —ausente, no
# numérico, el 0 de "sin fecha", o tan lejano que es otra unidad— sigue
# degradando al porcentaje solo.
for basura in '"mañana"' '""' 'null' '0' '-1' '{"at":1}' '99999999999999999999' "$((ahora * 1000 + 4830000))" "$((ahora + 700000))"; do
  vt_assert_eq "E4: resets_at $basura: el % solo, sin ruido" "${menta}5h 34%${rst}" \
    "$(lim "\"used_percentage\":34,\"resets_at\":$basura" 2>&1)"
done
vt_assert_eq "E4: resets_at como cadena numérica o con decimales también vale" \
  "${menta}5h 34% ↻1h20m${rst}|${menta}5h 34% ↻1h20m${rst}" \
  "$(lim "\"used_percentage\":34,\"resets_at\":\"$en80m\"")|$(lim "\"used_percentage\":34,\"resets_at\":$en80m.5")"
vt_assert_eq "E5: VITALS_LIMITS=0 lo apaga" "" \
  "$(lim "\"used_percentage\":34,\"resets_at\":$en80m" VITALS_LIMITS=0)"
vt_assert_eq "E5: va después del costo y antes de la rama" \
  "\$1.50  |  5h 34% ↻1h20m  |  ⎇ main" \
  "$(ref e5 ",\"cost\":{\"total_cost_usd\":1.5}$lims" "⎇ main" "" "$sano" \
      VITALS_COLOR=0 VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0)"

# ---- F: herdr y el .tok reciben texto plano ----------------------------------
# La jaula corre "dentro de herdr" (HERDR_ENV=1, con el doble), así que cada
# corrida de arriba ya publicó. Esta se mira sola, con todo encendido.
rm -f "$VT_JAIL/herdr-calls.log"
out=$(ref f1 "$(ctx 85),\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":12857000}$lims" \
  "⎇ main*" "F4" "$roto" VITALS_AI_BADGE=1)
vt_assert_contains "F1: la línea sí lleva color" "${esc}[38;5;" "$out"
i=0
while [ $i -lt 30 ] && ! grep -q 'report-metadata' "$VT_JAIL/herdr-calls.log" 2>/dev/null; do
  sleep 0.1; i=$((i + 1))
done
vt_assert_eq "F1: el .tok lleva los tres valores en texto plano" \
  "15% libre|\$1.50|✗ claude gemini" "$(paste -s -d '|' "$sd/f1.tok")"
vt_assert_not_contains "F1: ...sin un solo escape" "$esc" "$(cat "$sd/f1.tok")"
llamada=$(grep 'report-metadata' "$VT_JAIL/herdr-calls.log" 2>/dev/null)
vt_assert_contains "F1: lo publicado a herdr es lo mismo" \
  "--token ctx=15% libre --token cost=\$1.50 --token ia=✗ claude gemini" "$llamada"
vt_assert_not_contains "F1: ...sin escapes" "$esc" "$llamada"
vt_assert_not_contains "F1: ...y sin el costo por hora ni la barra" "/h" "$llamada"

# ---- G: un campo vacío no corre a los demás ----------------------------------
# `read` con IFS=tab colapsa tabuladores seguidos: un campo vacío a mitad del
# @tsv haría que cada variable recibiera el valor de la siguiente.
crudo() { # $1 = payload completo; resto = entorno
  local p="$1"; shift
  printf '%s\n' "$p" | env -u NO_COLOR -u SPACECAKE_TERMINAL \
    -u CLAUDE_CODE_BRIDGE_SESSION_ID -u CLAUDE_CODE_REMOTE_SESSION_ID \
    VITALS_COLOR=0 VITALS_IDLE_TIME=0 "$@" "$VT_JAIL/sl/vitals.sh"
}
out=$(crudo "{\"model\":{\"display_name\":\"\"},\"session_id\":\"g1\",\"workspace\":{\"current_dir\":\"$VT_JAIL/proj/s\"},\"context_window\":{\"used_percentage\":12,\"remaining_percentage\":88},\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":12857000}$lims}")
vt_assert_eq "G1: modelo vacío: sale '-' y todo lo demás en su sitio" \
  "🟡  |  -  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  \$1.50 (\$0.42/h)  |  5h 34% ↻1h20m" "$out"
vt_assert_eq "G1: ...y el estado se dio de alta con SU session_id y SU cwd" \
  "$VT_JAIL/proj/s" "$(sed -n 2p "$sd/g1" 2>/dev/null)"

out=$(crudo "{\"model\":{\"display_name\":\"M\"},\"session_id\":\"g2\",\"workspace\":{\"current_dir\":\"$VT_JAIL/proj/s\"},\"context_window\":{\"used_percentage\":\"\",\"remaining_percentage\":\"\"},\"cost\":{\"total_cost_usd\":\"\",\"total_duration_ms\":\"\"}$lims}" 2>&1)
vt_assert_eq "G2: contexto, costo y duración vacíos: el límite no se corre a su hueco" \
  "🟡  |  M  |  ctx --  |  5h 34% ↻1h20m" "$out"
vt_assert_eq "G2: ...ni el cwd" "$VT_JAIL/proj/s" "$(sed -n 2p "$sd/g2" 2>/dev/null)"

out=$(crudo "{\"model\":{\"display_name\":\"M\"},\"session_id\":\"g3\",\"workspace\":{\"current_dir\":\"$VT_JAIL/proj/s\"},\"cost\":{\"total_cost_usd\":1.5},\"rate_limits\":{\"five_hour\":{\"resets_at\":$en80m}}}")
vt_assert_eq "G3: ausentes salteados (sin duración, sin % del límite): nada se corre" \
  "🟡  |  M  |  ctx --  |  \$1.50" "$out"

raro=',"rate_limits":{"five_hour":{"used_percentage":"","resets_at":""},"seven_day":{"used_percentage":72,"resets_at":'$((ahora + 185400))'}}'
out=$(crudo "{\"model\":{\"display_name\":\"M\"},\"session_id\":\"g4\",\"workspace\":{\"current_dir\":\"$VT_JAIL/proj/s\"}$raro}" 2>&1)
vt_assert_eq "G4: five_hour con sus dos campos vacíos: el semanal no se corre a su hueco" \
  "🟡  |  M  |  ctx --  |  7d 72% ↻2d03h" "$out"

# ---- H: sin salto de línea final ---------------------------------------------
vt_assert_eq "H1: con color, la línea no termina en salto" "0" \
  "$(sline h1 "$full" | wc -l | tr -d ' ')"
vt_assert_eq "H1: sin color tampoco" "0" \
  "$(sline h1 "$full" "${viejo[@]}" | wc -l | tr -d ' ')"
vt_assert_eq "H1: ...y su último byte es el del reset, no un espacio" "m" \
  "$(sline h1 "$full" | tail -c 1)"

# ---- I: límite de 7 días -----------------------------------------------------
# $1 = contenido de five_hour, $2 = contenido de seven_day ("" = la ventana no
# viene); resto = entorno. El JSON se arma aquí dentro, en variables: bash 3.2
# expande llaves en un {..,..} escrito dentro de un "$(... "...")" anidado.
ahora=$(date +%s)
lim2() {
  local j=""
  [ -n "$1" ] && j="\"five_hour\":{$1}"
  [ -n "$2" ] && j+="${j:+,}\"seven_day\":{$2}"
  sline i1 ",\"rate_limits\":{$j}" VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0 "${@:3}"
}
en80m=$((ahora + 4830))
en2d3h=$((ahora + 185400))
c5="\"used_percentage\":34,\"resets_at\":$en80m"
s7() { printf '"used_percentage":%s,"resets_at":%s' "$1" "${2:-$en2d3h}"; }
solo5="${menta}5h 34% ↻1h20m${rst}"

vt_assert_eq "I1: las dos ventanas, el semanal holgado: compacto, sin cuenta atrás, tras el de 5 h" \
  "${solo5}${sepc}${menta}7d 41%${rst}" "$(lim2 "$c5" "$(s7 41)")"
vt_assert_eq "I1: el de 5 h sale igual con semanal que sin él" \
  "$(lim2 "$c5" "")" "$(seg "$(lim2 "$c5" "$(s7 41)")" "5h ")"
vt_assert_eq "I1: 59 % sigue compacto" "${menta}7d 59%${rst}" "$(lim2 "" "$(s7 59)")"
vt_assert_eq "I1: porcentaje con decimales: se redondea" "${menta}7d 42%${rst}" "$(lim2 "" "$(s7 41.6)")"

vt_assert_eq "I2: 60 % → durazno, y ahí aparece la cuenta atrás" "${durazno}7d 60% ↻2d03h${rst}" \
  "$(lim2 "" "$(s7 60)")"
vt_assert_eq "I2: 72 % → durazno con cuenta atrás" "${durazno}7d 72% ↻2d03h${rst}" \
  "$(lim2 "" "$(s7 72)")"
vt_assert_eq "I2: 80 % → rojo negrita con ⚠, con cuenta atrás" "${rojo}7d 80% ↻2d03h ⚠${rst}" \
  "$(lim2 "" "$(s7 80)")"
vt_assert_eq "I2: 59,5 % redondea a 60: aviso y cuenta atrás van juntos" "${durazno}7d 60% ↻2d03h${rst}" \
  "$(lim2 "" "$(s7 59.5)")"
vt_assert_eq "I2: usa los mismos umbrales que el de 5 h: con WARN=30, 41 % ya lleva cuenta atrás" \
  "${durazno}7d 41% ↻2d03h${rst}" "$(lim2 "" "$(s7 41)" VITALS_LIMITS_WARN=30)"
vt_assert_eq "I2: ...y con WARN=90 ALERT=95, 85 % sigue compacto y en menta" \
  "${menta}7d 85%${rst}" "$(lim2 "" "$(s7 85)" VITALS_LIMITS_WARN=90 VITALS_LIMITS_ALERT=95 VITALS_CTX_WARN=10)"
vt_assert_eq "I2: las dos en alerta: cada una con su ⚠" \
  "${rojo}5h 91% ↻1h20m ⚠${rst}${sepc}${rojo}7d 95% ↻2d03h ⚠${rst}" \
  "$(lim2 "\"used_percentage\":91,\"resets_at\":$en80m" "$(s7 95)")"

# La cuenta atrás del semanal vive casi siempre en la rama de días de sl_left.
vt_assert_eq "I3: por debajo de 48 h, horas y minutos" "${durazno}7d 72% ↻47h30m${rst}" \
  "$(lim2 "" "$(s7 72 $((ahora + 171030)))")"
vt_assert_eq "I3: desde 48 h, días y horas" "${durazno}7d 72% ↻2d00h${rst}" \
  "$(lim2 "" "$(s7 72 $((ahora + 174600)))")"
vt_assert_eq "I3: casi la semana entera" "${durazno}7d 72% ↻6d23h${rst}" \
  "$(lim2 "" "$(s7 72 $((ahora + 603000)))")"
vt_assert_eq "I3: falta menos de una hora" "${durazno}7d 72% ↻12m${rst}" \
  "$(lim2 "" "$(s7 72 $((ahora + 750)))")"
vt_assert_eq "I3: dentro del tope de 8 días todavía es una fecha" "${durazno}7d 72% ↻7d23h${rst}" \
  "$(lim2 "" "$(s7 72 $((ahora + 690000)))")"

vt_assert_eq "I4: solo viene el semanal" "${menta}7d 41%${rst}" "$(lim2 "" "$(s7 41)")"
vt_assert_eq "I4: solo viene el de 5 h" "$solo5" "$(lim2 "$c5" "")"
vt_assert_eq "I4: seven_day sin porcentaje: solo el de 5 h" "$solo5" \
  "$(lim2 "$c5" "\"resets_at\":$en2d3h")"
vt_assert_eq "I4: five_hour sin porcentaje: solo el semanal" "${menta}7d 41%${rst}" \
  "$(lim2 "\"resets_at\":$en80m" "$(s7 41)")"
for basura in '"mucho"' '""' 'null' '-3' '[41]' 'true'; do
  vt_assert_eq "I4: porcentaje semanal $basura: solo el de 5 h, y sin ruido" "$solo5" \
    "$(lim2 "$c5" "$(s7 "$basura")" 2>&1)"
done
raro=',"rate_limits":{"five_hour":{"used_percentage":34,"resets_at":'$en80m'},"seven_day":[1,2]}'
vt_assert_eq "I4: un seven_day que no es objeto no se lleva al de 5 h ni al resto" \
  "🟡${sepc}${esc}[38;5;117mFable 5.2${rst}${sepc}${menta}ctx --${rst}${sepc}${solo5}" \
  "$(sline i4 "$raro" 2>&1)"

vt_assert_eq "I5: VITALS_LIMITS_WEEK=0 apaga solo el semanal" "$solo5" \
  "$(lim2 "$c5" "$(s7 91)" VITALS_LIMITS_WEEK=0)"
vt_assert_eq "I5: VITALS_LIMITS=0 apaga los dos" "" "$(lim2 "$c5" "$(s7 91)" VITALS_LIMITS=0)"
vt_assert_eq "I5: ...aunque VITALS_LIMITS_WEEK diga 1" "" \
  "$(lim2 "$c5" "$(s7 91)" VITALS_LIMITS=0 VITALS_LIMITS_WEEK=1)"

vt_assert_eq "I6: semanal vencido: se oculta, y el de 5 h sigue" "$solo5" \
  "$(lim2 "$c5" "$(s7 41 $((ahora - 600)))" 2>&1)"
vt_assert_eq "I6: ...también en alerta" "$solo5" \
  "$(lim2 "$c5" "$(s7 97 $((ahora - 600)))" 2>&1)"
vt_assert_eq "I6: el de 5 h vencido: se oculta, y el semanal sigue" "${durazno}7d 72% ↻2d03h${rst}" \
  "$(lim2 "\"used_percentage\":95,\"resets_at\":$((ahora - 600))" "$(s7 72)" 2>&1)"
vt_assert_eq "I6: los dos vencidos: nada" "" \
  "$(lim2 "\"used_percentage\":95,\"resets_at\":$((ahora - 600))" "$(s7 97 $((ahora - 3600)))" 2>&1)"
vt_assert_eq "I6: sin resets_at, en aviso: el % solo" "${durazno}7d 72%${rst}" \
  "$(lim2 "" '"used_percentage":72')"
for basura in '"mañana"' '""' 'null' '0' '-1' '{"at":1}' '99999999999999999999' "$((ahora * 1000 + 185400000))" "$((ahora + 700000))"; do
  vt_assert_eq "I6: resets_at semanal $basura: el % solo, sin ruido" "${durazno}7d 72%${rst}" \
    "$(lim2 "" "$(s7 72 "$basura")" 2>&1)"
done
vt_assert_eq "I6: resets_at como cadena numérica o con decimales también vale" \
  "${durazno}7d 72% ↻2d03h${rst}|${durazno}7d 72% ↻2d03h${rst}" \
  "$(lim2 "" "$(s7 72 "\"$en2d3h\"")")|$(lim2 "" "$(s7 72 "$en2d3h.5")")"

ambos=",\"cost\":{\"total_cost_usd\":1.5},\"rate_limits\":{\"five_hour\":{$c5},\"seven_day\":{$(s7 72)}}"
vt_assert_eq "I7: va después del de 5 h y antes de la rama, y sin color no deja escapes" \
  "\$1.50  |  5h 34% ↻1h20m  |  7d 72% ↻2d03h  |  ⎇ main" \
  "$(ref i7 "$ambos" "⎇ main" "" "$sano" VITALS_COLOR=0 VITALS_CTX=0 VITALS_MODEL=0 VITALS_SEMAFORO=0)"
vt_assert_eq "I7: sin color, la alerta semanal conserva su rojo" \
  "5h 34% ↻1h20m  |  ${rojo}7d 91% ↻2d03h ⚠${rst}" "$(lim2 "$c5" "$(s7 91)" VITALS_COLOR=0)"

# ---- J: entrada inválida -----------------------------------------------------
# Lo que Claude Code no debería mandar nunca, pero llega: un stdin vacío (la
# statusline lanzada a mano o por un wrapper que se comió el payload) o un JSON
# cortado. Antes salía una línea basura y un error de redirección por stderr.
# Cada caso corre contra un CLAUDE_CONFIG_DIR propio y quieto —el de la jaula
# recibe todavía las escrituras en segundo plano de las corridas de arriba—, con
# un estado sembrado para medir que ni se crea ni se toca nada.
jdir="$VT_JAIL/claude-j"
mkdir -p "$jdir/vitals-state"
printf 'working\n/x\n\n1\nv2\n' >"$jdir/vitals-state/sembrado"
touch -t 202001010000 "$jdir/vitals-state/sembrado" "$jdir/vitals-state" "$jdir"
foto() { find "$jdir" -exec stat -f '%N %m %z' {} + | sort; }
antes=$(foto)
inval() { # $1 = lo que llega por stdin, tal cual. Deja j_out, j_err y j_rc
  j_out=$(printf '%s' "$1" | env -u NO_COLOR -u SPACECAKE_TERMINAL \
    -u CLAUDE_CODE_BRIDGE_SESSION_ID -u CLAUDE_CODE_REMOTE_SESSION_ID \
    CLAUDE_CONFIG_DIR="$jdir" VITALS_AI_BADGE=1 "$VT_JAIL/sl/vitals.sh" 2>"$VT_JAIL/j.err"; printf '|%s' "$?")
  j_rc=${j_out##*|}; j_out=${j_out%|*}
  j_err=$(cat "$VT_JAIL/j.err")
}
cortado="{\"model\":{\"display_name\":\"Fable 5.2\"},\"session_id\":\"j1\",\"workspace\":{\"current_dir\":\"$VT_JAIL/proj/s\""
malos=('' ' ' $'\n' '{' 'esto no es JSON' "$cortado" '[]' '"cadena"' '42' '{"model":')
nombres=('vacío' 'un espacio' 'solo un salto de línea' 'una llave suelta' 'texto que no es JSON'
         'un payload real cortado a la mitad' 'un arreglo' 'una cadena' 'un número' 'un objeto sin cerrar')
n=0
while [ "$n" -lt "${#malos[@]}" ]; do
  inval "${malos[$n]}"
  vt_assert_eq "J$((n + 1)): stdin ${nombres[$n]}: una línea mínima y honesta, sin semáforo ni color" \
    "vitals: sin datos" "$j_out"
  vt_assert_eq "J$((n + 1)): ...rc 0" "0" "$j_rc"
  vt_assert_eq "J$((n + 1)): ...nada por stderr" "" "$j_err"
  n=$((n + 1))
done
vt_assert_eq "J: ninguna de esas corridas creó ni tocó un archivo" "$antes" "$(foto)"
vt_assert_eq "J: ...ni dio de alta la sesión del payload cortado" "no" \
  "$([ -e "$jdir/vitals-state/j1" ] && printf 'sí' || printf 'no')"
vt_assert_eq "J: ...ni lanzó un refresco de las IAs" \
  "ninguno" "$(sleep 0.3; cat "$VT_JAIL/refresh.log" 2>/dev/null || printf 'ninguno')"
# Con el config dir sin crear siquiera, sigue sin crearlo.
rm -rf "$jdir"
inval ''
vt_assert_eq "J: sin CLAUDE_CONFIG_DIR en disco, stdin vacío no lo crea" "vitals: sin datos|0||no" \
  "$j_out|$j_rc|$j_err|$([ -e "$jdir" ] && printf 'sí' || printf 'no')"
# Y la frontera: un JSON válido y pobre NO es entrada inválida; sigue pintando
# la línea normal con lo que tenga.
vt_assert_eq "J: un objeto válido sin modelo ni contexto sigue siendo una línea normal" \
  "🟡${sepc}${esc}[38;5;117mUnknown model${rst}${sepc}${menta}ctx --${rst}" \
  "$(printf '{"session_id":"j9"}' | env -u NO_COLOR -u VITALS_COLOR VITALS_IDLE_TIME=0 "$VT_JAIL/sl/vitals.sh" 2>&1)"

# ---- K: ajuste al ancho ------------------------------------------------------
# VITALS_WIDTH fija el ancho que la línea no debe pasar; sin él manda COLUMNS,
# que es por donde Claude Code le dice a la statusline el ancho del terminal
# (menos las 4 columnas de margen que él añade).
ahora=$(date +%s)
en80m=$((ahora + 4830))
en2d3h=$((ahora + 185400))
# El ancho visible medido por fuera, con otras herramientas que las de
# vitals.sh: escapes fuera con sed, caracteres con wc -m en un locale UTF-8, y
# una columna más por cada símbolo de ancho doble.
ancho_real() {
  local s t e n
  s=$(printf '%s' "$1" | LC_ALL=C sed $'s/\033\\[[0-9;]*m//g')
  n=$(printf '%s' "$s" | LC_ALL=en_US.UTF-8 wc -m | tr -d ' ')
  for e in 🟡 🟢 🔴 ⚪ 📡; do
    t=${s//$e/}
    n=$((n + (${#s} - ${#t}) / ${#e}))
  done
  printf '%s' "$n"
}
vt_assert_eq "K0: la vara de medir: un emoji doble cuenta 2, un ▰ cuenta 1 y un escape, 0" \
  "2|4|6" "$(ancho_real "🟡")|$(ancho_real "▰▱⚖✓")|$(ancho_real "${rojo}ctx 1%${rst}")"

kfull="$(ctx 12),\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":12857000},\"rate_limits\":{\"five_hour\":{\"used_percentage\":34,\"resets_at\":$en80m},\"seven_day\":{\"used_percentage\":41,\"resets_at\":$en2d3h}}"
# Todo encendido y todo sano: es la línea que más pasos de degradación admite.
kline() { # entorno
  ref k1 "$kfull" "⎇ main*" "OK" "$sano" VITALS_AI_BADGE=1 CLAUDE_CODE_BRIDGE_SESSION_ID=x "$@"
}
# shellcheck disable=SC2016  # los $ de aquí y de la lista de pasos son precios, no variables
k0='🟡  |  Fable 5.2  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  $1.50 ($0.42/h)  |  5h 34% ↻1h20m  |  7d 41%  |  ⎇ main*  |  ⚖ ✓  |  3IA ✓  |  📡 rc'
vt_assert_eq "K1: sin ancho conocido (ni VITALS_WIDTH ni COLUMNS) la línea sale entera" \
  "$k0" "$(kline VITALS_COLOR=0)"
w0=$(ancho_real "$k0")
vt_assert_eq "K1: la línea de referencia mide 128 columnas" "128" "$w0"
vt_assert_eq "K1: con el ancho justo no se toca nada" "$k0" "$(kline VITALS_COLOR=0 VITALS_WIDTH="$w0")"
vt_assert_eq "K1: con ancho de sobra tampoco" "$k0" "$(kline VITALS_COLOR=0 VITALS_WIDTH=500)"
con=$(kline)
vt_assert_eq "K1: con color y ancho de sobra, byte a byte la de sin ajuste" "$con" "$(kline VITALS_WIDTH=500)"
vt_assert_eq "K1: ...y es la misma que con VITALS_FIT=0" "$con" "$(kline VITALS_FIT=0)"

# Cada paso, en su orden: a cada línea se le pide caber en una columna menos de
# lo que mide, y tiene que salir exactamente la siguiente de la lista.
# shellcheck disable=SC2016
pasos=(
  '🟡  |  Fable 5.2  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  $1.50 ($0.42/h)  |  5h 34% ↻1h20m  |  7d 41%  |  ⎇ main*  |  ⚖ ✓  |  3IA ✓'
  '🟡  |  Fable 5.2  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  $1.50 ($0.42/h)  |  5h 34% ↻1h20m  |  7d 41%  |  ⎇ main*  |  ⚖ ✓'
  '🟡  |  Fable 5.2  |  ctx ▰▰▱▱▱▱▱▱▱▱ 12%  |  $1.50 ($0.42/h)  |  5h 34% ↻1h20m  |  7d 41%  |  ⎇ main*'
  '🟡 | Fable 5.2 | ctx ▰▰▱▱▱▱▱▱▱▱ 12% | $1.50 ($0.42/h) | 5h 34% ↻1h20m | 7d 41% | ⎇ main*'
  '🟡 | Fable 5.2 | ctx 12% | $1.50 ($0.42/h) | 5h 34% ↻1h20m | 7d 41% | ⎇ main*'
  '🟡 | Fable 5.2 | ctx 12% | $1.50 | 5h 34% ↻1h20m | 7d 41% | ⎇ main*'
  '🟡 | Fable 5.2 | ctx 12% | $1.50 | 5h 34% ↻1h20m | ⎇ main*'
  '🟡 | Fable 5.2 | ctx 12% | $1.50 | 5h 34% | ⎇ main*'
  '🟡 | ctx 12% | $1.50 | 5h 34% | ⎇ main*'
  '🟡 | ctx 12% | $1.50 | 5h 34%'
)
nombres=('se va 📡 rc' 'se va 3IA ✓' 'se va ⚖ ✓' 'separadores estrechos' 'se va la barra del contexto'
         'se va el ritmo por hora' 'se va el 7d entero (holgado)' 'se va la cuenta atrás del 5h'
         'se va el modelo' 'se va la rama')
previa="$k0"; n=0
while [ "$n" -lt "${#pasos[@]}" ]; do
  w=$(($(ancho_real "$previa") - 1))
  out=$(kline VITALS_COLOR=0 VITALS_WIDTH="$w")
  vt_assert_eq "K2: paso $((n + 1)) (ancho $w): ${nombres[$n]}" "${pasos[$n]}" "$out"
  vt_assert_eq "K2: ...y lo que queda sí cabe" "sí" \
    "$([ "$(ancho_real "$out")" -le "$w" ] && printf 'sí' || printf 'no: %s' "$(ancho_real "$out")")"
  previa="${pasos[$n]}"; n=$((n + 1))
done
vt_assert_eq "K2: ya no queda nada que quitar: en 5 columnas sale lo mínimo y que corte Claude Code" \
  "$previa" "$(kline VITALS_COLOR=0 VITALS_WIDTH=5)"
vt_assert_eq "K2: no se salta pasos: con sitio para el paso 4, no se toca la barra ni el ritmo" \
  "${pasos[3]}" "$(kline VITALS_COLOR=0 VITALS_WIDTH="$(ancho_real "${pasos[3]}")")"

# El ancho que calcula vitals.sh coincide con el real: la frontera entre "cabe"
# y "no cabe" está exactamente en el ancho medido por fuera, con emoji, con
# color (los escapes no cuentan) y en un locale que cuenta bytes.
wc_=$(ancho_real "$con")
vt_assert_eq "K3: la línea con color mide lo mismo que sin color" "$w0" "$wc_"
vt_assert_eq "K3: con color, en su ancho justo sale entera" "$con" "$(kline VITALS_WIDTH="$wc_")"
out=$(kline VITALS_WIDTH=$((wc_ - 1)))
vt_assert_not_contains "K3: ...y con una columna menos ya se degrada (se va 📡 rc)" "📡" "$out"
vt_assert_eq "K3: ...quedando el resto idéntico, con sus colores" "${con%"${sepc}"*}" "$out"
vt_assert_eq "K3: en locale C (que cuenta bytes) el ancho justo también deja la línea entera" \
  "$k0" "$(kline VITALS_COLOR=0 VITALS_WIDTH="$w0" LC_ALL=C)"
vt_assert_eq "K3: ...y una columna menos quita solo el primer paso" \
  "${pasos[0]}" "$(kline VITALS_COLOR=0 VITALS_WIDTH=$((w0 - 1)) LC_ALL=C)"
vt_assert_eq "K3: ...igual sin ninguna variable de locale" \
  "${pasos[0]}" "$(kline VITALS_COLOR=0 VITALS_WIDTH=$((w0 - 1)) LC_ALL= LANG= LC_CTYPE=)"
out=$(kline VITALS_WIDTH="$(ancho_real "${pasos[4]}")")
vt_assert_eq "K3: con color, los separadores estrechos conservan su gris y cada segmento su tono" \
  "🟡 ${gris}|${rst} ${esc}[38;5;117mFable 5.2${rst} ${gris}|${rst} ${menta}ctx 12%${rst} ${gris}|${rst} ${esc}[38;5;186m\$1.50 (\$0.42/h)${rst} ${gris}|${rst} ${menta}5h 34% ↻1h20m${rst} ${gris}|${rst} ${menta}7d 41%${rst} ${gris}|${rst} ${esc}[38;5;183m⎇ main*${rst}" \
  "$out"
# Con el tiempo detenido en el semáforo ("🟡 3m"): el semáforo entero se queda.
printf 'idle\n%s\n\n1\nv2\n' "$VT_JAIL/proj/s" >"$sd/k1"
touch -t "$(date -r $((ahora - 200)) '+%Y%m%d%H%M.%S')" "$sd/k1"
out=$(kline VITALS_COLOR=0 VITALS_IDLE_TIME=1 VITALS_WIDTH=5)
vt_assert_eq "K3: el semáforo conserva su tiempo aunque no quepa nada" \
  "🟡 3m | ctx 12% | \$1.50 | 5h 34%" "$out"
rm -f "$sd/k1"

# Lo que está en aviso o en alerta no se quita nunca, por estrecho que sea.
kalerta="$(ctx 85),\"cost\":{\"total_cost_usd\":1.5,\"total_duration_ms\":12857000},\"rate_limits\":{\"five_hour\":{\"used_percentage\":91,\"resets_at\":$en80m},\"seven_day\":{\"used_percentage\":72,\"resets_at\":$en2d3h}}"
out=$(ref k4 "$kalerta" "⎇ main*" "STOP F4" "$roto" VITALS_AI_BADGE=1 CLAUDE_CODE_BRIDGE_SESSION_ID=x VITALS_WIDTH=1)
vt_assert_eq "K4: ctx alto, 5h en alerta (con su cuenta atrás), 7d en aviso, STOP y 3IA ✗ se quedan" \
  "🟡 ${gris}|${rst} ${rojo}ctx 85% ⚠${rst} ${gris}|${rst} ${esc}[38;5;186m\$1.50${rst} ${gris}|${rst} ${rojo}5h 91% ↻1h20m ⚠${rst} ${gris}|${rst} ${durazno}7d 72%${rst} ${gris}|${rst} ${rojo}⚖ STOP F4${rst} ${gris}|${rst} ${rojo}3IA ✗ claude gemini${rst}" \
  "$out"
out=$(ref k4 "" "" "F7 gate" "$sano" VITALS_AI_BADGE=1 VITALS_COLOR=0 VITALS_WIDTH=1)
vt_assert_eq "K4: el gate se queda (y 'ctx --' también: no hay barra que quitarle)" \
  "🟡 | ctx -- | ${esc}[1;33m⚖ F7 gate${rst}" "$out"
out=$(ref k4 "" "" "F4" "$sano" VITALS_AI_BADGE=1 VITALS_COLOR=0 VITALS_CTX=0 VITALS_WIDTH=1)
vt_assert_eq "K4: la fase de una auditoría en curso no es un 'todo bien': se queda" "🟡 | ⚖ F4" "$out"
vt_assert_eq "K4: el 5h en aviso (no alerta) conserva su cuenta atrás" \
  "${durazno}5h 60% ↻1h20m${rst}" \
  "$(lim2 "\"used_percentage\":60,\"resets_at\":$en80m" "" VITALS_WIDTH=1)"
# El semanal: primero pierde la cuenta atrás (que solo lleva desde el aviso) y,
# como está en aviso, entero no se va.
c5="\"used_percentage\":34,\"resets_at\":$en80m"
s72="\"used_percentage\":72,\"resets_at\":$en2d3h"
l0='5h 34% ↻1h20m  |  7d 72% ↻2d03h'
vt_assert_eq "K5: los dos límites, sin ajuste" "$l0" "$(lim2 "$c5" "$s72" VITALS_COLOR=0)"
vt_assert_eq "K5: una columna menos: separador estrecho" "5h 34% ↻1h20m | 7d 72% ↻2d03h" \
  "$(lim2 "$c5" "$s72" VITALS_COLOR=0 VITALS_WIDTH=$(($(ancho_real "$l0") - 1)))"
vt_assert_eq "K5: otra menos: se va la cuenta atrás del 7d, antes que la del 5h" "5h 34% ↻1h20m | 7d 72%" \
  "$(lim2 "$c5" "$s72" VITALS_COLOR=0 VITALS_WIDTH=28)"
vt_assert_eq "K5: otra menos: la del 5h; el 7d en aviso se queda" "5h 34% | 7d 72%" \
  "$(lim2 "$c5" "$s72" VITALS_COLOR=0 VITALS_WIDTH=21)"
vt_assert_eq "K5: el 7d en alerta pierde la cuenta atrás pero no el ⚠ ni el rojo" \
  "5h 34% | ${rojo}7d 91% ⚠${rst}" \
  "$(lim2 "$c5" "\"used_percentage\":91,\"resets_at\":$en2d3h" VITALS_COLOR=0 VITALS_WIDTH=1)"
vt_assert_eq "K5: con VITALS_CTX_BAR=0 el contexto también se compacta" "ctx 70%" \
  "$(sline k5 "$(ctx 70)" VITALS_COLOR=0 VITALS_CTX_BAR=0 VITALS_MODEL=0 VITALS_SEMAFORO=0 VITALS_WIDTH=10)"

# Los interruptores y de dónde sale el ancho.
vt_assert_eq "K6: VITALS_FIT=0 no degrada nunca, ni con VITALS_WIDTH ni con COLUMNS" "$k0|$k0" \
  "$(kline VITALS_COLOR=0 VITALS_FIT=0 VITALS_WIDTH=20)|$(kline VITALS_COLOR=0 VITALS_FIT=0 COLUMNS=20)"
for basura in ancho 80x -5 0 1e2 "" " " 999999; do
  vt_assert_eq "K6: VITALS_WIDTH=[$basura] no es un ancho: la línea sale entera, sin ruido" "$k0" \
    "$(kline VITALS_COLOR=0 "VITALS_WIDTH=$basura" 2>&1)"
done
vt_assert_eq "K7: sin VITALS_WIDTH manda COLUMNS menos 4 de margen: justo, entera" "$k0" \
  "$(kline VITALS_COLOR=0 COLUMNS=$((w0 + 4)))"
vt_assert_eq "K7: ...y con una columna menos, el primer paso" "${pasos[0]}" \
  "$(kline VITALS_COLOR=0 COLUMNS=$((w0 + 3)))"
vt_assert_eq "K7: un panel de 80 columnas: caben 76, y la línea queda en 61" \
  "🟡 | Fable 5.2 | ctx 12% | \$1.50 | 5h 34% ↻1h20m | 7d 41% | ⎇ main*" \
  "$(kline VITALS_COLOR=0 COLUMNS=80)"
vt_assert_eq "K7: VITALS_WIDTH manda sobre COLUMNS" "$k0" \
  "$(kline VITALS_COLOR=0 COLUMNS=40 VITALS_WIDTH=500)"
vt_assert_eq "K7: un VITALS_WIDTH que no es número deja mandar a COLUMNS" "${pasos[0]}" \
  "$(kline VITALS_COLOR=0 COLUMNS=$((w0 + 3)) VITALS_WIDTH=ancho)"
for basura in ancho 80x -5 0 3 4 ""; do
  vt_assert_eq "K7: COLUMNS=[$basura] no da un ancho útil: la línea sale entera, sin ruido" "$k0" \
    "$(kline VITALS_COLOR=0 "COLUMNS=$basura" 2>&1)"
done
vt_assert_eq "K8: ajustada o no, la línea no termina en salto" "0|0" \
  "$(kline VITALS_WIDTH=30 | wc -l | tr -d ' ')|$(kline VITALS_WIDTH=500 | wc -l | tr -d ' ')"

# ---- L: registro del costo (vitals-cost/) ------------------------------------
# El contrato con `vitals cost`: un archivo por sesión con v1, el cwd, el último
# costo visto en centavos y una línea "fecha<TAB>centavos" por día con gasto.
# La fecha se fija con un doble de `date` en el PATH de la jaula, que solo
# responde por la llamada exacta de vitals.sh y solo si la prueba le da un día;
# todo lo demás va al date de verdad. El doble de `mv` anota cada llamada: es
# como se demuestra que un refresco sin cambio de costo no lanza ninguna.
cat >"$VT_JAIL/bin/date" <<'SH'
#!/bin/bash
if [ -n "${VT_FAKE_DAY:-}" ] && [ "$#" -eq 1 ] && [ "$1" = '+%s %Y-%m-%d' ]; then
  printf '%s %s\n' "$(/bin/date +%s)" "$VT_FAKE_DAY"
  exit 0
fi
exec /bin/date "$@"
SH
cat >"$VT_JAIL/bin/mv" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"${VITALS_JAIL:?}/mv-calls.log"
exec /bin/mv "$@"
SH
chmod +x "$VT_JAIL/bin/date" "$VT_JAIL/bin/mv"
kd="$CLAUDE_CONFIG_DIR/vitals-cost"
rm -rf "$kd"
tab=$'\t'
kcwd="$VT_JAIL/proj/s"
# $1 = sid  $2 = costo en USD  $3 = duración en ms ("" = no viene)  $4 = día
# resto = entorno. El JSON se arma en variables (ver la nota de bash 3.2 en E3).
costlog() {
  local sid="$1" j="\"total_cost_usd\":$2" dia="$4" p
  [ -n "$3" ] && j+=",\"total_duration_ms\":$3"
  shift 4
  p="{\"model\":{\"display_name\":\"M\"},\"session_id\":\"$sid\",\"workspace\":{\"current_dir\":\"$kcwd\"},\"cost\":{$j}}"
  crudo "$p" VT_FAKE_DAY="$dia" "$@"
}
lista() { find "$kd" -mindepth 1 -maxdepth 1 -exec basename {} \; | sort | paste -s -d ' ' -; }
mvs() { wc -l <"$VT_JAIL/mv-calls.log" 2>/dev/null | tr -d ' '; }
huella() { stat -f '%i %m %z' "$1"; }

vt_assert_eq "L0: el doble de date fija el día solo para la llamada de vitals.sh" \
  "2026-03-01|$(/bin/date +%Y)" \
  "$(VT_FAKE_DAY=2026-03-01 date '+%s %Y-%m-%d' | cut -d' ' -f2)|$(VT_FAKE_DAY=2026-03-01 date +%Y)"

: >"$VT_JAIL/mv-calls.log"
out=$(costlog l1 1.5 60000 2026-03-01 2>&1)
vt_assert_eq "L1: sesión nueva (1 min): todo su costo es gasto de hoy" \
  "v1|$kcwd|150|2026-03-01${tab}150" "$(paste -s -d '|' "$kd/l1")"
vt_assert_eq "L1: ...la línea que se pinta no cambia por registrar, ni hay ruido" "🟡  |  M  |  ctx --  |  \$1.50" "$out"
vt_assert_eq "L1: ...con un solo mv, y sin dejar temporales" "1|l1" "$(mvs)|$(lista)"
vt_assert_eq "L1: ...y el archivo termina en salto de línea" "4" "$(wc -l <"$kd/l1" | tr -d ' ')"
costlog l1b 0.07 "" 2026-03-01 >/dev/null
vt_assert_eq "L1: sin dato de duración también es nueva (y 7 centavos son 7, no octal)" \
  "v1|$kcwd|7|2026-03-01${tab}7" "$(paste -s -d '|' "$kd/l1b")"
costlog l1c 0 1000 2026-03-01 >/dev/null
vt_assert_eq "L1: nueva y todavía en \$0.00: se da de alta sin línea de gasto" "v1|$kcwd|0" "$(paste -s -d '|' "$kd/l1c")"
costlog l1c 0.3 1200000 2026-03-01 >/dev/null
vt_assert_eq "L1: ...y su primer gasto, 20 min después, sí se cuenta (ya tenía archivo)" \
  "v1|$kcwd|30|2026-03-01${tab}30" "$(paste -s -d '|' "$kd/l1c")"

costlog l2 12.34 3600000 2026-03-01 >/dev/null
vt_assert_eq "L2: sesión que ya llevaba 1 h abierta: se rebasa al costo actual, SIN gasto" \
  "v1|$kcwd|1234" "$(paste -s -d '|' "$kd/l2")"
costlog l2 12.84 3700000 2026-03-01 >/dev/null
vt_assert_eq "L2: ...y desde ahí solo cuenta lo nuevo" \
  "v1|$kcwd|1284|2026-03-01${tab}50" "$(paste -s -d '|' "$kd/l2")"
costlog l2b 5 600000 2026-03-01 >/dev/null
costlog l2c 5 599999 2026-03-01 >/dev/null
vt_assert_eq "L2: la frontera son 10 minutos justos: a los 10 ya estaba abierta, un ms antes es nueva" \
  "v1|$kcwd|500 / v1|$kcwd|500|2026-03-01${tab}500" \
  "$(paste -s -d '|' "$kd/l2b") / $(paste -s -d '|' "$kd/l2c")"

costlog l1 2.25 120000 2026-03-01 >/dev/null
vt_assert_eq "L3: el costo sube 75 centavos el mismo día: se suman a su línea" \
  "v1|$kcwd|225|2026-03-01${tab}225" "$(paste -s -d '|' "$kd/l1")"
costlog l1 3 90000000 2026-03-02 >/dev/null
vt_assert_eq "L4: cambia el día: línea nueva, y la de ayer no se toca" \
  "v1|$kcwd|300|2026-03-01${tab}225|2026-03-02${tab}75" "$(paste -s -d '|' "$kd/l1")"
costlog l1 0.4 90100000 2026-03-02 >/dev/null
vt_assert_eq "L5: el costo baja (/clear lo reinició): cuenta el valor nuevo entero" \
  "v1|$kcwd|40|2026-03-01${tab}225|2026-03-02${tab}115" "$(paste -s -d '|' "$kd/l1")"
costlog l1 0.4 90200000 2026-03-04 >/dev/null
costlog l1 1 90300000 2026-03-04 >/dev/null
vt_assert_eq "L5: ...y un día sin gasto no deja línea" \
  "v1|$kcwd|100|2026-03-01${tab}225|2026-03-02${tab}115|2026-03-04${tab}60" "$(paste -s -d '|' "$kd/l1")"

# Sin cambio de costo: ni se reescribe ni se lanza un mv, que es el camino de
# casi todos los refrescos.
touch -t 202001010000 "$kd/l1"
antes=$(huella "$kd/l1"); antes_dir=$(lista)
: >"$VT_JAIL/mv-calls.log"
costlog l1 1 90400000 2026-03-04 >/dev/null
costlog l1 1.004 90500000 2026-03-04 >/dev/null
costlog l1 1 90600000 2026-03-05 >/dev/null
vt_assert_eq "L6: tres refrescos sin cambio (uno ya en otro día): mismo inodo, mtime y tamaño" \
  "$antes" "$(huella "$kd/l1")"
vt_assert_eq "L6: ...ni un mv" "0" "$(mvs)"
vt_assert_eq "L6: ...ni un archivo nuevo en el directorio" "$antes_dir" "$(lista)"

# Archivo estropeado: se rebasa al costo actual sin inventar gasto, y las
# líneas de día que sí son válidas se conservan.
sanea() { # $1 = descripción  $2 = contenido estropeado  $3 = lo que debe quedar
  printf '%b' "$2" >"$kd/l7"
  costlog l7 9.99 60000 2026-03-05 >"$VT_JAIL/l7.out" 2>&1
  vt_assert_eq "L7: $1" "$3" "$(paste -s -d '|' "$kd/l7")"
  vt_assert_eq "L7: ...sin ruido" "🟡  |  M  |  ctx --  |  \$9.99" "$(cat "$VT_JAIL/l7.out")"
}
dias="2026-03-01\t225\n2026-03-02\t115\n"
diasq="2026-03-01${tab}225|2026-03-02${tab}115"
sanea "versión distinta de v1: rebasado, días conservados" "v2\n/otro\n100\n$dias" "v1|$kcwd|999|$diasq"
sanea "último costo no numérico" "v1\n/otro\nmucho\n$dias" "v1|$kcwd|999|$diasq"
sanea "último costo vacío" "v1\n/otro\n\n$dias" "v1|$kcwd|999|$diasq"
sanea "último costo negativo" "v1\n/otro\n-5\n$dias" "v1|$kcwd|999|$diasq"
sanea "archivo vacío (truncado)" "" "v1|$kcwd|999"
sanea "cortado tras el cwd" "v1\n/otro\n" "v1|$kcwd|999"
sanea "basura binaria" "\001\002\tx\n\n\n\377\n" "v1|$kcwd|999"
sanea "líneas de día inválidas entre las buenas: solo quedan las buenas" \
  "vX\n/otro\n100\n2026-03-01\t225\nayer\t50\n2026-03-02\t-3\n2026-3-2\t9\n2026-03-02\t115\n2026-03-03\n" \
  "v1|$kcwd|999|$diasq"
sanea "una línea de HOY válida se conserva tal cual: el rebase no le suma nada" \
  "v2\n/otro\n100\n2026-03-05\t40\n" "v1|$kcwd|999|2026-03-05${tab}40"
# Un archivo sano con una línea rota dentro: el delta sí se cuenta, la rota se va.
printf 'v1\n/otro\n900\n2026-03-01\t225\nrota\n2026-03-05\t40' >"$kd/l7"
costlog l7 9.99 60000 2026-03-05 >/dev/null
vt_assert_eq "L7: sano con una línea rota y sin salto final: suma el delta a hoy y descarta la rota" \
  "v1|$kcwd|999|2026-03-01${tab}225|2026-03-05${tab}139" "$(paste -s -d '|' "$kd/l7")"
printf 'v1\n/otro\n100\n2026-03-01\t225\n' >"$kd/l7"; chmod 000 "$kd/l7"
out=$(costlog l7 9.99 60000 2026-03-05 2>&1)
vt_assert_eq "L7: archivo ilegible: se rebasa sin gasto (sus días no se pueden leer) y sin ruido" \
  "v1|$kcwd|999 / 🟡  |  M  |  ctx --  |  \$9.99" "$(paste -s -d '|' "$kd/l7" 2>&1) / $out"
costlog l7 10.99 70000 2026-03-05 >/dev/null
vt_assert_eq "L7: ...y después de saneado cuenta con normalidad" \
  "v1|$kcwd|1099|2026-03-05${tab}100" "$(paste -s -d '|' "$kd/l7")"

out=$(costlog l8 1.5 60000 2026-03-05 VITALS_COST_LOG=0)
vt_assert_eq "L8: VITALS_COST_LOG=0 no registra nada (y el costo se sigue mostrando)" \
  "no|🟡  |  M  |  ctx --  |  \$1.50" "$([ -e "$kd/l8" ] && printf 'sí' || printf 'no')|$out"
out=$(costlog l8 1.5 60000 2026-03-05 VITALS_COST=0)
vt_assert_eq "L8: VITALS_COST=0 no lo muestra pero se sigue registrando" \
  "🟡  |  M  |  ctx -- / v1|$kcwd|150|2026-03-05${tab}150" "$out / $(paste -s -d '|' "$kd/l8")"

kcwd="$VT_JAIL/proj/con  dos espacios y ñ"
mkdir -p "$kcwd"
costlog l9 1.5 60000 2026-03-05 >/dev/null
vt_assert_eq "L9: cwd con espacios (y dos seguidos): tal cual en la línea 2" \
  "v1|$kcwd|150|2026-03-05${tab}150" "$(paste -s -d '|' "$kd/l9")"
kcwd="$VT_JAIL/proj/s"
costlog l9 1.5 70000 2026-03-05 >/dev/null
vt_assert_eq "L9: la sesión cambia de directorio sin gastar: el archivo no se toca" \
  "$VT_JAIL/proj/con  dos espacios y ñ" "$(sed -n 2p "$kd/l9")"
costlog l9 1.6 80000 2026-03-05 >/dev/null
vt_assert_eq "L9: ...y con el siguiente gasto la línea 2 pasa al cwd actual" \
  "v1|$kcwd|160|2026-03-05${tab}160" "$(paste -s -d '|' "$kd/l9")"

antes_dir=$(lista)
out=$(crudo "{\"model\":{\"display_name\":\"M\"},\"workspace\":{\"current_dir\":\"$kcwd\"},\"cost\":{\"total_cost_usd\":1.5}}" VT_FAKE_DAY=2026-03-05 2>&1)
vt_assert_eq "L10: sin session_id no se crea nada (ni un archivo '-')" \
  "$antes_dir|🟡  |  M  |  ctx --  |  \$1.50" "$(lista)|$out"
crudo "{\"model\":{\"display_name\":\"M\"},\"session_id\":\"l10\",\"workspace\":{\"current_dir\":\"$kcwd\"}}" VT_FAKE_DAY=2026-03-05 >/dev/null 2>&1
costlog l10 -3 60000 2026-03-05 >/dev/null 2>&1
costlog l10 '"mucho"' 60000 2026-03-05 >/dev/null 2>&1
costlog ../l10 1.5 60000 2026-03-05 >/dev/null 2>&1
vt_assert_eq "L10: sin costo, con costo negativo o no numérico, o con un session_id con '/': nada" \
  "$antes_dir|no" "$(lista)|$(grep -qx v1 "$CLAUDE_CONFIG_DIR/l10" 2>/dev/null && printf 'sí' || printf 'no')"
costlog l11 1.5 60000 "" >/dev/null 2>&1
vt_assert_eq "L10: con la fecha de verdad (sin doble) la línea lleva el día local de hoy" \
  "v1|$kcwd|150|$(/bin/date +%Y-%m-%d)${tab}150" "$(paste -s -d '|' "$kd/l11")"
vt_assert_eq "L11: el historial vive fuera de vitals-state/, donde lo barrería la recolección de basura" \
  "sí|no" "$([ -f "$CLAUDE_CONFIG_DIR/vitals-cost/l1" ] && printf 'sí' || printf 'no')|$([ -e "$sd/vitals-cost" ] && printf 'sí' || printf 'no')"
rm -f "$VT_JAIL/bin/date" "$VT_JAIL/bin/mv"

vt_rmjail
vt_summary "test-statusline"
