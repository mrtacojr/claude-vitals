# shellcheck shell=bash
# vitals-lib.sh — funciones compartidas entre vitals.sh (statusline),
# vitals-hook.sh y vitals (CLI). Se carga con `source`; no ejecutar directamente.

# ===========================================================================
# tri-audit
# ===========================================================================

# Badge de tri-audit (metodología de contrapeso 3-IA).
# Lee la tabla de fases de <proyecto>/.audit/estado.md — la fuente de verdad que
# la propia skill mantiene con tokens exactos (completada/PASS/REWORK/STOP).
# Imprime una de: "STOP F<n>" | "F<n> gate" | "F<n>↺" | "F<n>" | "OK" | nada.
vitals_audit_badge() { # $1 = directorio del proyecto
  local f="$1/.audit/estado.md"
  [ -f "$f" ] || return 0
  awk -F'|' '
    /^\| *[0-9]+ *\|/ {
      gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $4); gsub(/^ +| +$/, "", $5)
      total++
      if ($5 ~ /STOP/) stop = 1
      if ($5 ~ /REWORK/) rw = 1
      # misma regla de auto-detección de la skill: pendiente si Estado no es
      # "completada" o Veredicto no es PASS
      if (first == "" && !($4 ~ /^completada/ && $5 ~ /PASS/)) first = $2
    }
    END {
      if (total == 0) exit
      if (stop)          { print "STOP F" first; exit }
      if (first == "")   { print "OK"; exit }
      out = "F" first
      if (rw) out = out "↺"
      if (first == 7) out = out " gate"   # el ciclo se pausa antes del deploy
      print out
    }' "$f"
}

# ===========================================================================
# Formato
# ===========================================================================

# Antigüedad legible. A partir de 48 h se pasa a días: "388h23m" obliga a
# dividir de cabeza, y a esa escala los minutos ya no dicen nada.
# Vive aquí porque llegó a haber tres copias idénticas (vitals, vitals.sh y
# menubar/vitals.5s.sh) con un comentario que pedía cambiarlas a la vez: eso
# aguanta hasta el primer cambio que se olvide de una.
vitals_fmt_age() { # segundos -> "45s" / "12m" / "1h05m" / "16d04h"
  local s=$1
  if [ "$s" -lt 60 ]; then printf '%ds' "$s"
  elif [ "$s" -lt 3600 ]; then printf '%dm' "$((s / 60))"
  elif [ "$s" -lt 172800 ]; then printf '%dh%02dm' "$((s / 3600))" "$(((s % 3600) / 60))"
  else printf '%dd%02dh' "$((s / 86400))" "$(((s % 86400) / 3600))"
  fi
}

# ===========================================================================
# Modo herdr
# ===========================================================================
# Dentro de un panel de herdr, TERM_PROGRAM y LC_TERMINAL siguen diciendo
# "iTerm2" porque el panel los hereda del cliente herdr, pero quien interpreta
# lo que escribimos al terminal es el emulador de herdr, no iTerm2. Y la ventana
# dejó de ser de la sesión: decenas de paneles comparten una sola. Por eso bajo
# herdr se apagan todas las señales de ventana, y la identidad de la sesión deja
# de ser el UUID de iTerm2 —idéntico en todos los paneles, porque lo hereda del
# cliente— para pasar a ser el pane_id, que sí distingue un panel de otro.
vitals_in_herdr() { [ "${HERDR_ENV:-}" = 1 ]; }

# La única pregunta válida antes de emitir una secuencia propietaria de iTerm2
# no es "qué dice TERM_PROGRAM" sino "quién va a leer esto".
vitals_is_iterm2() {
  vitals_in_herdr && return 1
  [ "${TERM_PROGRAM:-}" = iTerm.app ]
}

# Nombre AppleScript de la app dueña de la ventana donde vive herdr.
# TERM_PROGRAM miente sobre quién lee las secuencias de escape dentro del panel,
# pero acierta sobre de quién es la ventana: es justo lo que el panel hereda del
# cliente herdr. Devuelve 1 si no reconoce la app, para que el llamador no
# invente un `tell application` que no existe.
vitals_term_app() { # $1 = valor de TERM_PROGRAM
  case "$1" in
    iTerm.app)      printf 'iTerm2' ;;
    Apple_Terminal) printf 'Terminal' ;;
    ghostty)        printf 'Ghostty' ;;
    WezTerm)        printf 'WezTerm' ;;
    Alacritty)      printf 'Alacritty' ;;
    kitty)          printf 'kitty' ;;
    *)              return 1 ;;
  esac
}

# ===========================================================================
# Señales visuales de la ventana
# ===========================================================================
# Todo va a /dev/tty, nunca a stdout: la statusline manda su texto por stdout y
# el hook no debe ensuciar la salida. Si no hay tty controlador, no pasa nada.

