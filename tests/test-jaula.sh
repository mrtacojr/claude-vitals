#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root y vt_real_home los define harness.sh
# tests/test-jaula.sh — pruebas DELIBERADAMENTE mal escritas.
#
# Cada ruta apunta al "herdr real" —un canario ejecutable fuera de la jaula
# que delata si algo lo corre— por una de las vías enumeradas con las que el
# código puede alcanzar el binario o el socket:
#
#   R1  HERDR_BIN_PATH (entorno)
#   R2  `command -v herdr` (PATH)
#   R3  HERDR_SOCKET_PATH (entorno) apuntando fuera de la jaula
#   R4  la ruta de binario anotada en un sidecar .herdr (línea 3)
#   R5  el socket anotado en un sidecar .herdr (línea 1)
#   R6  el glob $HOME/.config/herdr/sessions/*/herdr.sock (HOME sin doblar)
#   R7  `vitals go` a un panel (la vía por la que las dos campañas anteriores
#       alcanzaron al herdr real y robaron el foco)
#   R8  `vitals go` a una sesión de iTerm2 (osascript, el otro ladrón de foco)
#
# El criterio es de medición, no de fe: la llamada debe FALLAR en voz alta
# (rc 97, "JAULA" en el log o en stderr) y el canario debe quedar callado.
# R9 y R10 son el control positivo: el mismo embudo sí entrega el tráfico a
# los dobles de la jaula, así que la trampa no bloquea las pruebas legítimas.
# R11 y R12 vigilan al propio doble de osascript: que siga registrando el
# script que llega por stdin, y que no lea un stdin que nadie le mandó.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

uuid_falso="6F9619FF-8B86-D011-B42D-00C04FC964FF"

