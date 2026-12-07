#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root y vt_real_home los define harness.sh
# tests/test-hook-gc.sh — la guarda de sonda y la recolección de basura del hook.
#
# Dos defectos que esto vigila:
#
# 1. `vitals ai --live` lanza un `claude -p` que dispara estos mismos hooks: la
#    sonda se registraba como sesión fantasma y, bajo herdr, le reportaba estado
#    y release-agent al panel de quien la lanzó. Con VITALS_PROBE el hook no
#    debe dejar NINGUNA huella: ni estado, ni llamadas a herdr.
#
# 2. El barrido de sesiones muertas costaba ~0.5 s por evento (un `basename` por
#    archivo, un `sed` por sesión). Ahora corre como mucho una vez por
#    VITALS_GC_INTERVAL. Lo que se prueba es que el freno no rompa lo que el
#    barrido garantiza: una muerta se borra con sus caches cuando toca, una viva
#    no se borra nunca, y «no toca» jamás se vuelve «nunca».
#
# Todo corre dentro de la jaula del harness: CLAUDE_CONFIG_DIR, HOME y herdr
# doblados. Ninguna prueba de aquí toca el vitals-state real.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

marker_name=".gc-stamp"

hook() { # $1=session $2=evento  — el resto del entorno lo pone quien llama
  printf '{"hook_event_name":"%s","session_id":"%s","cwd":"%s"}\n' \
    "$2" "$1" "$VT_JAIL/proj" | "$vt_root/vitals-hook.sh"
}

# Un PID que ya no existe: el de un hijo que terminó y ya fue recogido. Que el
# sistema lo reutilice durante los milisegundos que dura una prueba es teórico.
pid_muerto() { ( exit 0 ) & local p=$!; wait "$p" 2>/dev/null; printf '%s' "$p"; }

# Envejece un archivo: `touch -t` con la hora de hace N minutos (date de BSD).
envejecer() { # $1=ruta $2=minutos
  touch -t "$(date -v-"$2"M +%Y%m%d%H%M.%S)" "$1"
}

# Sesión con todos sus caches, para comprobar que se van (o se quedan) juntos.
sesion_completa() { # $1=session_id $2=pid $3=identidad
  vt_state_v2 "$1" idle "$VT_JAIL/proj" "$3" "$2"
  local e
  for e in git audit bg badge tok; do echo x >"$(vt_state_dir)/$1.$e"; done
  vt_sidecar "$1" "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
}

restos() { # $1=session_id — lista lo que queda de esa sesión, en una línea
  local f out=""
  for f in "$(vt_state_dir)/$1" "$(vt_state_dir)/$1".*; do
    [ -e "$f" ] && out="$out ${f##*/}"
  done
  printf '%s' "${out# }"
}

# Foto del directorio de estado: nombres, tamaños, mtimes y contenido.
foto() {
  ( cd "$(vt_state_dir)" 2>/dev/null || { echo "sin directorio"; exit 0; }
    # shellcheck disable=SC2012  # la foto quiere justo lo que da ls: mtime y tamaño
    ls -laT | sed 1d | grep -v ' \.\.$'
    for f in * .[!.]*; do [ -f "$f" ] && cksum "$f"; done )
}

# ---- A: la guarda de sonda ---------------------------------------------------
vt_mkjail
muerto=$(pid_muerto)
sesion_completa a-viva   "$$"      "w9:p1"
sesion_completa a-muerta "$muerto" "w9:p2"
envejecer "$(vt_state_dir)/a-viva" 5
antes=$(foto)
for ev in SessionStart UserPromptSubmit PostToolUse Notification Stop StopFailure SessionEnd; do
  VITALS_PROBE=1 VITALS_GC_INTERVAL=0 hook a-sonda "$ev"
done
# También contra una sesión que SÍ existe: la sonda hereda el entorno del padre
# pero trae su propio session_id; aun si coincidiera, no debe pisar nada.
VITALS_PROBE=1 VITALS_GC_INTERVAL=0 hook a-viva SessionEnd
vt_assert_eq "A1: con VITALS_PROBE no se crea, modifica ni borra nada" "$antes" "$(foto)"
vt_assert_eq "A2: ...ni se registra la sonda como sesión" "" "$(restos a-sonda)"
if [ -e "$VT_JAIL/herdr-calls.log" ]; then
  vt_bad "A3: la sonda no debía hablar con herdr — $(cat "$VT_JAIL/herdr-calls.log")"
else
  vt_ok "A3: la sonda no habla con herdr (ni report-agent ni release-agent)"