# Dispositivo tty de la ventana donde vive esta sesión.
# NO se puede usar /dev/tty: los subprocesos que lanza Claude Code —statusline y
# hooks— corren sin terminal controlador, así que /dev/tty falla con "device not
# configured" y las secuencias no llegan a ninguna parte. El terminal real se
# resuelve por el PID del proceso claude, que sí lo tiene.
vitals_session_tty() { # $1 = pid de claude (por defecto, el de esta sesión)
  local pid="${1:-$(vitals_claude_pid)}" t
  [ -n "$pid" ] || return 1
  t=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
  case "$t" in
    "" | "??" | "-") return 1 ;;
    /dev/*)          printf '%s' "$t" ;;
    *)               printf '/dev/%s' "$t" ;;
  esac
}

# Devuelve el estado real de la escritura: si el terminal no es escribible, esto
# falla y el llamador no debe dar la señal por aplicada. Un marcador optimista
# haría que el sistema creyera pintada una ventana que quedó gris.
vitals_tty() { # $1 = formato de printf, resto = argumentos
  if [ -z "${_vitals_tty_dev:-}" ]; then
    _vitals_tty_dev=$(vitals_session_tty) || _vitals_tty_dev=/dev/tty
  fi
  # shellcheck disable=SC2059  # el formato ES $1 a propósito: todos los
  # llamadores de abajo lo pasan como literal, nunca con datos interpolados.
  printf "$@" >"$_vitals_tty_dev" 2>/dev/null
}

# Fondo de la ventana completa: la señal con más superficie visible cuando
# tienes decenas de ventanas y las miras desde Mission Control.
# En iTerm2 se usa la secuencia propietaria; en el resto, OSC 11/111, que es
# el estándar que entienden kitty, WezTerm, Ghostty y xterm.
vitals_bg_set() { # $1 = color hex sin '#'
  # Bajo herdr no hay ventana de esta sesión que pintar: se devuelve fallo, no
  # un éxito falso, para que nadie apunte "ya está pintada".
  vitals_in_herdr && return 1
  if vitals_is_iterm2; then vitals_tty '\033]1337;SetColors=bg=%s\a' "$1"
  else                      vitals_tty '\033]11;#%s\a' "$1"
  fi
}

vitals_bg_reset() {
  # Se emiten las dos: 'SetColors=bg=default' es la de iTerm2 y OSC 111 la
  # estándar. No basta con la primera —hay builds de iTerm2 que aceptan la
  # secuencia sin honrar el valor 'default', y entonces la escritura "tiene
  # éxito" pero la ventana se queda pintada—, así que se manda también la
  # estándar. Restaurar con un hex fijo no es opción: el perfil puede tener
  # colores distintos para modo claro y oscuro.
  vitals_in_herdr && return 1
  if vitals_is_iterm2; then vitals_tty '\033]1337;SetColors=bg=default\a\033]111\a'
  else                      vitals_tty '\033]111\a'
  fi
}

# Sincroniza el fondo de la ventana con el estado de la sesión.
# El marcador guarda el color aplicado, no un simple "pintada sí/no": así se
# compara contra el que toca y solo se escribe al terminal cuando cambian de
# verdad. Sin eso habría una escritura por refresco de statusline y otra por
# cada PostToolUse.
# Un color vacío o "-" significa "no pintar ese estado", para poder desactivar
# estados sueltos desde vitals.conf.
vitals_bg_sync() { # $1 = estado  $2 = ruta del marcador
  local st="$1" marker="$2" want have
  # Bajo herdr no hay ventana por sesión: nada que sincronizar. Se borra el
  # marcador que pudiera haber dejado una versión anterior para que no quede
  # afirmando un color aplicado que ya nadie mantiene.
  if vitals_in_herdr; then rm -f "$marker"; return 0; fi
  case "$st" in
    waiting) want="${VITALS_BG_WAITING-}" ;;
    working) want="${VITALS_BG_WORKING-}" ;;
    *)       want="${VITALS_BG_IDLE-}" ;;
  esac
  [ "$want" = "-" ] && want=""
  have=""
  [ -f "$marker" ] && read -r have <"$marker"
  [ "$want" = "$have" ] && return 0
  if [ -z "$want" ]; then
    vitals_bg_reset || return 1
    rm -f "$marker"
  else
    vitals_bg_set "$want" || return 1
    printf '%s\n' "$want" >"$marker"
  fi
}

# Badge de iTerm2: texto translúcido grande en la esquina superior derecha.
# Se auto-escala hasta el 50% del ancho y 20% del alto de la sesión, así que
# textos cortos se ven enormes; por eso el formato es "ESTADO\nproyecto".
vitals_badge_set() { # $1 = texto (puede llevar saltos de línea)
  vitals_is_iterm2 || return 1
  vitals_tty '\033]1337;SetBadgeFormat=%s\a' "$(printf '%s' "$1" | base64 | tr -d '\n')"
}

vitals_badge_clear() {
  vitals_is_iterm2 || return 1
  vitals_tty '\033]1337;SetBadgeFormat=\a'
}

# Rebote del ícono de iTerm2 en el Dock: se ve desde cualquier Space sin abrir
# Mission Control. once = un rebote · yes = hasta que actives iTerm2 ·
# fireworks = animación sobre la sesión.
vitals_attention() { # $1 = once|yes|fireworks
  vitals_is_iterm2 || return 1
  vitals_tty '\033]1337;RequestAttention=%s\a' "$1"
}

# ===========================================================================
# Jaula de pruebas (VITALS_JAIL)
# ===========================================================================
# Probar `vitals go` ya interrumpió dos veces al usuario: una prueba alcanzó el
# herdr REAL y le robó el foco del panel donde estaba trabajando. Las dos veces
# estaba prohibido por escrito, así que el dato es que la prohibición no
# protege: el código tiene VARIAS vías para llegar al binario y al socket
# (HERDR_BIN_PATH, `command -v herdr`, la ruta anotada en los sidecars .herdr,
# los sockets de los sidecars, el HERDR_SOCKET_PATH heredado y el glob de
# ~/.config/herdr/sessions), y un doble que tapa una deja las otras abiertas.
#
# La jaula es estructural, no disciplinaria: TODA ejecución de herdr pasa por
# vitals_herdr_to —es el único exec del binario en el repo, a propósito— y ahí,
# con VITALS_JAIL definida, se valida DESPUÉS de resolver: venga de donde venga
# el binario, si no vive dentro de la jaula la llamada falla en voz alta con
# rc 97 (un código propio: ni los 0/1 de herdr ni el 124 del timeout) en vez de
# ejecutarse. Lo mismo para el socket. Así un descuido futuro —una prueba que
# apunte al herdr real por cualquiera de las vías— falla visiblemente en vez de
# enfocar un panel donde hay una persona trabajando.
#
# En producción VITALS_JAIL no está definida y esto cuesta una comparación.
# El otro efecto que sale del proceso es osascript (notificaciones, activar
# apps: también roba foco), y pasa por la misma jaula: vitals_osascript.

# ¿$1 vive dentro de la jaula? Se normaliza la barra final para que
# VITALS_JAIL=/x/ y /x se comporten igual.
vitals_jailed() { # $1 = ruta a validar
  case "$1" in "${VITALS_JAIL%/}"/*) return 0 ;; *) return 1 ;; esac
}

# osascript no se invoca a pelo en ningún punto del repo: bajo jaula solo se
# ejecuta el doble $VITALS_JAIL/bin/osascript, y si la prueba no lo puso, la
# llamada falla en voz alta en vez de tocarle el escritorio al usuario.
vitals_osascript() {
  if [ -n "${VITALS_JAIL:-}" ]; then
    if [ -x "${VITALS_JAIL%/}/bin/osascript" ]; then
      "${VITALS_JAIL%/}/bin/osascript" "$@"
      return $?
    fi
    printf 'claude-vitals: JAULA: sin %s/bin/osascript; no se toca el escritorio\n' \
      "${VITALS_JAIL%/}" >&2
    return 97
  fi
  osascript "$@"
}

# ===========================================================================
# Reporte a herdr
# ===========================================================================
# herdr deduce en qué estado está un panel leyendo el título de su terminal.
# vitals no lo deduce: se lo dice Claude Code. Reportarlo por la puerta oficial
# es lo que hace que `herdr agent list` deje de contradecir a la realidad.

# Diagnóstico acotado de los fallos de herdr. Un `2>/dev/null` ciego escondería
# justo la clase de fallo que este repo ya se cansó de esconder, y un archivo
# que crece sin freno es otra manera de romperle la máquina al usuario: se
# recorta solo.
vitals_herdr_log() { # $1 = archivo  $2... = qué pasó
  local f="$1" n; shift
  printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$*" >>"$f" 2>/dev/null || return 0
  n=$(wc -l <"$f" 2>/dev/null) || return 0
  [ "${n:-0}" -le 40 ] && return 0
  tail -n 20 "$f" >"$f.new" 2>/dev/null && mv -f "$f.new" "$f" 2>/dev/null
  return 0
}

# Espera acotada a un proceso hijo: devuelve su código de salida tal cual, o
# 124 —el mismo número que usa `timeout` de GNU— si hubo que matarlo por agotar
# el plazo. En este macOS no hay `timeout` ni `gtimeout` (se midió: `command -v`
# no devuelve nada para ninguno de los dos), así que el plazo se implementa aquí.
# Sondear en vez de usar el watchdog `( sleep N && kill ) &` de `run_to` en la
# CLI es deliberado: matar a ese subshell NO mata a su `sleep`, y aquí la
# llamada ocurre hasta una vez por segundo por sesión, así que cada llamada
# rápida —el caso normal, medido en ~8 ms— dejaría un proceso colgando detrás.
# La señal va al GRUPO solo si el hijo es líder de su propio grupo (lo es cuando
# quien llama abrió un subshell con `set -m`): así muere también lo que el
# binario haya lanzado por su cuenta, y nunca se le señala un grupo ajeno.
vitals_wait_to() { # $1 = pid  $2 = plazo en vigésimos de segundo
  local pid="$1" left="$2" step=0.01 pgid
  while [ "$left" -gt 0 ]; do
    kill -0 "$pid" 2>/dev/null || { wait "$pid" 2>/dev/null; return $?; }
    # El primer sondeo es corto porque una llamada sana vuelve en ~8 ms: así el
    # caso normal cuesta ~10 ms y no los ~58 que cuesta un `sleep 0.05` real.
    sleep "$step"
    step=0.05
    left=$((left - 1))
  done
  pgid=$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')
  if [ -n "$pgid" ] && [ "$pgid" = "$pid" ]; then
    kill -TERM -"$pid" 2>/dev/null; sleep 0.2; kill -KILL -"$pid" 2>/dev/null
  else
    kill -TERM "$pid" 2>/dev/null;  sleep 0.2; kill -KILL "$pid" 2>/dev/null
  fi
  wait "$pid" 2>/dev/null
  return 124
}

# Ejecuta un subcomando de herdr y devuelve su código de salida tal cual, que
# es fiable: se midió que un target inexistente sale con 1 y un servidor caído
# también, no con 0. El binario se busca primero por la ruta que herdr inyecta
# en el panel, porque no está en el PATH de todos los contextos.
#
# La llamada va acotada en el tiempo. Un herdr que NO responde es peor que uno
# caído: sin plazo propio, esta función no volvía nunca por su cuenta, y el
# único límite vivía fuera de este repo (el `timeout` de los hooks en
# settings.json, que el usuario puede cambiar o borrar). Cuando ese límite
# externo mataba al proceso, el binario herdr quedaba huérfano y el fallo no
# llegaba a herdr.log: desaparecía sin dejar rastro, justo lo que este repo
# se cansó de esconder. Con plazo propio (2 s por default, muy por encima de
# los ~8 ms que tarda una llamada real) el rastro se escribe siempre, y se
# escribe antes de que ningún límite externo alcance a intervenir.
#
# El stderr del binario ya no se captura con `$( )`: si el proceso colgado
# —o algo que él haya lanzado— se queda con el extremo de escritura del pipe,
# la sustitución de comandos no vuelve aunque matemos al hijo. Va a un archivo
# junto al log, que se lee y se borra en todos los caminos.
vitals_herdr() { # $1 = archivo de diagnóstico, resto = argumentos de herdr
  local diag="$1"; shift
  vitals_herdr_to "$diag" /dev/null "$@"
}

# Igual que vitals_herdr, pero conserva la salida del binario en un archivo del
# llamador en vez de tirarla. Existe porque hay subcomandos de consulta —`pane
# get`, `pane list`, `pane process-info`— cuya respuesta JSON es justo lo que se
# necesita, y no se puede leer con `$( )`: si el proceso colgado se queda con el
# extremo de escritura del pipe, la sustitución de comandos no vuelve aunque
# matemos al hijo. Por eso va a un archivo, igual que ya iba el stderr.
# El llamador crea y borra ese archivo, y valida lo que quedó dentro: si hubo
# timeout, lo escrito puede estar a medias.
vitals_herdr_to() { # $1 = diagnóstico  $2 = archivo de salida  resto = argumentos
  local diag="$1" out="$2" bin errf secs rc; shift 2
  bin="${HERDR_BIN_PATH:-}"
  [ -x "$bin" ] || bin=$(command -v herdr 2>/dev/null)
  if [ -z "$bin" ]; then
    vitals_herdr_log "$diag" "sin binario herdr para: $*"
    return 1
  fi
  # La jaula valida el RESULTADO de la resolución, no una de sus fuentes: da
  # igual si el binario llegó por HERDR_BIN_PATH, por el PATH, por un sidecar
  # o por una fila reconciliada — si no vive dentro de VITALS_JAIL, no se
  # ejecuta. El socket igual: uno heredado, anotado o descubierto que apunte
  # fuera de la jaula haría que hasta un doble inocente hablara con el
  # servidor real. Ver el bloque "Jaula de pruebas" arriba.
  if [ -n "${VITALS_JAIL:-}" ]; then
    if ! vitals_jailed "$bin"; then
      vitals_herdr_log "$diag" "JAULA: binario fuera de VITALS_JAIL: $bin (herdr $*)"
      printf 'claude-vitals: JAULA: binario herdr fuera de VITALS_JAIL: %s\n' "$bin" >&2
      return 97
    fi
    if [ -n "${HERDR_SOCKET_PATH:-}" ] && ! vitals_jailed "$HERDR_SOCKET_PATH"; then
      vitals_herdr_log "$diag" "JAULA: socket fuera de VITALS_JAIL: $HERDR_SOCKET_PATH (herdr $*)"
      printf 'claude-vitals: JAULA: socket herdr fuera de VITALS_JAIL: %s\n' "$HERDR_SOCKET_PATH" >&2
      return 97
    fi
  fi
  secs="${VITALS_HERDR_TIMEOUT_S:-2}"
  # `0*` rechaza también "010": en aritmética de shell eso es octal (8), no 10.
  case "$secs" in ''|*[!0-9]*|0*) secs=2 ;; esac
  # El stderr del binario va a un archivo propio de ESTA llamada. `$$` no sirve
  # para nombrarlo: dos subshells del mismo proceso comparten `$$` (medido), y
  # se pisarían el diagnóstico entre ellos. Si no se puede crear, la llamada
  # sigue sin stderr: quedarse sin diagnóstico es malo, no reportar es peor.
  errf=$(mktemp "$diag.XXXXXX" 2>/dev/null) || errf=/dev/null
  # `set -m` le da al hijo su propio grupo de proceso, y vive solo dentro de
  # este subshell: el shell que hizo `source` de esta librería no se entera.
  # El `2>&1` del subshell es lo que silencia los avisos de job control.
  ( set -m; "$bin" "$@" >"$out" 2>"$errf" & vitals_wait_to $! $((secs * 20)) ) >/dev/null 2>&1
  rc=$?
  if [ "$rc" -eq 124 ]; then
    vitals_herdr_log "$diag" "timeout ${secs}s herdr $*"
  elif [ "$rc" -ne 0 ]; then
    vitals_herdr_log "$diag" "rc=$rc herdr $* :: $(head -n 1 "$errf" 2>/dev/null)"
  fi
  [ "$errf" = /dev/null ] || rm -f "$errf"
  return "$rc"
}

# Publica en el sidebar de herdr los tres datos que solo vitals conoce.
#
# Vive aquí, y no en la statusline donde nació, porque la statusline NO basta
# como vehículo: solo corre cuando Claude Code redibuja el panel, y en un
# multiplexor los paneles de fondo no se redibujan. Medido con 14 sesiones
# vivas: publicaba 1. Justo las que no tienes delante —las únicas cuyo contexto
# y costo necesitas mirar de un vistazo— eran las que nunca aparecían. Ahora el
# hook republica desde el cache, y los hooks se disparan pase lo que pase con
# el dibujado.
vitals_herdr_metadata() { # $1 = log  $2 = pane  $3 = ctx  $4 = cost  $5 = ia
  local ttl="${VITALS_HERDR_METADATA_TTL_MS:-5000}"
  # `0*` rechazaría un "0" legítimo, así que aquí solo se filtra lo no numérico.
  case "$ttl" in '' | *[!0-9]*) ttl=5000 ;; esac
  # ttl=0 significa «sin caducidad»: el dato vive mientras viva el panel. Es
  # seguro porque herdr borra de su lista los paneles cerrados, así que no deja
  # fantasmas; lo que evita es que una sesión quieta se borre del sidebar a los
  # pocos segundos de dejar de escribir en ella.
  if [ "$ttl" = 0 ]; then
    vitals_herdr "$1" pane report-metadata "$2" --source vitals \
      --token "ctx=$3" --token "cost=$4" --token "ia=$5"
  else
    vitals_herdr "$1" pane report-metadata "$2" --source vitals --ttl-ms "$ttl" \
      --token "ctx=$3" --token "cost=$4" --token "ia=$5"
  fi
}

# Cache de los últimos tokens calculados por la statusline, para que el hook
# pueda republicarlos sin recalcular nada: el payload del hook no trae ni el
# contexto ni el costo, esos solo llegan por el stdin de la statusline.
vitals_tok_write() { # $1 = ruta  $2 = ctx  $3 = cost  $4 = ia
  printf '%s\n%s\n%s\n' "$2" "$3" "$4" >"$1" 2>/dev/null
}

vitals_tok_read() { # $1 = ruta — imprime los tres valores separados por 0x1F
  local c1 c2 c3
  [ -f "$1" ] || return 1
  { read -r c1 && read -r c2 && read -r c3; } <"$1" || return 1
  printf '%s\037%s\037%s' "$c1" "$c2" "$c3"
}

# Traducción de lo que sabe vitals a los estados que acepta herdr.
# `done` no aparece a propósito: `report-agent --state` no lo acepta, lo deriva
# herdr por su cuenta. Y `unknown` no es pereza, es lo único honesto para una
# notificación cuyo tipo no reconocemos: mejor que inventar un bloqueo que no
# existe o esconder uno que sí.
#
# El tipo NO se adivina leyendo el texto del mensaje: Claude Code manda el campo
# notification_type en el payload del hook, ya estructurado. Ahí estaba el
# defecto que declaraba bloqueadas a once sesiones cuando lo único que había
# pasado es que llevaban sesenta segundos sin que nadie las mirara: eso es
# idle_prompt, no permission_prompt.
#
# PostToolUseFailure cuenta igual que PostToolUse. La documentación de hooks es
# explícita: PostToolUse corre "after a tool call succeeds" y PostToolUseFailure
# "when a tool that started executing fails"; son excluyentes. Sin el segundo,
# un comando aprobado que termina en error no producía ningún evento, y la
# sesión seguía en rojo "te espera" hasta la siguiente herramienta que saliera
# bien o hasta el Stop. Una herramienta que llegó a ejecutarse —bien o mal—
# prueba lo mismo: el permiso ya se contestó y Claude sigue con el resultado.
# (No hay evento para "aprobaste y la herramienta ARRANCÓ": PreToolUse va antes
# del diálogo. Ese hueco no se cierra aquí; ver el comentario del hook.)
#
# StopFailure es el otro final de turno. La documentación de hooks: "Runs
# instead of Stop when the turn ends due to an API error" — en lugar de, no
# además de: son excluyentes, y sin esta fila el turno que moría por un error
# de API no producía ningún evento que vitals escuchara y la sesión seguía en
# verde "trabajando" sin hacer nada, hasta el siguiente prompt.
# Es `idle` y no `blocked`, para TODOS los tipos de error, y es deliberado:
#   - `blocked`/waiting significa "hay un diálogo abierto que solo tú puedes
#     contestar". Aquí no lo hay: la sesión está detenida igual que tras un
#     Stop, y la siguiente jugada es tuya en los dos casos.
#   - el payload sí trae el tipo (`error`: rate_limit, server_error,
#     authentication_failed, billing_error…), pero la documentación solo los
#     enumera: no dice cuáles se resuelven solos y cuáles exigen acción, así
#     que separarlos sería una clasificación inventada aquí. Y el caso que sí
#     documenta apunta al otro lado: tras un límite de uso de claude.ai Claude
#     Code puede quedarse esperando el reinicio y continuar solo (los
#     notification_type quota_auto_resume_*).
#   - los errores de API vienen en racimo: un 529 o un rate limit tumba a la
#     vez los turnos de todas las sesiones abiertas. En rojo serían treinta
#     avisos de macOS y un "30 esperándote" por una sola causa — y ese rojo,
#     por llevar marca de formato, no lo corregiría nadie hasta el siguiente
#     prompt de cada sesión. Es el grito sin certeza que este repo no da.
# Lo que se pierde: en amarillo no se distingue "terminó" de "murió por error".
# Con tres estados no cabe; el motivo queda a la vista en la propia sesión.
#
# Los tres quota_auto_resume_* son el desenlace de una espera por límite de uso
# de claude.ai, y cada uno va a un estado distinto porque la documentación de
# hooks dice de cada uno una cosa distinta (revisada el 2026-12-07, 2.1.337):
#   - `_fired`: "Claude Code continues your task after a claude.ai usage limit
#     paused it". La sesión vuelve a trabajar SOLA: es `working`. Estuvo en
#     `idle`, y era el caso exacto en que más engañaba: la tarea corría de nuevo
#     y el semáforo decía "detenida". El verde tiene salida: la continuación es
#     un turno normal ("Claude Code prompts Claude to pick the task up where it
#     stopped") que acaba en Stop o StopFailure, y si no llega a arrancar o
#     vuelve a chocar con el límite hasta agotar los reintentos, llega
#     `_disabled`.
#   - `_disabled`: "Claude Code ends its wait for a claude.ai usage limit
#     without continuing your task" (ajuste apagado, reinicio a más de 24 h, la
#     continuación bloqueada o reintentos agotados). Ya nada va a pasar solo y
#     no hay diálogo que contestar: `idle`, igual que un Stop. No tenía fila, y
#     al conservar el estado dejaba en verde para siempre a la sesión cuya
#     continuación (`_fired` → working) murió antes de llegar al modelo.
#   - `_stale`: "Claude Code waits for you to press Enter instead of
#     continuing". Eso sí es esperarte: `blocked`. Sale con el Enter (la
#     continuación es un turno: su UserPromptSubmit, sus herramientas, su Stop)
#     o con un prompt tuyo. Hueco conocido: si en vez de Enter cancelas con Esc
#     o Ctrl+C, la documentación es explícita en que no avisa (`_disabled`
#     "Doesn't fire when you press Esc or Ctrl+C"), y el rojo dura hasta tu
#     siguiente prompt en esa sesión. Se deja en rojo porque la espera es
#     cierta y quien la cancela está delante de esa misma sesión.
#
# Los de elicitation (un servidor MCP te pide un dato) NO tienen fila, y no es
# un olvido. `elicitation_dialog` y `elicitation_url_dialog` son un "te espero"
# de verdad, y casi todos los desenlaces avisan: al contestar, rechazar o
# cancelar llega la notificación `elicitation_response` ("An MCP elicitation
# response is sent back to the server") y el evento ElicitationResult ("also
# run when the user declines or cancels"). Pero hay uno documentado que no
# manda respuesta alguna: en el diálogo de una tarea MCP, Esc es "contestar más
# tarde" ("press Esc in the dialog to answer later", desde 2.1.324) — el
# diálogo se cierra, al servidor no se le responde y no sale ni
# `elicitation_response` ni ElicitationResult. Si la tarea preguntó con Claude
# ya detenido tampoco hay PostToolUse ni Stop que lo tapen después, y el rojo
# se quedaría hasta el siguiente prompt. Un rojo que no se apaga solo es el
# peor defecto que ha tenido este repo, así que mientras Claude Code no avise
# de ese cierre estos tipos conservan el estado. Y sin el rojo tampoco se
# mapean `elicitation_response` ni `elicitation_complete`: no hay nada que
# apagar, y pintarlos `working` dejaría en verde a la sesión detenida cuya
# tarea de fondo fue la que preguntó.
#
# Tampoco tienen fila, por no decir nada sobre si te necesita:
# `auth_success`, `auth_storage_failure` y `plugin_notification` (este último
# es texto libre de un mod).
vitals_herdr_state() { # $1 = evento del hook  $2 = notification_type
  case "$1" in
    UserPromptSubmit|PostToolUse|PostToolUseFailure) printf working ;;
    SessionStart|Stop|StopFailure) printf idle ;;
    Notification)
      case "$2" in
        permission_prompt|worker_permission_prompt|agent_needs_input|quota_auto_resume_stale)
          printf blocked ;;
        quota_auto_resume_fired)
          printf working ;;
        idle_prompt|agent_completed|quota_auto_resume_disabled)
          printf idle ;;
        *)  printf unknown ;;
      esac ;;
    *) return 1 ;;
  esac
}

# El estado INTERNO de vitals (working/waiting/idle) sale de la MISMA tabla que
# alimenta a herdr. Una sola tabla, dos vocabularios.
#
# No es una elección de estilo: el defecto que esto repara era exactamente una
# segunda tabla. Una ronda anterior afinó lo que se le cuenta a herdr y dejó
# intacto el `set_state waiting` del hook, así que vitals decía "13 esperándote"
# mientras herdr decía "0 bloqueadas" — y ninguna de esas sesiones llevaba 30
# horas esperando al usuario, llevaban 30 horas quietas. Dos tablas vuelven a
# divergir; una sola no puede, y el conteo de `waiting` pasa a ser idéntico al
# de `blocked` por construcción y no por vigilancia.
#
# `unknown` devuelve CADENA VACÍA, que significa "no cambiar el estado que ya
# había". Un tipo de notificación que no entendemos no es información sobre si
# Claude te necesita: poner `waiting` es el falso positivo que se está
# arreglando, y poner `idle` borraría un `permission_prompt` real que siguiera
# vigente. Es también la degradación segura cuando una versión futura de Claude
# Code invente un notification_type nuevo.
vitals_state_internal() { # $1 = evento del hook  $2 = notification_type
  local h
  h=$(vitals_herdr_state "$1" "$2") || return 1
  case "$h" in
    blocked) printf waiting ;;
    working) printf working ;;
    idle)    printf idle ;;
    *)       return 0 ;;   # unknown -> "" -> conservar el estado anterior
  esac
}

# ===========================================================================
# Sesiones: identidad y liveness
# ===========================================================================

# Marca de formato del archivo de estado (línea 5). La estampa todo escritor
# cuyo estado deriva del notification_type; su AUSENCIA es información: la
# línea 1 la escribió una versión con el defecto que traducía cualquier
# Notification a "waiting", y quedó demostrado que ese dato no se corrige solo
# —el evento que lo corregiría es justo el que una sesión quieta no recibe—.
# Un "waiting" sin marca es sospechoso y `vitals` lo contrasta contra herdr en
# el listado; uno con marca es palabra de primera mano y nadie lo pisa.
# shellcheck disable=SC2034  # la consumen los scripts que hacen source de esto
VITALS_STATE_FMT=v2

# UUID de la sesión de iTerm2 (ITERM_SESSION_ID viene como "w12t0p0:UUID").
# Solo se guarda el UUID: el prefijo de ventana/tab se queda obsoleto si mueves
# la pestaña, el UUID no.
vitals_iterm_uuid() {
  [ -n "${ITERM_SESSION_ID:-}" ] || return 0
  printf '%s' "${ITERM_SESSION_ID##*:}"
}

# Identidad de la sesión para `vitals go`: bajo herdr el pane_id, fuera el UUID
# de iTerm2. Es lo que va en la línea 3 del archivo de estado; el formato de 4
# líneas no cambia, cambia lo que significa esa línea.
# Si HERDR_ENV=1 pero no llega HERDR_PANE_ID, se cae al UUID: es preferible una
# identidad heredada y ambigua a una vacía, que dejaría la sesión inalcanzable.
vitals_session_target() {
  if vitals_in_herdr && [ -n "${HERDR_PANE_ID:-}" ]; then
    printf '%s' "$HERDR_PANE_ID"
  else
    vitals_iterm_uuid
  fi
}

# Se discrimina por FORMATO, no por el modo del proceso que lee: un pane_id de
# herdr lleva ':' (w2:p3) y un UUID de iTerm2 nunca. Así conviven en el mismo
# directorio los archivos de sesiones dentro y fuera de herdr, y los que dejó
# una versión anterior.
vitals_target_is_pane() { # $1 = contenido de la línea 3
  case "$1" in *:*) return 0 ;; *) return 1 ;; esac
}

# `vitals go` también lo dispara SwiftBar, que lanza el plugin SIN el entorno
# del panel: sin HERDR_SOCKET_PATH el cliente busca el socket por defecto, no lo
# encuentra y falla con server_not_running (medido). Por eso cada sesión bajo
# herdr deja al lado de su estado el socket de su servidor, la app dueña de la
# ventana y la ruta del binario —SwiftBar tampoco hereda el PATH que tiene a
# herdr (comprobado: no está en /usr/bin:/bin:/usr/sbin:/sbin)—. Va en un
# archivo aparte a propósito: el estado sigue siendo de líneas contadas
# (5 desde que la última es la marca de formato).
vitals_herdr_sidecar_write() { # $1 = ruta del sidecar
  vitals_in_herdr || return 0
  [ -n "${HERDR_SOCKET_PATH:-}" ] || return 0
  printf '%s\n%s\n%s\n' \
    "$HERDR_SOCKET_PATH" "${TERM_PROGRAM:-}" "${HERDR_BIN_PATH:-}" >"$1"
}

# PID del proceso `claude` que corre esta sesión, subiendo por el árbol desde
# el hook (hook -> shell -> claude). Es lo que permite distinguir una sesión
# viva de una cuya terminal cerraste sin que disparara SessionEnd.
vitals_claude_pid() {
  local p="${1:-$PPID}" i=0
  while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 6 ]; do
    case "$(ps -o comm= -p "$p" 2>/dev/null)" in
      *claude) printf '%s' "$p"; return 0 ;;
    esac
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    i=$((i + 1))
  done
  return 1
}

# 0 = viva · 1 = muerta · 2 = desconocida (archivo escrito por una versión
# anterior, sin PID registrado)
vitals_alive() { # $1 = pid
  [ -n "$1" ] || return 2
  kill -0 "$1" 2>/dev/null
}

# ¿El basename es un archivo de sesión y no un cache (.git/.audit/.signal) ni
# un archivo global (ai-health, ai-refresh.lock)?
#
# El basename sale por expansión de parámetros y no de `basename`: el hook llama
# a esto una vez por archivo del directorio de estado, y con ~180 archivos eran
# ~180 procesos por evento (medido: la mayor parte del medio segundo que costaba
# cada PostToolUse). Las rutas que llegan aquí salen de un glob "$dir"/*, así
# que nunca traen barra final, que es el único caso donde las dos formas dan
# resultados distintos.
vitals_is_session_file() { # $1 = ruta
  case "${1##*/}" in
    *.*)       return 1 ;;   # cualquier cache o lock lleva punto
    ai-health) return 1 ;;   # cache global del badge 3IA, no es una sesión
    *)         return 0 ;;
  esac
}
