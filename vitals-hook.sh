#!/usr/bin/env bash
# Hook de estado para claude-vitals.
# Claude Code lo invoca en eventos del ciclo de vida (UserPromptSubmit, Stop,
# StopFailure, Notification, etc.) pasando un JSON por stdin. Registra el
# estado de la sesión, pinta las señales visuales de la ventana y manda una
# notificación de macOS si Claude se queda esperando.
#
# Estados: working (verde), idle (amarillo), waiting (rojo, esperando al usuario)
#
# Archivo de estado, ~/.claude/vitals-state/<session_id>, 5 líneas:
#   1: estado · 2: cwd del proyecto · 3: identidad de la ventana · 4: PID de
#   claude · 5: marca de formato (VITALS_STATE_FMT)
# Las líneas 3 y 4 son las que permiten `vitals go` y descartar sesiones muertas.
# La línea 3 es el pane_id de herdr (w2:p3) cuando la sesión vive en un panel, y
# el UUID de iTerm2 cuando no: se distinguen por el ':' que solo el pane_id lleva.
# La línea 5 dice que el estado lo escribió código que honra el
# notification_type; un archivo de 4 líneas lo escribió la versión que traducía
# cualquier Notification a "waiting", y su "waiting" es sospechoso, no palabra
# santa (ver la reconciliación de estado en `vitals`).

# ---- Guarda de sonda ---------------------------------------------------------
# `vitals ai --live` lanza un `claude -p` para probar la cuenta, y ese Claude
# dispara estos mismos hooks globales. Sin esta guarda la sonda se registraba
# como una sesión fantasma con la identidad de ventana de quien la lanzó y, bajo
# herdr, heredaba HERDR_PANE_ID: le reportaba working/idle —y al terminar,
# release-agent— al panel del padre, que perdía su agente del sidebar.
# Va antes que todo lo demás (config, librería, jq) porque una sonda no debe
# escribir estado, tocar el terminal ni hablar con herdr, y tampoco pagar el
# costo de averiguarlo. El stdin se consume igual: Claude Code escribe el
# payload pase lo que pase, y salir sin leerlo le deja un pipe roto.
if [ -n "${VITALS_PROBE:-}" ]; then
  cat >/dev/null
  exit 0
fi

input=$(cat)

configDir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# ---- Config: vitals.conf > variables de entorno > defaults ----
# shellcheck source=/dev/null
[ -f "$configDir/vitals.conf" ] && . "$configDir/vitals.conf"
: "${VITALS_TAB_COLOR:=1}"
: "${VITALS_NOTIFY:=1}"
: "${VITALS_NOTIFY_DELAY:=10}"
: "${VITALS_NOTIFY_TITLE_MAX:=60}"
: "${VITALS_WINDOW_BG:=1}"
: "${VITALS_BG_WAITING:=4a1015}"
: "${VITALS_BG_WORKING:=0f2a18}"
: "${VITALS_BG_IDLE:=2e2408}"
: "${VITALS_BADGE:=1}"
: "${VITALS_BADGE_TEXT:=ESPERA}"
: "${VITALS_ATTENTION:=once}"
: "${VITALS_STALE_HOURS:=12}"
: "${VITALS_GC_INTERVAL:=60}"
: "${VITALS_HERDR_REPORT:=1}"
: "${VITALS_HERDR_AGENT:=claude}"
: "${VITALS_HERDR_METADATA:=1}"

# Librería compartida (resolviendo el symlink de instalación).
# Sin ella este hook no puede hacer nada correcto: escribiría un estado con la
# identidad y el PID en blanco —y con rc=0, que es la peor combinación— y esa
# sesión quedaría como una fila fantasma que nada vuelve a descartar. El fallo
# se dice en voz alta y se propaga, que es la regla de este repo.
self="$0"; [ -L "$self" ] && self="$(readlink "$self")"
libfile="$(cd "$(dirname "$self")" && pwd)/vitals-lib.sh"
if [ ! -f "$libfile" ]; then
  echo "claude-vitals: falta vitals-lib.sh junto a $self" >&2
  exit 1
fi
# shellcheck source=/dev/null
. "$libfile"