fi
# El stdin se consume aunque no se use: un payload mayor que el buffer del pipe
# (64 KiB) mataría al escritor con SIGPIPE si el hook saliera sin leerlo.
head -c 300000 /dev/zero | tr '\0' 'x' | VITALS_PROBE=1 "$vt_root/vitals-hook.sh"
vt_assert_eq "A4: consume el stdin (escritor y hook salen con 0)" "0 0 0" "${PIPESTATUS[*]}"
# Sin directorio de estado: la guarda sale antes del mkdir.
rm -rf "$(vt_state_dir)"
VITALS_PROBE=1 hook a-sonda UserPromptSubmit
vt_assert_eq "A5: ni siquiera crea el directorio de estado" "sin directorio" "$(foto)"
# Control: la variable vacía no es una sonda.
mkdir -p "$(vt_state_dir)"
VITALS_PROBE='' hook a-normal UserPromptSubmit
vt_assert_eq "A6: VITALS_PROBE vacía no activa la guarda" "working" \
  "$(sed -n 1p "$(vt_state_dir)/a-normal" 2>/dev/null)"
vt_rmjail

# ---- B: una sesión muerta se borra con sus caches cuando toca limpieza -------
vt_mkjail
muerto=$(pid_muerto)
sesion_completa b-muerta "$muerto" "w9:p7"
echo x >"$(vt_state_dir)/ai-health"
echo x >"$(vt_state_dir)/ai-refresh.lock"
echo x >"$(vt_state_dir)/herdr.log"
echo x >"$(vt_state_dir)/b-huerfano.git"   # cache sin sesión, de una versión vieja
# Intervalo por default y sin marcador: es la primera vez, así que toca.
( unset VITALS_GC_INTERVAL; hook b-driver PostToolUse )
vt_assert_eq "B1: la muerta se va con todos sus caches" "" "$(restos b-muerta)"
vt_assert_contains "B2: y se suelta su agente en herdr, con SU pane" \
  "pane release-agent w9:p7 --source vitals --agent claude" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_assert_eq "B3: el cache huérfano también se barre" "" "$(restos b-huerfano)"
vt_assert_eq "B4: los archivos globales no se tocan" "ai-health ai-refresh.lock herdr.log" \
  "$(cd "$(vt_state_dir)" && echo ai-health ai-refresh.lock herdr.log* | tr '\n' ' ' | sed 's/ $//')"
if [ -f "$(vt_state_dir)/$marker_name" ]; then vt_ok "B5: el barrido deja su marcador"
else vt_bad "B5: el barrido no dejó $marker_name"; fi
# El marcador no pasa por sesión: `vitals` lista con el mismo filtro.
out=$(bash -c '. "$1/vitals-lib.sh"; vitals_is_session_file "$2" && echo sesion || echo no' \
  _ "$vt_root" "$(vt_state_dir)/$marker_name")
vt_assert_eq "B6: el marcador no se confunde con una sesión" "no" "$out"
vt_rmjail

# ---- C: dentro del intervalo no se barre; pasado el intervalo, sí ------------
vt_mkjail
marker="$(vt_state_dir)/$marker_name"
muerto=$(pid_muerto)
sesion_completa c-muerta "$muerto" "w9:p3"
: >"$marker"                                  # alguien acaba de barrer
VITALS_GC_INTERVAL=60 hook c-driver PostToolUse
vt_assert_eq "C1: dentro del intervalo la muerta sigue ahí, entera" \
  "c-muerta c-muerta.audit c-muerta.badge c-muerta.bg c-muerta.git c-muerta.herdr c-muerta.tok" \
  "$(restos c-muerta)"
envejecer "$marker" 2                         # 120 s > 60 s
viejo=$(stat -f %m "$marker")
VITALS_GC_INTERVAL=60 hook c-driver PostToolUse
vt_assert_eq "C2: pasado el intervalo se barre" "" "$(restos c-muerta)"
nuevo=$(stat -f %m "$marker")
if [ "$nuevo" -gt "$viejo" ]; then vt_ok "C3: y el marcador se renueva"
else vt_bad "C3: el marcador no se renovó ($viejo → $nuevo)"; fi

# El mismo marcador de 2 min: un intervalo mayor todavía no toca.
sesion_completa c-muerta2 "$muerto" "w9:p4"
envejecer "$marker" 2
VITALS_GC_INTERVAL=600 hook c-driver PostToolUse
vt_assert_contains "C4: con intervalo de 600 s, 2 min no bastan" "c-muerta2.git" "$(restos c-muerta2)"
# Valor no numérico → 60: con el marcador de 2 min, toca.
VITALS_GC_INTERVAL=pronto hook c-driver PostToolUse
vt_assert_eq "C5: un intervalo no numérico vale 60 (2 min ya tocan)" "" "$(restos c-muerta2)"
# ...y no «siempre»: con el marcador fresco no barre.
sesion_completa c-muerta3 "$muerto" "w9:p5"
VITALS_GC_INTERVAL=pronto hook c-driver PostToolUse
vt_assert_contains "C6: un intervalo no numérico no es «siempre»" "c-muerta3.git" "$(restos c-muerta3)"
# 0 = siempre, por fresco que esté el marcador.
VITALS_GC_INTERVAL=0 hook c-driver PostToolUse
vt_assert_eq "C7: intervalo 0 barre en cada evento" "" "$(restos c-muerta3)"

