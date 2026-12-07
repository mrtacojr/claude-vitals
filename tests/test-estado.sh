#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root y vt_real_home los define harness.sh
# tests/test-estado.sh — el estado interno y la reconciliación contra herdr.
#
# El defecto que esto vigila: siete sesiones midieron 117-147 horas diciendo
# «te espero» porque su línea 1 la escribió la versión que traducía cualquier
# Notification a "waiting", y una sesión quieta no recibe el evento que la
# corregiría. La regla nueva: un "waiting" con marca de formato (línea 5) es
# palabra de primera mano y nadie lo pisa; uno sin marca es sospechoso y en el
# listado se contrasta contra lo que herdr ve hoy — blocked lo confirma,
# working/idle/done lo desmienten, y sin dato se queda el rojo.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

uuid_falso="6F9619FF-8B86-D011-B42D-00C04FC964FF"

# ---- A: el mapeo por notification_type, en corto -----------------------------
vt_mkjail
out=$(bash -c '
  . "$1/vitals-lib.sh"
  printf "%s|" "$(vitals_state_internal Notification permission_prompt)"
  printf "%s|" "$(vitals_state_internal Notification idle_prompt)"
  printf "%s|" "$(vitals_state_internal Notification tipo_que_no_existe)"
  printf "%s|" "$(vitals_state_internal UserPromptSubmit "")"' _ "$vt_root")
vt_assert_eq "A: permission_prompt→waiting · idle_prompt→idle · desconocido→conservar · prompt→working" \
  "waiting|idle||working|" "$out"
# Una herramienta que termina, bien o mal, deja la sesión trabajando; y las dos
# tablas (herdr e interna) lo dicen a la vez porque son una sola.
out=$(bash -c '
  . "$1/vitals-lib.sh"
  for e in PostToolUse PostToolUseFailure; do
    printf "%s/%s|" "$(vitals_herdr_state "$e" "")" "$(vitals_state_internal "$e" "")"
  done
  vitals_herdr_state EventoQueNoExiste "" || printf "rc=%s" "$?"' _ "$vt_root")
vt_assert_eq "A: PostToolUse y PostToolUseFailure→working; un evento desconocido no tiene estado" \
  "working/working|working/working|rc=1" "$out"
# Los dos finales de turno —el normal y el que muere por error de API— dejan la
# sesión detenida, no esperándote: StopFailure no es `blocked` para herdr ni
# `waiting` para vitals.
out=$(bash -c '
  . "$1/vitals-lib.sh"
  for e in Stop StopFailure; do
    printf "%s/%s|" "$(vitals_herdr_state "$e" "")" "$(vitals_state_internal "$e" "")"
  done' _ "$vt_root")
vt_assert_eq "A: Stop y StopFailure→idle, en las dos tablas a la vez" \
  "idle/idle|idle/idle|" "$out"
# Los tres desenlaces de una espera por límite de uso van a tres estados
# distintos, que es lo que dice de cada uno la documentación de hooks: `fired`
# es "Claude Code continues your task" (trabaja sola), `disabled` es "ends its
# wait … without continuing your task" (detenida) y `stale` es "waits for you
# to press Enter" (te espera).
out=$(bash -c '
  . "$1/vitals-lib.sh"
  for t in quota_auto_resume_fired quota_auto_resume_disabled quota_auto_resume_stale; do
    printf "%s/%s|" "$(vitals_herdr_state Notification "$t")" "$(vitals_state_internal Notification "$t")"
  done' _ "$vt_root")
vt_assert_eq "A: cuota — fired→working · disabled→idle · stale→waiting, en las dos tablas a la vez" \
  "working/working|idle/idle|blocked/waiting|" "$out"
# Los tipos que a propósito NO tienen fila: herdr recibe `unknown` y el estado
# interno es cadena vacía (conservar). Los de elicitation están aquí porque su
# rojo no tendría salida cuando la respuesta se pospone con Esc; ver la tabla.
out=$(bash -c '
  . "$1/vitals-lib.sh"
  for t in elicitation_dialog elicitation_url_dialog elicitation_response \
           elicitation_complete auth_success auth_storage_failure plugin_notification; do
    printf "%s/%s|" "$(vitals_herdr_state Notification "$t")" "$(vitals_state_internal Notification "$t")"
  done' _ "$vt_root")
vt_assert_eq "A: elicitation, auth y plugin no tienen fila: unknown para herdr, conservar para vitals" \
  "unknown/|unknown/|unknown/|unknown/|unknown/|unknown/|unknown/|" "$out"
vt_rmjail

# ---- B: qué escribe el hook --------------------------------------------------
vt_mkjail
mkdir -p "$VT_JAIL/proj/b"
hook() { # $1=session $2=evento $3=notification_type
  printf '{"hook_event_name":"%s","session_id":"%s","cwd":"%s","notification_type":"%s"}\n' \
    "$2" "$1" "$VT_JAIL/proj/b" "$3" | "$vt_root/vitals-hook.sh"
}
l15() { printf '%s|%s' "$(sed -n 1p "$(vt_state_dir)/$1")" "$(sed -n 5p "$(vt_state_dir)/$1")"; }

hook b1 UserPromptSubmit ""
vt_assert_eq "B1: UserPromptSubmit escribe working con marca" "working|v2" "$(l15 b1)"

hook b2 Notification permission_prompt
vt_assert_eq "B2: permission_prompt escribe waiting con marca" "waiting|v2" "$(l15 b2)"

hook b3 Notification idle_prompt
vt_assert_eq "B3: idle_prompt escribe idle con marca" "idle|v2" "$(l15 b3)"

# Un tipo desconocido conserva el estado anterior Y su sospecha: heredar un
# "waiting" de un archivo viejo no lo vuelve de fiar, y estamparle la marca lo
# blanquearía ante la reconciliación.
vt_state_legacy b4 waiting "$VT_JAIL/proj/b" "$uuid_falso" "$$"
hook b4 Notification tipo_que_no_existe
vt_assert_eq "B4: tipo desconocido sobre archivo viejo conserva estado y sospecha" \
  "waiting|" "$(l15 b4)"

vt_state_v2 b5 working "$VT_JAIL/proj/b" "w9:p0" "$$"
hook b5 Notification tipo_que_no_existe
vt_assert_eq "B5: tipo desconocido sobre archivo con marca conserva las dos cosas" \
  "working|v2" "$(l15 b5)"

# El permiso se aprobó y el comando falló: PostToolUse no llega (solo corre si
# la herramienta sale bien), llega PostToolUseFailure. Sin esto el rojo se
# quedaba puesto hasta la siguiente herramienta que saliera bien.
hook b6 Notification permission_prompt
vt_assert_eq "B6: antes del fallo, waiting" "waiting|v2" "$(l15 b6)"
: >"$VT_JAIL/herdr-calls.log"
hook b6 PostToolUseFailure ""
vt_assert_eq "B6: PostToolUseFailure saca la sesión de waiting" "working|v2" "$(l15 b6)"
vt_assert_contains "B6: ...y a herdr se le reporta working" \
  "pane report-agent w9:p0 --source vitals --agent claude --state working" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"

# Un evento que el hook no conoce (PreToolUse, PermissionRequest…) no escribe
# estado: registrar de más en settings.json no puede inventar un «working».
hook b7 Notification permission_prompt
hook b7 PermissionRequest ""
hook b7 PreToolUse ""
vt_assert_eq "B7: eventos sin fila en la tabla no tocan el estado" "waiting|v2" "$(l15 b7)"

# El turno que muere por un error de API no dispara Stop sino StopFailure. Sin
# escucharlo, la sesión se quedaba en verde «trabajando» hasta el siguiente
# prompt aunque ya no hiciera nada.
hook_falla() { # $1=session $2=tipo de error — el payload que documenta Claude Code
  printf '{"hook_event_name":"StopFailure","session_id":"%s","cwd":"%s","error":"%s","error_details":"429 Too Many Requests","last_assistant_message":"API Error: Rate limit reached"}\n' \
    "$1" "$VT_JAIL/proj/b" "$2" | "$vt_root/vitals-hook.sh"
}
hook b8 UserPromptSubmit ""
vt_assert_eq "B8: antes del error, working" "working|v2" "$(l15 b8)"
: >"$VT_JAIL/herdr-calls.log"
hook_falla b8 rate_limit
vt_assert_eq "B8: StopFailure saca la sesión de working: detenida, con marca" \
  "idle|v2" "$(l15 b8)"
vt_assert_contains "B8: ...y a herdr se le reporta idle" \
  "pane report-agent w9:p0 --source vitals --agent claude --state idle" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_assert_not_contains "B8: ...nunca blocked" "--state blocked" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"

# El tipo de error no cambia el estado: la documentación los enumera pero no
# dice cuáles exigen acción, y un error de API tumba muchas sesiones a la vez.
# Ninguno pone rojo, ni los que suenan a «te toca» (auth, cobro).
out=""
for tipo in rate_limit server_error authentication_failed billing_error \
            max_output_tokens unknown tipo_que_no_existe ""; do
  hook b9 UserPromptSubmit ""
  hook_falla b9 "$tipo"
  out="$out$(sed -n 1p "$(vt_state_dir)/b9")|"
done
vt_assert_eq "B9: StopFailure deja idle sea cual sea el tipo de error" \
  "idle|idle|idle|idle|idle|idle|idle|idle|" "$out"

# Tampoco suena el aviso de macOS, ni con las notificaciones encendidas y sin
# plazo. El control positivo va primero y en la misma jaula: demuestra que con
# este entorno un waiting SÍ llega al doble de osascript, así que el silencio
# de después es del estado y no de la prueba. El `sleep` da tiempo al subshell
# del aviso, que el hook deja en segundo plano.
VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook b10 Notification permission_prompt
sleep 1
vt_assert_contains "B10: control — con este entorno un waiting sí dispara el aviso" \
  "display notification" "$(cat "$VT_JAIL/osascript-calls.log" 2>/dev/null)"
: >"$VT_JAIL/osascript-calls.log"
hook b11 UserPromptSubmit ""
VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook_falla b11 authentication_failed
sleep 1
vt_assert_eq "B11: StopFailure no dispara ningún aviso de macOS" \
  "" "$(cat "$VT_JAIL/osascript-calls.log" 2>/dev/null)"

# Un permiso que quedó abierto no sobrevive al final del turno: igual que con
# Stop, el rojo se va. (El badge no se comprueba aquí: en la jaula no hay
# terminal al que escribirle, así que su marcador se queda para el reintento.)
hook b12 Notification permission_prompt
hook_falla b12 server_error
vt_assert_eq "B12: StopFailure sobre un waiting lo deja detenida" "idle|v2" "$(l15 b12)"

# ---- Espera por límite de uso: los tres desenlaces ---------------------------
herdr_log() { cat "$VT_JAIL/herdr-calls.log" 2>/dev/null; }
osa_log() { cat "$VT_JAIL/osascript-calls.log" 2>/dev/null; }

# El límite tumba el turno (idle) y, al reiniciarse, Claude Code retoma la
# tarea por su cuenta: la sesión vuelve a verde sin que nadie escriba nada.
# Estaba en `idle`, o sea que decía «detenida» justo mientras trabajaba.
hook b13 UserPromptSubmit ""
hook_falla b13 rate_limit
vt_assert_eq "B13: durante la espera, detenida" "idle|v2" "$(l15 b13)"
: >"$VT_JAIL/herdr-calls.log"; : >"$VT_JAIL/osascript-calls.log"
VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook b13 Notification quota_auto_resume_fired
sleep 1
vt_assert_eq "B13: quota_auto_resume_fired la devuelve a working, con marca" \
  "working|v2" "$(l15 b13)"
vt_assert_contains "B13: ...a herdr se le reporta working" \
  "pane report-agent w9:p0 --source vitals --agent claude --state working" "$(herdr_log)"
vt_assert_eq "B13: ...y no suena ningún aviso de macOS" "" "$(osa_log)"
# El verde tiene salida: la continuación es un turno, y acaba como todos.
hook b13 Stop ""
vt_assert_eq "B13: el Stop de la continuación la deja detenida" "idle|v2" "$(l15 b13)"

# La continuación que no llega al modelo, o que agota los reintentos, no tiene
# Stop: lo que llega es `disabled`. Sin fila conservaba el verde de `fired`
# hasta el siguiente prompt.
hook b14 Notification quota_auto_resume_fired
vt_assert_eq "B14: antes, working por la reanudación" "working|v2" "$(l15 b14)"
: >"$VT_JAIL/herdr-calls.log"; : >"$VT_JAIL/osascript-calls.log"
VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook b14 Notification quota_auto_resume_disabled
sleep 1
vt_assert_eq "B14: quota_auto_resume_disabled la deja detenida, con marca" \
  "idle|v2" "$(l15 b14)"
vt_assert_contains "B14: ...a herdr se le reporta idle" \
  "pane report-agent w9:p0 --source vitals --agent claude --state idle" "$(herdr_log)"
vt_assert_not_contains "B14: ...nunca blocked" "--state blocked" "$(herdr_log)"
vt_assert_eq "B14: ...y no suena ningún aviso de macOS" "" "$(osa_log)"

# `stale` sí es esperarte (falta tu Enter): rojo, con aviso. Y sale por las
# dos vías que existen: el Enter, que arranca la continuación como un turno
# (UserPromptSubmit), o lo que esa continuación haga después.
: >"$VT_JAIL/herdr-calls.log"; : >"$VT_JAIL/osascript-calls.log"
VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook b15 Notification quota_auto_resume_stale
sleep 1
vt_assert_eq "B15: quota_auto_resume_stale escribe waiting con marca" "waiting|v2" "$(l15 b15)"
vt_assert_contains "B15: ...a herdr se le reporta blocked" \
  "pane report-agent w9:p0 --source vitals --agent claude --state blocked" "$(herdr_log)"
vt_assert_contains "B15: ...y suena el aviso de macOS" "display notification" "$(osa_log)"
hook b15 UserPromptSubmit ""
vt_assert_eq "B15: el turno de la continuación apaga el rojo" "working|v2" "$(l15 b15)"
for salida in PostToolUse PostToolUseFailure Stop; do
  hook b16 Notification quota_auto_resume_stale
  hook b16 "$salida" ""
  vt_assert_not_contains "B16: tras stale, $salida apaga el rojo" "waiting" "$(l15 b16)"
done

# Un servidor MCP pide un dato. Sin fila en la tabla, estas notificaciones no
# pintan rojo, no suenan y no pisan lo que hubiera — ni un verde ni un permiso
# pendiente de verdad.
: >"$VT_JAIL/herdr-calls.log"; : >"$VT_JAIL/osascript-calls.log"
hook b17 UserPromptSubmit ""
for tipo in elicitation_dialog elicitation_url_dialog elicitation_response elicitation_complete; do
  VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 hook b17 Notification "$tipo"
done
sleep 1
vt_assert_eq "B17: las notificaciones de elicitation conservan el working" \
  "working|v2" "$(l15 b17)"
vt_assert_not_contains "B17: ...a herdr nunca se le reporta blocked" "--state blocked" "$(herdr_log)"
vt_assert_eq "B17: ...y no suena ningún aviso de macOS" "" "$(osa_log)"
hook b18 Notification permission_prompt
hook b18 Notification elicitation_response
vt_assert_eq "B18: elicitation_response no apaga un permiso pendiente" \
  "waiting|v2" "$(l15 b18)"
vt_rmjail

# ---- C: qué escribe la statusline --------------------------------------------
vt_mkjail
mkdir -p "$VT_JAIL/proj/c"
sline() { # $1=session_id
  printf '{"model":{"display_name":"M"},"session_id":"%s","workspace":{"current_dir":"%s"}}\n' \
    "$1" "$VT_JAIL/proj/c" | "$vt_root/vitals.sh" >/dev/null
}
sline c1
vt_assert_eq "C1: el alta crea idle con marca (dato de primera mano)" \
  "idle|v2" "$(printf '%s|%s' "$(sed -n 1p "$(vt_state_dir)/c1")" "$(sed -n 5p "$(vt_state_dir)/c1")")"

# El relleno migra la identidad pero NO opina sobre el estado: la marca
# ausente se queda ausente y el "waiting" viejo sigue siendo sospechoso.
vt_state_legacy c2 waiting "$VT_JAIL/proj/c" "$uuid_falso" "$$"
sline c2
vt_assert_eq "C2: el relleno migra la identidad al pane_id" \
  "w9:p0" "$(sed -n 3p "$(vt_state_dir)/c2")"
vt_assert_eq "C2: ...y conserva estado y sospecha tal cual" \
  "waiting|" "$(printf '%s|%s' "$(sed -n 1p "$(vt_state_dir)/c2")" "$(sed -n 5p "$(vt_state_dir)/c2")")"
vt_rmjail

# ---- D: la reconciliación de estado en el listado ----------------------------
vt_mkjail
cat >"$VT_JAIL/fakes/agent-list.json" <<'JSON'
{"result":{"agents":[
  {"agent":"claude","agent_status":"idle","pane_id":"w9:p1"},
  {"agent":"claude","agent_status":"blocked","pane_id":"w9:p2"},
  {"agent":"claude","agent_status":"idle","pane_id":"w9:p3"},
  {"agent":"claude","agent_status":"working","pane_id":"w9:p6"},
  {"agent":"otro","agent_status":"idle","pane_id":"w9:p8"}
]}}
JSON
printf '{"result":{"panes":[]}}\n' >"$VT_JAIL/fakes/pane-list.json"

for d in d1 d2 d3 d4 d5 d6 d7 d8; do mkdir -p "$VT_JAIL/proj/$d"; done
vt_state_legacy d1 waiting "$VT_JAIL/proj/d1" "w9:p1" "$$"   # herdr lo desmiente
vt_state_legacy d2 waiting "$VT_JAIL/proj/d2" "w9:p2" "$$"   # herdr lo confirma
vt_state_v2     d3 waiting "$VT_JAIL/proj/d3" "w9:p3" "$$"   # con marca: nadie lo pisa
vt_state_legacy d4 waiting "$VT_JAIL/proj/d4" "w9:p4" "$$"   # herdr no sabe de ese pane
vt_state_legacy d5 waiting "$VT_JAIL/proj/d5" "$uuid_falso" "$$"  # sin pane resoluble
vt_state_legacy d6 waiting "$VT_JAIL/proj/d6" "w9:p6" "$$"   # herdr lo ve trabajando
vt_state_legacy d7 idle    "$VT_JAIL/proj/d7" "w9:p1" "$$"   # no grita rojo: no se toca
vt_state_legacy d8 waiting "$VT_JAIL/proj/d8" "w9:p8" "$$"   # el agente ahí no es claude
vt_sidecar d1 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"

porc=$("$vt_root/vitals" --porcelain 2>&1)
dstate() { printf '%s\n' "$porc" | awk -F'\t' -v p="$1" '$2 == p {print $1; exit}'; }

vt_assert_eq "D1: waiting viejo + herdr idle → detenida"            "idle"    "$(dstate d1)"
vt_assert_eq "D2: waiting viejo + herdr blocked → sigue en rojo"    "waiting" "$(dstate d2)"
vt_assert_eq "D3: waiting CON marca + herdr idle → sigue en rojo"   "waiting" "$(dstate d3)"
vt_assert_eq "D4: waiting viejo sin dato de herdr → sigue en rojo"  "waiting" "$(dstate d4)"
vt_assert_eq "D5: waiting viejo sin pane resoluble → sigue en rojo" "waiting" "$(dstate d5)"
vt_assert_eq "D6: waiting viejo + herdr working → trabajando"       "working" "$(dstate d6)"
vt_assert_eq "D7: un idle viejo no se toca"                         "idle"    "$(dstate d7)"
vt_assert_eq "D8: el estado de un agente ajeno no cuenta"           "waiting" "$(dstate d8)"
vt_assert_contains "D: la consulta fue agent list, y una sola vez" "agent list" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_assert_eq "D: agent list se llamó exactamente una vez" "1" \
  "$(grep -c '^agent list$' "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_rmjail

# ---- E: herdr caído → degradación segura (el rojo se queda) ------------------
vt_mkjail
mkdir -p "$VT_JAIL/proj/e1"
vt_state_legacy e1 waiting "$VT_JAIL/proj/e1" "w9:p1" "$$"
vt_sidecar e1 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
# sin fakes/agent-list.json el doble sale con 1, como un herdr caído
porc=$("$vt_root/vitals" --porcelain 2>&1)
vt_assert_eq "E1: sin respuesta de herdr, el waiting viejo sigue en rojo" \
  "waiting" "$(printf '%s\n' "$porc" | awk -F'\t' -v p=e1 '$2 == p {print $1; exit}')"
vt_rmjail

vt_summary "test-estado"