# El separador pasa de tabulador a 0x1F antes de leer: `read` con IFS=tab
# colapsa tabuladores seguidos, así que un campo vacío en medio (un cwd que no
# llega, un mensaje sin texto) corría el resto de los valores un lugar. @tsv ya
# escapa los tabuladores que vinieran dentro de un valor, así que la conversión
# es segura.
IFS=$'\037' read -r event session cwd msg ntype <<EOF
$(echo "$input" | jq -r '[
  (.hook_event_name // ""),
  (.session_id // ""),
  (.cwd // ""),
  (.message // ""),
  (.notification_type // "")
] | @tsv' | tr '\t' '\037')
EOF

[ -n "$event" ] && [ -n "$session" ] || exit 0

state_dir="$configDir/vitals-state"
mkdir -p "$state_dir"
proj=$(basename "${cwd:-sesión}")
herdr_diag="$state_dir/herdr.log"

# ---- Estado de la sesión, hacia herdr ---------------------------------------
# vitals tiene la verdad de primera mano; herdr la estaba deduciendo del título
# del terminal. El fallo no se traga ni tumba la sesión de Claude Code por un
# problema del multiplexor: queda anotado en herdr.log, que se recorta solo.
report_state() {
  [ "$VITALS_HERDR_REPORT" = 1 ] || return 0
  type vitals_herdr_state >/dev/null 2>&1 || return 0
  vitals_in_herdr || return 0
  [ -n "${HERDR_PANE_ID:-}" ] || return 0
  local hstate
  hstate=$(vitals_herdr_state "$event" "$ntype") || return 0
  vitals_herdr "$herdr_diag" pane report-agent "$HERDR_PANE_ID" \
    --source vitals --agent "$VITALS_HERDR_AGENT" --state "$hstate"
}

# Republica en el sidebar los últimos valores que dejó la statusline.
#
# Sin esto el sidebar solo tenía datos del panel que estuvieras mirando: la
# statusline no corre en los paneles de fondo porque Claude Code no los
# redibuja. Aquí no se recalcula nada —el payload del hook no trae contexto ni
# costo—, se reenvía el cache para refrescar su caducidad.
#
# Va en segundo plano y con los tres descriptores cerrados a propósito. El hook
# tiene 5 s de plazo externo y `report_state` ya puede gastar 2 s: encadenar una
# segunda llamada síncrona dejaría el peor caso por encima del límite.
report_metadata() {
  [ "$VITALS_HERDR_METADATA" = 1 ] || return 0
  type vitals_herdr_metadata >/dev/null 2>&1 || return 0
  vitals_in_herdr || return 0
  [ -n "${HERDR_PANE_ID:-}" ] || return 0
  local toks ctx cost ia
  toks=$(vitals_tok_read "$state_dir/$session.tok") || return 0
  IFS=$'\037' read -r ctx cost ia <<<"$toks"
  vitals_herdr_metadata "$herdr_diag" "$HERDR_PANE_ID" \
    "$ctx" "$cost" "$ia" </dev/null >/dev/null 2>&1 &
}

# La marca de formato (línea 5) por default es la vigente: este código deriva
# el estado del notification_type. El único llamador que pasa otra cosa es el
# fallback de Notification, que hereda un estado de un archivo viejo y debe
# heredar también su sospecha.
set_state() { # $1 = estado  $2 = marca de formato (default: VITALS_STATE_FMT)
  printf '%s\n%s\n%s\n%s\n%s\n' \
    "$1" "$cwd" "$(vitals_session_target)" "$(vitals_claude_pid)" \
    "${2-$VITALS_STATE_FMT}" >"$state_dir/$session"
  vitals_herdr_sidecar_write "$state_dir/$session.herdr"
}

# Secuencias propietarias de iTerm2 para el color del tab; otras terminales las
# ignoran. Van por vitals_tty, que resuelve el terminal real de la sesión: los
# hooks corren sin terminal controlador, así que escribir a /dev/tty no llegaba.
tab_color() { # r g b
  [ "$VITALS_TAB_COLOR" = 1 ] || return 0
  type vitals_tty >/dev/null 2>&1 || return 0
  vitals_in_herdr && return 0   # el tab es de la ventana de herdr, no de la sesión
  vitals_tty '\033]6;1;bg;red;brightness;%d\a\033]6;1;bg;green;brightness;%d\a\033]6;1;bg;blue;brightness;%d\a' "$1" "$2" "$3"
}
tab_reset() {
  [ "$VITALS_TAB_COLOR" = 1 ] || return 0
  type vitals_tty >/dev/null 2>&1 || return 0
  vitals_in_herdr && return 0
  vitals_tty '\033]6;1;bg;*;default\a'
}

# ---- Señales visuales de la ventana -----------------------------------------
# El fondo sigue los tres estados; el badge solo se pone en waiting, que es el
# único donde importa saber de qué proyecto se trata sin entrar a la ventana.
# Los marcadores .bg y .badge guardan lo ya aplicado para no reescribir al
# terminal en cada evento —PostToolUse se dispara muy seguido— y para que una
# escritura fallida se reintente en vez de darse por buena.
signals_sync() { # $1 = estado
  type vitals_bg_sync >/dev/null 2>&1 || return 0
  [ "$VITALS_WINDOW_BG" = 1 ] && vitals_bg_sync "$1" "$state_dir/$session.bg"
  if [ "$VITALS_BADGE" = 1 ]; then
    if [ "$1" = waiting ]; then
      if [ ! -f "$state_dir/$session.badge" ]; then
        vitals_badge_set "$VITALS_BADGE_TEXT
$proj" && : >"$state_dir/$session.badge"
      fi
    elif [ -f "$state_dir/$session.badge" ]; then
      vitals_badge_clear && rm -f "$state_dir/$session.badge"
    fi
  fi
  return 0
}

# ---- Título de la notificación ----------------------------------------------
# Quién es esta sesión, dicho en una línea.
#
# `basename(cwd)` no identifica nada cuando el proyecto es un directorio
# genérico: cuatro sesiones distintas corriendo en ~/Documents daban cuatro
# avisos que decían "Documents". Bajo herdr sí existe un nombre útil —el título
# del panel, que es el resumen de la conversación que herdr ya muestra en su
# sidebar—, así que se pide ahí y `basename(cwd)` queda de reserva. Fuera de
# herdr no hay a quién preguntarle y el título no cambia.
#
# Esto NO encarece el camino síncrono del hook: se llama desde dentro del
# subshell que ya duerme VITALS_NOTIFY_DELAY segundos, o sea muy después de que
# el hook terminó y fuera de su plazo de 5 s. Por eso tampoco se cachea: un
# cache aquí solo podría mentir —el título cambia con la conversación— y no
# compraría nada (la llamada se midió en ~4 ms).
notify_title() {
  local t="" tmp max="$VITALS_NOTIFY_TITLE_MAX"
  case "$max" in '' | *[!0-9]* | 0) max=60 ;; esac
  if type vitals_herdr_to >/dev/null 2>&1 && vitals_in_herdr &&
     [ -n "${HERDR_PANE_ID:-}" ] && command -v jq >/dev/null 2>&1; then
    # El JSON va a un archivo y no a `$( )`: ver vitals_herdr_to. Si no se puede
    # crear, se cae al nombre del proyecto en vez de arriesgar un cuelgue.
    if tmp=$(mktemp "$herdr_diag.title.XXXXXX" 2>/dev/null); then
      if vitals_herdr_to "$herdr_diag" "$tmp" pane get "$HERDR_PANE_ID"; then
        # Un timeout deja el archivo a medias, así que jq puede fallar: eso es
        # un título vacío, que cae a la reserva, nunca un título inventado.
        t=$(jq -r '.result.pane.terminal_title_stripped // empty' <"$tmp" 2>/dev/null) || t=""
      fi
      rm -f "$tmp"
    fi
  fi
  [ -n "$t" ] || t="$proj"
  # Los saltos de línea se aplanan. Se midió que NO rompen el literal de
  # AppleScript —`osascript -e 'return "a<LF>b"'` devuelve 0—, así que esto no
  # tapa un fallo silencioso: es que un aviso de macOS con el título en tres
  # renglones no identifica nada, y el título es texto arbitrario.
  t=${t//$'\n'/ }; t=${t//$'\r'/ }; t=${t//$'\t'/ }
  # El recorte es cosmético (un título largo produce un aviso ilegible) y va en
  # el locale del shell, donde el corte es por carácter y no por byte.
  printf '%s' "${t:0:max}"
}

signals_clear() { # devuelve la ventana a su color de perfil y quita el badge
  type vitals_bg_reset >/dev/null 2>&1 || return 0
  [ "$VITALS_WINDOW_BG" = 1 ] && vitals_bg_reset
  [ "$VITALS_BADGE" = 1 ] && vitals_badge_clear
  rm -f "$state_dir/$session.bg" "$state_dir/$session.badge"
  return 0
}

case "$event" in
  UserPromptSubmit|PostToolUse|PostToolUseFailure)
    # PostToolUseFailure solo llega si está registrado en settings.json; ver
    # vitals_herdr_state para por qué cuenta igual que PostToolUse.
    set_state working
    tab_color 0 190 70
    signals_sync working
    report_state
    report_metadata
    ;;
  SessionStart)
    set_state idle
    tab_color 235 180 0
    # Los marcadores de la sesión anterior de esta ventana se fueron con ella,
    # así que aquí no se sabe qué color quedó puesto: se limpia a ciegas y se
    # vuelve a aplicar. Es lo que rescata una ventana que quedó pintada porque
    # su sesión murió sin disparar SessionEnd.
    signals_clear
    signals_sync idle
    report_state
    report_metadata
    ;;
  Stop|StopFailure)
    # StopFailure llega EN LUGAR de Stop cuando el turno muere por un error de
    # API, y solo si está registrado en settings.json. Se trata igual a
    # propósito —amarillo, sin aviso de macOS, sea cual sea el tipo de error—;
    # el porqué está junto a la tabla, en vitals_herdr_state.
    set_state idle
    tab_color 235 180 0
    signals_sync idle
    report_state
    report_metadata
    ;;
  Notification)
    # El estado interno honra el notification_type, con el MISMO mapeo que ya
    # alimenta a herdr (vitals_state_internal). No todas las notificaciones son
    # "Claude te espera": `idle_prompt` es "llevas sesenta segundos sin mirar
    # esta sesión", y marcarlo `waiting` era lo que ponía el semáforo en rojo,
    # el contador de la barra de menú en 13 y la notificación de macOS a sonar
    # por sesiones que no necesitan nada. Un tipo que no reconocemos conserva el
    # estado anterior en vez de inventar uno.
    nstate=$(vitals_state_internal "$event" "$ntype") || nstate=""
    nfmt="$VITALS_STATE_FMT"
    if [ -z "$nstate" ]; then
      nstate=$(sed -n 1p "$state_dir/$session" 2>/dev/null)
      [ -n "$nstate" ] || nstate=idle
      # La marca de formato viaja con el estado: copiar un "waiting" de un
      # archivo viejo no lo vuelve de fiar, y estamparlo aquí lo blanquearía
      # ante la reconciliación de `vitals`.
      nfmt=$(sed -n 5p "$state_dir/$session" 2>/dev/null)
    fi
    set_state "$nstate" "$nfmt"
    case "$nstate" in
      waiting) tab_color 230 40 40 ;;
      working) tab_color 0 190 70 ;;
      *)       tab_color 235 180 0 ;;
    esac
    signals_sync "$nstate"
    report_state
    report_metadata
    # Notificación de macOS, solo si tras VITALS_NOTIFY_DELAY segundos la sesión
    # sigue esperando (evita ruido cuando respondes de inmediato). Y solo si el
    # estado resultante es `waiting`: no hay una segunda lista de tipos que
    # mantener, se cuelga del mismo mapeo, así que un `idle_prompt` ya no suena.
    #
    # Límite conocido, y sin arreglo limpio: "sigue en waiting" no es lo mismo
    # que "sigue sin contestar". Claude Code no emite ningún evento cuando
    # apruebas o niegas el diálogo (PreToolUse y PermissionRequest van ANTES;
    # lo siguiente es PostToolUse/PostToolUseFailure, al TERMINAR la
    # herramienta). Si contestas dentro de este plazo y la herramienta tarda
    # más que lo que queda de él, el aviso suena igual, y el rojo dura hasta
    # que la herramienta acaba. Revisado contra la documentación de hooks el
    # 2026-12-07 (Claude Code 2.1.337): no hay dato fiable del que colgarlo, y
    # una heurística aquí cambiaría un aviso de más por uno de menos.
    if [ "$VITALS_NOTIFY" = 1 ] && [ "$nstate" = waiting ] &&
       command -v osascript >/dev/null 2>&1; then
      body="${msg:-Claude espera tu respuesta}"
      (
        sleep "$VITALS_NOTIFY_DELAY"
        [ "$(head -n 1 "$state_dir/$session" 2>/dev/null)" = waiting ] || exit 0
        ntitle=$(notify_title)
        # sin comillas dobles ni backslashes en lo que se interpola a AppleScript
        ntitle=${ntitle//[\"\\]/}; body=${body//[\"\\]/}
        # Por vitals_osascript y no a pelo: bajo VITALS_JAIL una prueba nunca
        # dispara una notificación real en el escritorio del usuario.
        vitals_osascript -e "display notification \"$body\" with title \"🔴 $ntitle\" subtitle \"claude-vitals\" sound name \"Ping\"" >/dev/null 2>&1
      ) &
    fi
    ;;
  SessionEnd)
    # Soltar la fuente antes de borrar el estado: si no, el sidebar de herdr se
    # queda enseñando un agente que ya no existe.
    if [ "$VITALS_HERDR_REPORT" = 1 ] && type vitals_herdr >/dev/null 2>&1 &&
       vitals_in_herdr && [ -n "${HERDR_PANE_ID:-}" ]; then
      vitals_herdr "$herdr_diag" pane release-agent "$HERDR_PANE_ID" \
        --source vitals --agent "$VITALS_HERDR_AGENT"
    fi
    signals_clear
    rm -f "$state_dir/$session" "$state_dir/$session.git" "$state_dir/$session.audit" \
          "$state_dir/$session.herdr" "$state_dir/$session.tok"
    tab_reset
    ;;