# Lo que no puede pasar es que nadie barra nunca: un marcador con fecha futura
# (reloj corregido hacia atrás) no debe congelar la limpieza.
sesion_completa c-muerta4 "$muerto" "w9:p6"
touch -t "$(date -v+2d +%Y%m%d%H%M.%S)" "$marker"
VITALS_GC_INTERVAL=60 hook c-driver PostToolUse
vt_assert_eq "C8: un marcador en el futuro no congela el barrido" "" "$(restos c-muerta4)"

# SessionEnd no espera al intervalo: limpia lo suyo de inmediato.
sesion_completa c-fin "$$" "w9:p8"
: >"$marker"
VITALS_GC_INTERVAL=3600 hook c-fin SessionEnd
vt_assert_eq "C9: SessionEnd limpia lo suyo aunque no toque barrido" "" "$(restos c-fin)"
vt_rmjail

# ---- D: una sesión viva nunca se borra ---------------------------------------
vt_mkjail
marker="$(vt_state_dir)/$marker_name"
sesion_completa d-viva "$$" "w9:p1"
completa="d-viva d-viva.audit d-viva.badge d-viva.bg d-viva.git d-viva.herdr d-viva.tok"
# Vieja a propósito: la vida la define el PID, no el mtime del estado.
envejecer "$(vt_state_dir)/d-viva" 6000       # 100 h > VITALS_STALE_HOURS
VITALS_GC_INTERVAL=0 hook d-driver PostToolUse
vt_assert_eq "D1: viva e inactiva 100 h: intacta con intervalo 0" "$completa" "$(restos d-viva)"
rm -f "$marker"
( unset VITALS_GC_INTERVAL; hook d-driver PostToolUse )
vt_assert_eq "D2: ...intacta en el primer barrido (sin marcador)" "$completa" "$(restos d-viva)"
envejecer "$marker" 10
VITALS_GC_INTERVAL=60 hook d-driver Stop
vt_assert_eq "D3: ...e intacta pasado el intervalo" "$completa" "$(restos d-viva)"
vt_assert_not_contains "D4: a una viva no se le suelta el agente" "release-agent" \
  "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_rmjail

# ---- E: temporales herdr.log.* -----------------------------------------------
vt_mkjail
sd=$(vt_state_dir)
for f in herdr.log herdr.log.Ab12Cd herdr.log.title.Xy34Zw herdr.log.new \
         herdr.log.Rc99nt herdr.log.title.Rc88nt herdr.log.Vj77vj; do
  echo x >"$sd/$f"
done
envejecer "$sd/herdr.log"              6000   # el log de verdad, por viejo que sea
envejecer "$sd/herdr.log.Ab12Cd"       6000   # stderr de una llamada que murió
envejecer "$sd/herdr.log.title.Xy34Zw" 90     # título de una notificación que murió
envejecer "$sd/herdr.log.Vj77vj"       61     # apenas pasada la hora
envejecer "$sd/herdr.log.Rc99nt"       30     # menos de 1 h: puede estar en uso
VITALS_GC_INTERVAL=0 hook e-driver PostToolUse
# LC_ALL=C fija el orden del glob: no debe depender del locale de quien corre.
queda=$(cd "$sd" && LC_ALL=C bash -c 'echo herdr.log*')
vt_assert_eq "E1: se van los temporales de más de 1 h; el log y los recientes se quedan" \
  "herdr.log herdr.log.Rc99nt herdr.log.new herdr.log.title.Rc88nt" "$queda"
# Un herdr.log.new abandonado (el recorte del log murió a medias) también es
# basura pasada la hora; el reciente de arriba se quedó.
envejecer "$sd/herdr.log.new" 6000
VITALS_GC_INTERVAL=0 hook e-driver PostToolUse
if [ -e "$sd/herdr.log.new" ]; then vt_bad "E2: un herdr.log.new de hace 100 h debía irse"
else vt_ok "E2: un herdr.log.new abandonado hace 100 h se va"; fi
if [ -e "$sd/herdr.log" ]; then vt_ok "E3: herdr.log sigue ahí"
else vt_bad "E3: se borró herdr.log"; fi
# Dentro del intervalo tampoco se barren temporales: es parte del mismo barrido.
echo x >"$sd/herdr.log.Zz00zz"; envejecer "$sd/herdr.log.Zz00zz" 6000
: >"$sd/$marker_name"
VITALS_GC_INTERVAL=60 hook e-driver PostToolUse
vt_assert_contains "E4: dentro del intervalo los temporales esperan" "herdr.log.Zz00zz" \
  "$(cd "$sd" && echo herdr.log*)"
