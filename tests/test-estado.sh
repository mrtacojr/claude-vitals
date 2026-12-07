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