esac

# ---- Recolección de basura ---------------------------------------------------
# Antes se borraba por antigüedad del archivo de estado, cuyo mtime solo avanza
# con los eventos del hook: una sesión abierta pero inactiva perdía su estado
# mientras seguía viva, y sus caches quedaban huérfanos para siempre. Ahora la
# vida de una sesión la define el PID de su proceso claude.
#
# El barrido completo NO corre en cada evento. Este hook se dispara en cada
# PostToolUse de cada sesión y el barrido recorre el directorio entero: con 31
# sesiones y 179 archivos se midió en ~0.5 s por evento, casi todo en procesos
# lanzados por archivo. Una sesión muerta que tarda un minuto más en
# desaparecer no le cuesta nada a nadie —`vitals` ya descarta por PID al
# listar—, así que el barrido corre como mucho una vez cada VITALS_GC_INTERVAL
# segundos, contados por el mtime de un marcador. SessionEnd no depende de
# esto: arriba limpia lo suyo de inmediato.
#
# El marcador empieza con punto: ningún glob "$state_dir"/* lo ve (ni el de
# aquí ni los de `vitals`), y por llevar punto tampoco pasaría por sesión.
#
# La carrera entre hooks concurrentes se resuelve hacia el lado tolerable. El
# marcador se toca ANTES de barrer, así que lo normal es que el segundo hook lo
# encuentre fresco y no repita; si dos lo leen viejo a la vez, barren los dos, y
# eso es inocuo (todo aquí es `rm -f` y un release-agent idempotente). Lo que
# no puede pasar es que nadie barra nunca, y por eso toda duda cae hacia barrer:
# marcador ausente, mtime ilegible o en el futuro (reloj corregido hacia atrás),
# o un `touch` que falla —entonces simplemente se barre en cada evento, como
# antes—. Un candado, en cambio, sí podría quedarse puesto para siempre si su
# dueño muere a medias.
gc_due() { # $1 = ahora (epoch)
  local marker="$state_dir/.gc-stamp" every="$VITALS_GC_INTERVAL" mt
  # `0*` atrapa el 0 («siempre») y de paso los ceros a la izquierda: "010" en
  # aritmética de shell es octal, y aquí no vale la pena adivinar qué quiso
  # decir el usuario. El largo se acota para que la resta no desborde.
  case "$every" in '' | *[!0-9]* | ??????????*) every=60 ;; esac
  case "$every" in 0*) every=0 ;; esac
  if [ "$every" -gt 0 ]; then
    mt=$(stat -f %m "$marker" 2>/dev/null)
    case "$mt" in
      '' | *[!0-9]*) ;;   # sin marcador o ilegible: toca barrer
      *) [ "$mt" -le "$1" ] && [ $(($1 - mt)) -lt "$every" ] && return 1 ;;
    esac
  fi
  : >"$marker" 2>/dev/null
  return 0
}