vt_rmjail

# ---- F: archivos de estado con líneas vacías o faltantes ---------------------
# El barrido lee las líneas 3 y 4 con `read`. Un `read` con IFS de espacios
# colapsaría campos, y uno encadenado con && se detendría en la primera línea
# que falte: cualquiera de los dos correría el PID de lugar y haría pasar por
# muerta a una sesión viva (o al revés).
vt_mkjail
sd=$(vt_state_dir)
muerto=$(pid_muerto)
printf 'idle\n\n\n%s\nv2\n'           "$$"      >"$sd/f-viva-vacias"     # sin cwd ni identidad
printf '\n\n\n%s\n\n'                 "$$"      >"$sd/f-viva-solo-pid"   # todo vacío menos el PID
printf 'idle\n/x\nw9:p1\n%s'          "$$"      >"$sd/f-viva-sin-salto"  # 4 líneas, sin \n final
printf 'idle\n\n\n%s\nv2\n'           "$muerto" >"$sd/f-muerta-vacias"
printf 'idle\n/x\n\n%s\n'             "$muerto" >"$sd/f-muerta-legacy"   # 4 líneas, identidad vacía
printf 'idle\n/x\nw9:p1\n\nv2\n'                >"$sd/f-sinpid-nueva"    # línea 4 vacía, reciente
printf 'idle\n/x\nw9:p1\n\nv2\n'                >"$sd/f-sinpid-vieja"    # línea 4 vacía, de hace 100 h
printf 'idle\n'                                 >"$sd/f-trunca-nueva"    # solo la línea 1
printf 'idle\n/x\n'                             >"$sd/f-trunca-vieja"
: >"$sd/f-vacio-nuevo"                                                   # cero bytes
# Línea 3 con pane y línea 4 muerta, PERO con la línea 2 vacía: si el read
# colapsara líneas, el pane no saldría bien en el release-agent.
printf 'idle\n\nw9:p42\n%s\nv2\n'     "$muerto" >"$sd/f-muerta-pane"
vt_sidecar f-muerta-pane "$VT_JAIL/herdr.sock" "iTerm.app" "$VT_JAIL/bin/herdr"
envejecer "$sd/f-sinpid-vieja" 6000
envejecer "$sd/f-trunca-vieja" 6000
VITALS_GC_INTERVAL=0 hook f-driver PostToolUse
queda=$(cd "$sd" && LC_ALL=C bash -c 'echo f-[!d]*')
vt_assert_eq "F1: vivas con líneas vacías se quedan; muertas y sin-PID viejas se van" \
  "f-sinpid-nueva f-trunca-nueva f-vacio-nuevo f-viva-sin-salto f-viva-solo-pid f-viva-vacias" \
  "$queda"
vt_assert_contains "F2: la línea 3 se lee bien aunque la 2 venga vacía" \
  "pane release-agent w9:p42 --source vitals" "$(cat "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_assert_eq "F3: y solo se soltó ese agente" "1" \
  "$(grep -c 'release-agent' "$VT_JAIL/herdr-calls.log" 2>/dev/null)"
vt_rmjail

# ---- G: vitals_is_session_file sin basename, misma semántica -----------------
vt_mkjail
out=$(bash -c '
  . "$1/vitals-lib.sh"
  for p in /a/b/abc123 abc123 /a/b.c/abc123 "/a/con espacio/abc 123" \
           /a/b/abc.git /a/b/abc.tok /a/b/ai-health ai-health /a/b/ai-refresh.lock \
           /a/b/herdr.log /a/b/herdr.log.Ab12Cd /a/b/.gc-stamp /a.b/ai-health; do
    if vitals_is_session_file "$p"; then printf 1; else printf 0; fi
  done' _ "$vt_root")
vt_assert_eq "G1: sesión sí; caches, globales, logs y marcador no (el punto del directorio no cuenta)" \
  "1111000000000" "$out"
# Sin procesos: la función no debe lanzar nada, que era todo el costo.
out=$(PATH=/nonexistent /bin/bash -c '
  . "$1/vitals-lib.sh"
  vitals_is_session_file /a/b/abc123 && vitals_is_session_file /a/b/x.git || echo ok' \
  _ "$vt_root" 2>&1)
vt_assert_eq "G2: no depende de ningún ejecutable del PATH" "ok" "$out"
vt_rmjail

vt_summary "test-hook-gc"