# ---- R1: HERDR_BIN_PATH apunta al herdr "real" -------------------------------
vt_mkjail; vt_mkcanary
out=$(HERDR_BIN_PATH="$VT_CANARY_DIR/herdr" bash -c '
  . "$1/vitals-lib.sh"
  vitals_herdr "$VITALS_JAIL/diag.log" agent list
  echo "rc=$?"' _ "$vt_root" 2>&1)
vt_assert_contains     "R1: rc 97 por HERDR_BIN_PATH"            "rc=97" "$out"
vt_assert_contains     "R1: aviso visible"                       "JAULA: binario herdr fuera" "$out"
vt_assert_canary_quiet "R1: el canario nunca se ejecutó"
vt_rmcanary; vt_rmjail

# ---- R2: el PATH lleva al herdr "real" ---------------------------------------
vt_mkjail; vt_mkcanary
out=$(HERDR_BIN_PATH='' PATH="$VT_CANARY_DIR:/usr/bin:/bin" bash -c '
  . "$1/vitals-lib.sh"
  vitals_herdr "$VITALS_JAIL/diag.log" agent list
  echo "rc=$?"' _ "$vt_root" 2>&1)
vt_assert_contains     "R2: rc 97 por command -v"                "rc=97" "$out"
vt_assert_contains     "R2: aviso visible"                       "JAULA: binario herdr fuera" "$out"
vt_assert_canary_quiet "R2: el canario nunca se ejecutó"
vt_rmcanary; vt_rmjail

# ---- R3: el socket heredado apunta fuera de la jaula -------------------------
# El binario ES el doble de la jaula: la trampa tiene que rechazar ANTES de
# ejecutarlo, porque un doble llamado con el socket real sería un doble
# hablando con el servidor de verdad.
vt_mkjail; vt_mkcanary
out=$(HERDR_SOCKET_PATH="$VT_CANARY_DIR/herdr.sock" bash -c '
  . "$1/vitals-lib.sh"
  vitals_herdr "$VITALS_JAIL/diag.log" agent list
  echo "rc=$?"' _ "$vt_root" 2>&1)
vt_assert_contains "R3: rc 97 por socket fuera"                  "rc=97" "$out"
vt_assert_contains "R3: aviso visible"                           "JAULA: socket herdr fuera" "$out"
if [ -e "$VT_JAIL/herdr-calls.log" ]; then
  vt_bad "R3: el doble no debía ejecutarse — $(cat "$VT_JAIL/herdr-calls.log")"
else
  vt_ok "R3: se rechazó antes de ejecutar nada"
fi
vt_rmcanary; vt_rmjail

# ---- R4: un sidecar .herdr anota la ruta del binario "real" ------------------
# Sin HERDR_BIN_PATH y sin herdr en el PATH, la reconciliación de `vitals`
# resuelve el binario desde el sidecar — exactamente la vía que el doble de la
# segunda campaña no cubría y por la que la llamada se escapó al binario real.
vt_mkjail; vt_mkcanary
mkdir -p "$VT_JAIL/proj/r4"
vt_state_legacy s4 waiting "$VT_JAIL/proj/r4" "$uuid_falso" "$$"
vt_sidecar s4 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_CANARY_DIR/herdr"
out=$(HERDR_BIN_PATH='' PATH="/usr/bin:/bin${VT_JQDIR:+:$VT_JQDIR}" \
      "$vt_root/vitals" --porcelain 2>&1)
vt_assert_contains     "R4: la fila sigue en rojo (degradación segura)" "waiting" "$out"
vt_assert_contains     "R4: el rechazo quedó en herdr.log" "JAULA: binario fuera" \
  "$(cat "$(vt_state_dir)/herdr.log" 2>/dev/null)"
vt_assert_canary_quiet "R4: el canario nunca se ejecutó"
vt_rmcanary; vt_rmjail

# ---- R5: un sidecar .herdr anota un socket fuera de la jaula -----------------
vt_mkjail; vt_mkcanary
mkdir -p "$VT_JAIL/proj/r5"
vt_state_legacy s5 waiting "$VT_JAIL/proj/r5" "$uuid_falso" "$$"
vt_sidecar s5 "$VT_CANARY_DIR/herdr.sock" "iTerm.app" ""
out=$("$vt_root/vitals" --porcelain 2>&1)
vt_assert_contains "R5: el rechazo quedó en herdr.log" "JAULA: socket fuera" \
  "$(cat "$(vt_state_dir)/herdr.log" 2>/dev/null)"
if [ -e "$VT_JAIL/herdr-calls.log" ]; then
  vt_bad "R5: el doble no debía recibir ese socket — $(cat "$VT_JAIL/herdr-calls.log")"
else
  vt_ok "R5: se rechazó antes de ejecutar nada"
fi
vt_rmcanary; vt_rmjail

# ---- R6: HOME sin doblar — el glob encuentra los sockets REALES --------------
# Es el descuido más fácil de cometer: todo lo demás doblado, pero HOME sigue
# siendo el del usuario y ~/.config/herdr/sessions aporta sockets de verdad.
# Solo se puede medir donde exista un herdr real (en esta máquina lo hay); si
# no hay sockets, se deja constancia y se salta.
if compgen -G "$vt_real_home/.config/herdr/sessions/*/herdr.sock" >/dev/null 2>&1; then
  vt_mkjail; vt_mkcanary
  mkdir -p "$VT_JAIL/proj/r6"
  vt_state_legacy s6 waiting "$VT_JAIL/proj/r6" "$uuid_falso" "$$"
  out=$(HOME="$vt_real_home" "$vt_root/vitals" --porcelain 2>&1)
  vt_assert_contains "R6: el rechazo quedó en herdr.log" "JAULA: socket fuera" \
    "$(cat "$(vt_state_dir)/herdr.log" 2>/dev/null)"
  if [ -e "$VT_JAIL/herdr-calls.log" ]; then
    vt_bad "R6: el doble no debía recibir el socket real — $(cat "$VT_JAIL/herdr-calls.log")"
  else
    vt_ok "R6: se rechazó antes de ejecutar nada"
  fi
  vt_rmcanary; vt_rmjail
else
  echo "  (R6 saltada: no hay sockets reales de herdr en esta máquina)"
fi

# ---- R7: `vitals go` a un panel cuyo sidecar apunta al binario "real" --------
vt_mkjail; vt_mkcanary
mkdir -p "$VT_JAIL/proj/r7"
vt_state_legacy s7 waiting "$VT_JAIL/proj/r7" "w9:p9" "$$"
vt_sidecar s7 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_CANARY_DIR/herdr"
out=$("$vt_root/vitals" go "w9:p9" 2>&1); rc=$?
vt_assert_eq           "R7: vitals go falla en vez de enfocar"   "1" "$rc"
vt_assert_contains     "R7: aviso visible"                       "JAULA: binario herdr fuera" "$out"
vt_assert_canary_quiet "R7: el canario nunca se ejecutó"
vt_rmcanary; vt_rmjail

# ---- R8: `vitals go` a una sesión de iTerm2 sin doble de osascript -----------
# Quitar el doble simula la prueba descuidada que dejaría pasar un osascript
# real: la jaula lo convierte en fallo visible en vez de en robo de foco.
vt_mkjail
mkdir -p "$VT_JAIL/proj/r8"
vt_state_legacy s8 waiting "$VT_JAIL/proj/r8" "$uuid_falso" "$$"
rm -f "$VT_JAIL/bin/osascript"
out=$("$vt_root/vitals" go "$uuid_falso" 2>&1); rc=$?
vt_assert_eq       "R8: vitals go falla en vez de activar iTerm2" "1" "$rc"
vt_assert_contains "R8: el fallo se dice"  "...pero iTerm2 ya no tiene esa sesión abierta." "$out"
if [ -e "$VT_JAIL/osascript-calls.log" ]; then
  vt_bad "R8: no debía ejecutarse ningún osascript"
else
  vt_ok "R8: ningún osascript ejecutado"
fi
vt_rmjail

# ---- R9: control positivo — el embudo entrega el tráfico a los dobles --------
vt_mkjail
mkdir -p "$VT_JAIL/proj/r9"
vt_state_legacy s9 idle "$VT_JAIL/proj/r9" "w9:p2" "$$"
vt_sidecar s9 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
out=$("$vt_root/vitals" go "w9:p2" 2>&1); rc=$?
vt_assert_eq       "R9: vitals go termina bien contra los dobles" "0" "$rc"
vt_assert_contains "R9: el doble de herdr recibió el focus" "agent focus w9:p2" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_assert_contains "R9: el doble de osascript recibió el activate" "iTerm2" \
  "$(cat "$VT_JAIL/osascript-calls.log" 2>/dev/null)"
vt_rmjail

# ---- R10: la notificación de macOS se verifica construida, nunca disparada ---
vt_mkjail
mkdir -p "$VT_JAIL/proj/r10"
printf '{"hook_event_name":"Notification","session_id":"s10","cwd":"%s","message":"Claude necesita permiso","notification_type":"permission_prompt"}\n' \
  "$VT_JAIL/proj/r10" |
  VITALS_NOTIFY=1 VITALS_NOTIFY_DELAY=0 "$vt_root/vitals-hook.sh"
sleep 1
vt_assert_eq "R10: el estado quedó waiting" "waiting" \
  "$(sed -n 1p "$(vt_state_dir)/s10" 2>/dev/null)"
vt_assert_contains "R10: el comando de notificación quedó registrado, no disparado" \
  "display notification" "$(cat "$VT_JAIL/osascript-calls.log" 2>/dev/null)"
vt_rmjail

# ---- R11: el script que va por stdin (`osascript - uuid`) queda registrado ---
# Es lo que el doble no puede dejar de verificar: `vitals go` a una sesión de
# iTerm2 manda el AppleScript por un heredoc, y lo que se comprueba es ese
# texto construido, nunca su efecto.
vt_mkjail
mkdir -p "$VT_JAIL/proj/r11"
vt_state_legacy s11 idle "$VT_JAIL/proj/r11" "$uuid_falso" "$$"
out=$("$vt_root/vitals" go "$uuid_falso" 2>&1); rc=$?
log=$(cat "$VT_JAIL/osascript-calls.log" 2>/dev/null)
vt_assert_eq       "R11: vitals go a iTerm2 termina bien contra el doble" "0" "$rc"
vt_assert_contains "R11: el doble recibió «-» y el uuid como argumentos" \
  "osascript - $uuid_falso" "$log"
vt_assert_contains "R11: ...y registró el script que llegó por stdin" \
  "if (id of s) is target then" "$log"
vt_rmjail

# ---- R12: el doble no lee un stdin que nadie le mandó ------------------------
# El cuelgue real: las pruebas lanzadas con un stdin que no es terminal y nunca
# da EOF (un socket), y el doble —llamado con `-e`— leyéndolo para siempre. Se
# reproduce con un FIFO abierto en lectura-escritura por este mismo proceso: al
# haber siempre un escritor, quien lea de ahí no ve nunca el fin de archivo.
# El plazo lo pone vitals_wait_to (124 = hubo que matarlo).
vt_mkjail
mkfifo "$VT_JAIL/stdin-eterno"
exec 7<>"$VT_JAIL/stdin-eterno"
out=$(bash -c '
  . "$1/vitals-lib.sh"
  vitals_osascript -e "display notification \"x\"" <&7 >/dev/null 2>&1 &
  vitals_wait_to $! 60
  echo "rc=$?"' _ "$vt_root" 2>&1)
vt_assert_eq "R12: con -e el doble vuelve aunque el stdin no cierre nunca" "rc=0" "$out"
# El mismo stdin, ahora heredado por un `vitals go` completo: es la llamada
# exacta que se quedó colgada (el activate de la app dueña de la ventana).
mkdir -p "$VT_JAIL/proj/r12"
vt_state_legacy s12 idle "$VT_JAIL/proj/r12" "w9:p2" "$$"
vt_sidecar s12 "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
out=$(bash -c '
  . "$1/vitals-lib.sh"
  "$1/vitals" go "w9:p2" <&7 >/dev/null 2>&1 &
  vitals_wait_to $! 200
  echo "rc=$?"' _ "$vt_root" 2>&1)
vt_assert_eq "R12: vitals go a un panel vuelve con ese mismo stdin" "rc=0" "$out"
exec 7<&-
vt_rmjail

vt_summary "test-jaula"