if type vitals_is_session_file >/dev/null 2>&1 && now=$(date +%s) && gc_due "$now"; then
  for f in "$state_dir"/*; do
    [ -f "$f" ] || continue
    vitals_is_session_file "$f" || continue
    # Las líneas se leen con el `read` del shell y no con `sed -n Np`: eran dos
    # procesos por sesión. Cualquiera de las 5 puede venir vacía o faltar (un
    # archivo de versión vieja trae 4, uno truncado menos), así que las
    # variables se vacían antes y los `read` van encadenados con `;` y no con
    # `&&`: uno que choca con el fin de archivo no debe impedir que los demás
    # dejen su variable en blanco. `IFS=` conserva la línea tal cual, como hacía
    # sed. Si el archivo desapareció entre el glob y este punto —otro hook lo
    # barrió—, no se abre y todo queda vacío: cae a la rama de antigüedad, cuyo
    # stat falla y lo da por reciente; no se borra nada a ciegas. El 2>/dev/null
    # va ANTES del `<` a propósito: así calla también el aviso de esa apertura.
    p3="" pid=""
    { IFS= read -r _; IFS= read -r _; IFS= read -r p3; IFS= read -r pid; } 2>/dev/null <"$f"
    dead=0
    if [ -n "$pid" ]; then
      kill -0 "$pid" 2>/dev/null || dead=1
    else
      # Escrito por una versión anterior: sin PID, se descarta por antigüedad.
      mt=$(stat -f %m "$f" 2>/dev/null || echo "$now")
      [ $((now - mt)) -gt $((VITALS_STALE_HOURS * 3600)) ] && dead=1
    fi
    if [ "$dead" = 1 ]; then
      # Una sesión que murió sin disparar SessionEnd —terminal cerrada, kill—
      # dejaría su agente colgado en el sidebar. Los tokens de metadata caducan
      # solos por TTL; el agente no, hay que soltarlo. El socket y el binario
      # salen del sidecar de esa sesión, no del entorno de esta: la que murió
      # pudo vivir en otro servidor de herdr.
      if [ "$VITALS_HERDR_REPORT" = 1 ] && type vitals_herdr >/dev/null 2>&1 &&
         vitals_target_is_pane "$p3" && [ -f "$f.herdr" ]; then
        { read -r hsock; read -r _; read -r hbin; } <"$f.herdr"
        HERDR_SOCKET_PATH="$hsock" HERDR_BIN_PATH="$hbin" \
          vitals_herdr "$herdr_diag" pane release-agent "$p3" \
          --source vitals --agent "$VITALS_HERDR_AGENT"
      fi
      rm -f "$f" "$f.git" "$f.audit" "$f.bg" "$f.badge" "$f.herdr" "$f.tok"
    fi
  done
  # Caches cuya sesión ya no existe (huérfanos de versiones anteriores)
  for c in "$state_dir"/*.git "$state_dir"/*.audit "$state_dir"/*.bg "$state_dir"/*.badge \
           "$state_dir"/*.herdr "$state_dir"/*.tok; do
    [ -e "$c" ] || continue
    [ -f "${c%.*}" ] || rm -f "$c"
  done
  # Temporales de herdr.log que nadie recogió: `mktemp "$diag.XXXXXX"` (el
  # stderr de cada llamada, y el `.title.XXXXXX` de la notificación) se borran
  # al terminar, pero un proceso que muere a medias —el plazo externo del hook,
  # un kill— los deja, y se acumulaban durante meses. Solo los de más de una
  # hora: uno reciente puede ser de una llamada en curso, y `herdr.log.new` es
  # el relevo del recorte del log, vivo durante un instante. `herdr.log` mismo
  # no entra en el patrón, que exige algo después del punto.
  # El glob va primero para no lanzar `find` cuando no hay nada, que es lo
  # normal; y es un solo proceso, no un `stat` por archivo.
  for t in "$state_dir"/herdr.log.*; do
    [ -e "$t" ] || continue
    find "$state_dir" -maxdepth 1 -type f -name 'herdr.log.*' -mmin +60 \
      -exec rm -f {} + 2>/dev/null
    break
  done
fi

exit 0
