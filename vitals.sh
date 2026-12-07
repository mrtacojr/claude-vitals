#!/usr/bin/env bash
# claude-vitals — statusline de Claude Code.
# Muestra: semáforo de actividad, modelo, contexto, costo de la sesión (y su
# ritmo por hora), límites de uso de 5 h y de 7 días, y rama git, con un color
# por segmento.
# Módulos configurables en ~/.claude/vitals.conf (ver vitals.conf.example).
# Also forwards data to spacecake if running inside a spacecake terminal.

# El ancho del terminal lo pasa Claude Code en COLUMNS (ver "Ajuste al ancho",
# abajo). Se guarda ANTES de lanzar ningún proceso: un bash con `checkwinsize`
# activo (el default desde bash 5) puede reescribir COLUMNS al volver de cada
# comando externo, y aquí lo que vale es lo que dijo Claude Code.
sl_cols="${COLUMNS:-}"

input=$(cat)

configDir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# ---- Config: vitals.conf > variables de entorno > defaults ----
# shellcheck source=/dev/null
[ -f "$configDir/vitals.conf" ] && . "$configDir/vitals.conf"
: "${VITALS_SEMAFORO:=1}"
: "${VITALS_MODEL:=1}"
: "${VITALS_CTX:=1}"
: "${VITALS_CTX_WARN:=60}"
: "${VITALS_CTX_ALERT:=80}"
: "${VITALS_CTX_BAR:=1}"
: "${VITALS_COST:=1}"
: "${VITALS_COST_RATE:=1}"
: "${VITALS_COST_LOG:=1}"
: "${VITALS_LIMITS:=1}"
: "${VITALS_LIMITS_WEEK:=1}"
: "${VITALS_LIMITS_WARN:=60}"
: "${VITALS_LIMITS_ALERT:=80}"
: "${VITALS_COLOR:=1}"
: "${VITALS_FIT:=1}"
: "${VITALS_WIDTH:=}"
: "${VITALS_GIT:=1}"
: "${VITALS_GIT_CACHE_SECS:=10}"
: "${VITALS_IDLE_TIME:=1}"
: "${VITALS_RC:=1}"
: "${VITALS_AUDIT:=1}"
: "${VITALS_AUDIT_CACHE_SECS:=15}"
: "${VITALS_AI_BADGE:=1}"
: "${VITALS_AI_TTL_HOURS:=5}"
: "${VITALS_AI_RETRY_MINUTES:=15}"
: "${VITALS_WINDOW_BG:=1}"
: "${VITALS_BADGE:=1}"
: "${VITALS_BG_WAITING:=4a1015}"
: "${VITALS_BG_WORKING:=0f2a18}"
: "${VITALS_BG_IDLE:=2e2408}"
: "${VITALS_BADGE_TEXT:=ESPERA}"
: "${VITALS_HERDR_METADATA:=1}"
: "${VITALS_HERDR_METADATA_TTL_MS:=5000}"

# Librería compartida (resolviendo el symlink de la statusline)
self="$0"; [ -L "$self" ] && self="$(readlink "$self")"
libfile="$(cd "$(dirname "$self")" && pwd)/vitals-lib.sh"
# shellcheck source=/dev/null
[ -f "$libfile" ] && . "$libfile"

# ---- Forward to spacecake if applicable (preserves existing integration) ----
if [ -n "${SPACECAKE_TERMINAL}" ]; then
  socketPath="${configDir}/spacecake.sock"
  if [ -S "$socketPath" ]; then
    echo "$input" | curl -s -X POST -H "Content-Type: application/json" -d @- \
      --unix-socket "$socketPath" --max-time 2 \
      http://localhost/statusline >/dev/null 2>&1 &
  fi
fi

# ---- Extraer todos los campos en una sola pasada de jq ----
# ESTE es el único sitio que sabe cómo se llaman los campos del payload: si
# Claude Code renombra alguno (los de rate_limits son los más nuevos), se ajusta
# aquí y nada más. Las dos ventanas de rate_limits (five_hour y seven_day) son
# líneas gemelas: una tercera se añadiría igual, con sus dos variables en el
# `read` y una llamada más a sl_limit.
# `read` con IFS=tab colapsa los tabuladores seguidos, así que un campo vacío
# correría a todos los que le siguen: por eso cada ausente se rellena con "-".
# El `map` final extiende la regla a lo que `//` no cubre —una cadena vacía, un
# objeto donde se esperaba un número—, que también llegaría vacío o tumbaría el
# @tsv entero. Los de rate_limits van entre `(...)?` porque no vienen siempre
# (uso por API, o antes de la primera respuesta) y, si un día cambian de forma,
# no deben poder llevarse por delante al resto de la línea.
# El stderr de jq se descarta: lo único que puede decir es que la entrada no era
# el JSON esperado, y eso se detecta justo debajo sin ensuciar el terminal.
IFS=$'\t' read -r model used remaining session_id cost cwd dur_ms \
  lim5_pct lim5_reset lim7_pct lim7_reset <<EOF
$(echo "$input" | jq -r '[
  (.model.display_name // "Unknown model"),
  (.context_window.used_percentage // "-"),
  (.context_window.remaining_percentage // "-"),
  (.session_id // "-"),
  (.cost.total_cost_usd // "-"),
  (.workspace.current_dir // .cwd // "-"),
  (.cost.total_duration_ms // "-"),
  ((.rate_limits.five_hour.used_percentage)? // "-"),
  ((.rate_limits.five_hour.resets_at)? // "-"),
  ((.rate_limits.seven_day.used_percentage)? // "-"),
  ((.rate_limits.seven_day.resets_at)? // "-")
] | map(if type == "number" or (type == "string" and . != "") then . else "-" end)
  | @tsv' 2>/dev/null)
EOF

# ---- Entrada inválida: stdin vacío, JSON roto, o un JSON que no es un objeto ----
# Con un payload válido jq siempre entrega los once campos, cada uno con algo
# (el `map` de arriba rellena con "-"), así que un $model vacío solo puede
# significar que jq no produjo nada. Se detecta aquí, sin un proceso más, y se
# sale ANTES de tocar nada: seguir era dar de alta un estado sin nombre
# (`vitals-state/`, de ahí el error de redirección) y pintar un 🟡 que afirma
# "detenida" sobre una sesión de la que no se sabe nada.
# No se sale en silencio ni con error: Claude Code deja la barra en blanco si la
# statusline no imprime nada o sale ≠ 0, y una barra en blanco no se distingue
# de una statusline sin instalar. La línea dice lo único cierto —vitals corrió y
# no recibió datos—, sin semáforo, sin color y sin stderr.
if [ -z "$model" ]; then
  printf '%s' "vitals: sin datos"
  exit 0
fi

# El epoch y la fecha local salen del MISMO `date`: la fecha la necesita el
# registro de costo (abajo) y pedirla aparte sería un proceso más por refresco.
# Se parte con expansión de parámetros y no con un `read <<EOF`: en bash 3.2 un
# heredoc es un archivo temporal, y medido son 0,3 ms más por refresco.
now=$(date '+%s %Y-%m-%d')
today=${now#* }
now=${now%% *}
state_dir="$configDir/vitals-state"

# ---- Costo: formateo ----
# "$1.50" y sus centavos como entero, una sola vez y sin procesos: los usan el
# registro de justo debajo y el segmento de costo con su ritmo por hora. Sin
# costo, o con uno que no es un número, $cost_part queda vacío; con uno
# negativo, o que no es finito, quedan vacíos los centavos.
cost_part="" cents=""
if [ "$cost" != "-" ]; then
  if printf -v cost_part '$%.2f' "$cost" 2>/dev/null; then
    cents=${cost_part//[!0-9]/}
    case "$cost_part" in *-*) cents="" ;; esac
  else
    cost_part=""
  fi
fi
dur_ms=${dur_ms%%.*}
case "$dur_ms" in '' | *[!0-9]* | ????????????????*) dur_ms=0 ;; esac
dur_ms=$((10#$dur_ms))

# ---- Registro del costo, para el historial por proyecto (`vitals cost`) ----
# Solo la statusline puede llevarlo: es el único sitio al que llega
# cost.total_cost_usd (el payload de los hooks no lo trae). Un archivo por
# sesión en vitals-cost/ —FUERA de vitals-state/ a propósito: ahí la recolección
# de basura borra todo lo de las sesiones muertas, y el historial tiene que
# sobrevivir a la sesión—. El formato es un contrato con `vitals cost`:
#   v1
#   <cwd del proyecto, tal cual>
#   <último costo acumulado visto, en centavos>
#   <YYYY-MM-DD><TAB><centavos gastados ese día>     (una línea por día, fecha local)
# Cada refresco compara el costo actual con el último visto y le suma la
# diferencia al día de hoy. Si el costo bajó es que se reinició (`/clear` lo
# pone a cero): lo gastado desde entonces es el valor nuevo entero.
# El camino normal —el costo no cambió— son tres `read` y ni un proceso. Cuando
# cambia (una vez por respuesta de la API, no por refresco) se reescribe el
# archivo con un temporal y un `mv`: Claude Code mata a la statusline en curso
# cuando llega el siguiente refresco, y un archivo a medias haría contar otra
# vez todo el costo de la sesión.
sl_cost_log() {
  local dir="$configDir/vitals-cost" file cur ver="" last="" d c
  local delta=0 body="" found=0 tmp
  file="$dir/$session_id"
  cur=$((10#$cents))
  if [ -f "$file" ]; then
    # Un archivo ilegible, de otra versión o con el último costo estropeado se
    # trata como recién visto SIN gasto (delta se queda en 0): se rebasa al
    # costo actual en vez de inventar de qué día era la diferencia. Sus líneas
    # de día válidas se conservan.
    {
      IFS= read -r ver
      IFS= read -r _    # el cwd guardado: se reescribe siempre con el actual
      IFS= read -r last
      if [ "$ver" = v1 ]; then
        case "$last" in
          '' | *[!0-9]* | ????????????????*) : ;;
          *)
            delta=$((cur - 10#$last))
            # Sin cambio: aquí termina casi siempre, sin haber escrito nada.
            [ "$delta" -eq 0 ] && return 0
            [ "$delta" -lt 0 ] && delta=$cur
            ;;
        esac
      fi
      # El `|| [ -n "$d" ]` recoge una última línea sin salto final.
      while IFS=$'\t' read -r d c || [ -n "$d" ]; do
        case "$d" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) : ;; *) continue ;; esac
        case "$c" in '' | *[!0-9]* | ????????????????*) continue ;; esac
        if [ "$d" = "$today" ] && [ "$found" = 0 ]; then
          found=1
          c=$((10#$c + delta))
        fi
        body+="$d"$'\t'"$c"$'\n'
      done
    } 2>/dev/null <"$file"
  elif [ "$dur_ms" -lt 600000 ]; then
    # Primera vez que se ve la sesión, y es nueva (menos de 10 minutos, o sin
    # dato de duración): todo su costo es de hoy.
    delta=$cur
  fi
  # ...y si ya llevaba tiempo abierta (esto se instaló con la sesión a medias),
  # delta se queda en 0: ese costo anterior no se sabe de qué día es, y
  # atribuirlo a hoy inflaría el día de la instalación. El archivo se crea
  # igual, con el costo actual como punto de partida.
  [ "$found" = 0 ] && [ "$delta" -gt 0 ] && body+="$today"$'\t'"$delta"$'\n'
  [ -d "$dir" ] || mkdir -p "$dir" 2>/dev/null || return 0
  # El temporal empieza por punto: quien liste el directorio con un `*` no lo ve.
  tmp="$dir/.$session_id.$$"
  { printf 'v1\n%s\n%s\n%s' "$cwd" "$cur" "$body" >"$tmp"; } 2>/dev/null &&
    mv -f "$tmp" "$file" 2>/dev/null
  return 0
}
# Sin sesión, sin costo utilizable o sin fecha no se registra nada.
# VITALS_COST_LOG es independiente de VITALS_COST, que solo decide si el costo
# se MUESTRA.
if [ "$VITALS_COST_LOG" = 1 ] && [ -n "$cents" ] && [ "${#cents}" -le 15 ]; then
  case "$session_id" in
    - | */* | .*) : ;;
    *)
      case "$today" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) sl_cost_log ;;
      esac
      ;;
  esac
fi

# ---- Umbrales y colores ----
# Todo lo de esta sección es asignación y concatenación: la statusline corre
# cada segundo en cada sesión, así que pintar no puede costar ni un proceso
# (ni un `$(...)`, que ya es un fork).

# Deja en la variable $1 un entero entre 0 y $3, o el default $2 si traía otra
# cosa. Los umbrales van a un `[ -ge ]` y los colores dentro de una secuencia de
# escape: un valor con basura sería un error por stderr cada segundo en el
# primer caso y una línea corrompida en el segundo.
sl_num() { # $1 = nombre de la variable  $2 = default  $3 = máximo
  local v="${!1}"
  case "$v" in '' | *[!0-9]* | ??????*) v=$2 ;; esac
  v=$((10#$v))
  [ "$v" -le "$3" ] || v=$2
  printf -v "$1" '%s' "$v"
}
sl_num VITALS_CTX_WARN 60 999
sl_num VITALS_CTX_ALERT 80 999
sl_num VITALS_LIMITS_WARN 60 999
sl_num VITALS_LIMITS_ALERT 80 999

# Paleta: tonos pastel de la de 256 colores, todos claros. Tienen que leerse
# sobre un fondo oscuro normal Y sobre los tres con que vitals pinta la ventana
# (rojo 4a1015, verde 0f2a18, ámbar 2e2408): cada uno guarda al menos 7:1 de
# contraste con los cuatro, y el separador 3.4:1, que es tenue pero no se pierde.
# Ninguno es rojo ni amarillo puro, ni va en negrita: eso queda reservado a las
# alertas (ctx alto, STOP, gate, 3IA ✗), que así siguen siendo lo único que
# grita. Con VITALS_COLOR=0 las variables quedan vacías y la misma
# concatenación de abajo produce la línea sin color de siempre; las alertas
# conservan su rojo, que ya existía antes de la paleta.
# NO_COLOR (https://no-color.org) no vacía equivale a VITALS_COLOR=0.
[ -n "${NO_COLOR:-}" ] && VITALS_COLOR=0
c_model="" c_ok="" c_warn="" c_cost="" c_git="" c_audit="" c_ai="" c_rc="" c_sep="" rst=""
sep="  |  "
if [ "$VITALS_COLOR" = 1 ]; then
  # Cada color se puede cambiar con su VITALS_C_* (número de la paleta de 256).
  sl_color() { # $1 = variable destino  $2 = variable de configuración  $3 = default
    sl_num "$2" "$3" 255
    printf -v "$1" '\033[38;5;%dm' "${!2}"
  }
  sl_color c_model VITALS_C_MODEL 117   # azul cielo
  sl_color c_ok    VITALS_C_OK    115   # verde menta: contexto y límite holgados
  sl_color c_warn  VITALS_C_WARN  215   # durazno: entre el aviso y la alerta
  sl_color c_cost  VITALS_C_COST  186   # caqui claro
  sl_color c_git   VITALS_C_GIT   183   # lavanda
  sl_color c_audit VITALS_C_AUDIT 152   # cian pálido
  sl_color c_ai    VITALS_C_AI    151   # verde pálido
  sl_color c_rc    VITALS_C_RC    146   # lila grisáceo
  sl_color c_sep   VITALS_C_SEP   243   # gris tenue
  rst=$'\033[0m'
  sep="  ${c_sep}|${rst}  "
fi

# Los tres niveles que comparten el contexto y el límite de uso: holgado,
# aviso y alerta. La alerta es la de siempre —rojo negrita con ⚠— y no depende
# de VITALS_COLOR. Deja el segmento ya pintado en $seg (una variable y no un
# `$(...)`, por lo dicho arriba).
# En $seg_t queda el mismo texto sin escapes, que es el que se mide para el
# ajuste al ancho.
sl_level() { # $1 = texto  $2 = % usado  $3 = umbral de aviso  $4 = umbral de alerta
  seg_t="$1"
  if [ "$2" -ge "$4" ]; then seg_t="$1 ⚠"; seg=$'\033[1;31m'"$seg_t"$'\033[0m'
  elif [ "$2" -ge "$3" ]; then seg="${c_warn}$1${rst}"
  else seg="${c_ok}$1${rst}"
  fi
}

# Tiempo que falta, en $left_txt. No se usa vitals_fmt_age por dos razones: imprime, y
# capturarlo sería un fork por refresco; y por debajo del minuto daría segundos,
# que en una cuenta atrás que se mira de reojo solo son parpadeo.
sl_left() { # $1 = segundos
  if [ "$1" -lt 60 ]; then left_txt="<1m"
  elif [ "$1" -lt 3600 ]; then printf -v left_txt '%dm' "$(($1 / 60))"
  elif [ "$1" -lt 172800 ]; then printf -v left_txt '%dh%02dm' "$(($1 / 3600))" "$((($1 % 3600) / 60))"
  else printf -v left_txt '%dd%02dh' "$(($1 / 86400))" "$((($1 % 86400) / 3600))"
  fi
}

# Una ventana de rate_limits, ya pintada y puesta en su casilla: "5h 34% ↻1h20m".
# Sirve a la de 5 horas y a la semanal, que solo difieren en la etiqueta y en
# cuándo llevan la cuenta atrás ($4): la de 5 h siempre; la semanal solo desde
# el umbral de aviso, porque la línea ya es larga y, con la semana holgada, a
# cuántos días queda el reinicio no cambia nada de lo que vayas a hacer.
# Sin porcentaje válido no se añade nada. resets_at se trata como dato ajeno, y
# tiene tres destinos:
#   - en el futuro y a 8 días o menos: cuenta atrás;
#   - ausente, no numérico, 0 (el centinela de "sin fecha") o a más de 8 días
#     (ninguna ventana dura tanto; sería otra unidad, p. ej. milisegundos): el
#     porcentaje solo, en vez de inventar una cuenta atrás;
#   - una fecha ya pasada: NADA. Claude Code retira la ventana del payload
#     cuando vence, así que si sigue ahí el payload está rancio y su porcentaje
#     es el de una ventana que ya se reinició: un dato viejo que podría salir
#     en rojo con ⚠ sin que quede nada que cuidar.
# Para el ajuste al ancho deja además, por casilla ($5), el porcentaje entero
# (L_<casilla>_pct), el texto sin cuenta atrás (L_<casilla>_short) y si la lleva
# (L_<casilla>_cd).
sl_limit() { # $1 = etiqueta  $2 = % usado  $3 = resets_at  $4 = 1: cuenta atrás siempre, 0: solo desde el aviso  $5 = casilla
  local pct_int part reset left
  case "$2" in
    '' | *[!0-9.]* | .* | *.*.* | ????????????????*) return 0 ;;
  esac
  printf -v pct_int '%.0f' "$2"
  part="$1 ${pct_int}%"
  printf -v "L_$5_pct" '%s' "$pct_int"
  printf -v "L_$5_short" '%s' "$part"
  reset=${3%%.*}
  case "$reset" in
    '' | *[!0-9]* | ????????????????*) : ;;
    *)
      reset=$((10#$reset))
      left=$((reset - now))
      if [ "$reset" -gt 0 ] && [ "$left" -le 0 ]; then
        return 0
      elif [ "$left" -gt 0 ] && [ "$left" -le 691200 ] &&
           { [ "$4" = 1 ] || [ "$pct_int" -ge "$VITALS_LIMITS_WARN" ]; }; then
        sl_left "$left"
        part+=" ↻${left_txt}"
        printf -v "L_$5_cd" 1
      fi
      ;;
  esac
  sl_level "$part" "$pct_int" "$VITALS_LIMITS_WARN" "$VITALS_LIMITS_ALERT"
  printf -v "P_$5" '%s' "$seg"
  printf -v "T_$5" '%s' "$seg_t"
}

# ---- Alta y relleno del archivo de estado ----
# Dos huecos que solo la statusline puede tapar, porque es lo único que corre en
# toda sesión viva:
#   a) una sesión abierta antes de instalar los hooks no tiene archivo, así que
#      quedaba invisible para `vitals` mientras sus caches se acumulaban;
#   b) una escrita por una versión anterior lo tiene sin la identidad de la
#      ventana ni el PID (líneas 3 y 4), que son las que hacen posible `vitals go`;
#   c) una escrita antes de que la sesión pasara a vivir en un panel de herdr
#      lleva en la línea 3 el UUID de iTerm2, que dentro de herdr es el mismo
#      para todos los paneles y por tanto no sirve para saltar a ninguno.
# Los casos (b) y (c) importan sobre todo en las sesiones que te esperan: no van
# a disparar otro hook hasta que les respondas, y para responderles necesitas
# poder saltar a ellas.
# Al rellenar se preserva el mtime: es el reloj del tiempo detenido.
if [ "$session_id" != "-" ] && type vitals_claude_pid >/dev/null 2>&1; then
  sfile0="$state_dir/$session_id"
  want3="$(vitals_session_target)"
  if [ ! -f "$sfile0" ]; then
    mkdir -p "$state_dir"
    # El alta estampa la marca de formato: un "idle" recién creado es palabra
    # de primera mano, no un dato heredado.
    printf 'idle\n%s\n%s\n%s\n%s\n' \
      "$cwd" "$want3" "$(vitals_claude_pid)" "${VITALS_STATE_FMT:-}" >"$sfile0"
  elif { [ -n "$want3" ] && [ "$(sed -n 3p "$sfile0")" != "$want3" ]; } ||
       [ -z "$(sed -n 4p "$sfile0")" ]; then
    # La identidad solo se pisa cuando hay una mejor que escribir: si esta
    # sesión no sabe la suya (want3 vacío), se conserva la que ya estaba.
    l1=$(sed -n 1p "$sfile0"); l2=$(sed -n 2p "$sfile0")
    # La marca de formato (línea 5) se conserva tal cual, presente o ausente:
    # el relleno completa identidad y PID, no opina sobre el estado, y
    # estamparla aquí blanquearía un "waiting" escrito por la versión con el
    # defecto sin haberlo verificado.
    l5=$(sed -n 5p "$sfile0")
    keep_mt=$(stat -f %m "$sfile0" 2>/dev/null)
    [ -n "$l1" ] || l1=idle
    [ -n "$l2" ] || l2="$cwd"
    [ -n "$want3" ] || want3=$(sed -n 3p "$sfile0")
    printf '%s\n%s\n%s\n%s\n%s\n' \
      "$l1" "$l2" "$want3" "$(vitals_claude_pid)" "$l5" >"$sfile0"
    [ -n "$keep_mt" ] && touch -m -t "$(date -r "$keep_mt" '+%Y%m%d%H%M.%S')" "$sfile0"
  fi
  # El socket de herdr y la app dueña de su ventana, para que `vitals go` siga
  # funcionando cuando lo dispara SwiftBar sin el entorno del panel.
  vitals_herdr_sidecar_write "$sfile0.herdr"
fi

# ---- Estado de la sesión, escrito por vitals-hook.sh ----
state=idle
sfile="$state_dir/$session_id"
# Con `read` y no con `$(head -n 1 ...)`: es un proceso menos por refresco, que
# paga con creces lo que cuestan el registro de costo y el ajuste al ancho.
# Como `head` sobre un archivo vacío, un `read` que no lee nada deja $state vacío.
[ -f "$sfile" ] && IFS= read -r state <"$sfile"

# ---- Las casillas de la línea ----
# Cada segmento tiene dos variables: P_<casilla>, pintado (con sus escapes de
# color), y T_<casilla>, el mismo texto sin escapes. P_ vacía = el segmento no
# sale. El texto plano existe para poder medir el ancho visible sin lanzar un
# proceso que quite los escapes (ver "Ajuste al ancho", al final). El orden en
# que salen lo fija sl_join.
P_light="" T_light="" P_model="" T_model="" P_ctx="" T_ctx="" P_cost="" T_cost=""
P_lim5="" T_lim5="" P_lim7="" T_lim7="" P_git="" T_git="" P_audit="" T_audit=""
P_ai="" T_ai="" P_rc="" T_rc=""
# Lo que el ajuste necesita para rehacer un segmento más corto.
ctx_short="" cost_base="" audit_ok=0 ai_ok=0
L_lim5_pct=0 L_lim5_short="" L_lim5_cd=0 L_lim7_pct=0 L_lim7_short="" L_lim7_cd=0

# ---- Semáforo ----
# working parpadea verde, waiting parpadea rojo (requiere statusLine.refreshInterval),
# idle queda amarillo fijo con el tiempo que lleva detenido.
if [ "$VITALS_SEMAFORO" = 1 ]; then
  blink=$((now % 2))
  case "$state" in
    working) light="🟢"; [ "$blink" -eq 0 ] && light="⚪" ;;
    waiting) light="🔴"; [ "$blink" -eq 0 ] && light="⚪" ;;
    *)       light="🟡" ;;
  esac

  # vitals_fmt_age vive en la librería, que aquí es opcional: sin ella el
  # semáforo sale sin el tiempo en vez de romper la línea.
  if [ "$VITALS_IDLE_TIME" = 1 ] && [ "$state" != working ] && [ -f "$sfile" ] &&
     type vitals_fmt_age >/dev/null 2>&1; then
    mt=$(stat -f %m "$sfile" 2>/dev/null)
    [ -n "$mt" ] && light="$light $(vitals_fmt_age $((now - mt)))"
  fi
  P_light="$light" T_light="$light"
fi

# ---- Reconciliación de las señales visuales de la ventana ----
# El hook las aplica en el momento del evento, pero eso deja huecos: una sesión
# que cambió de estado antes de instalar esta versión nunca se pintó, y si la
# escritura al terminal falla la ventana queda con el color que no toca.
# Aquí se compara cada refresco el estado real contra lo aplicado y se corrige.
# El fondo distingue los tres estados; el badge solo aparece en waiting, que es
# el único que necesita que sepas de qué proyecto se trata sin entrar.
if type vitals_bg_sync >/dev/null 2>&1; then
  [ "$VITALS_WINDOW_BG" = 1 ] && vitals_bg_sync "$state" "$state_dir/${session_id}.bg"
  if [ "$VITALS_BADGE" = 1 ]; then
    bmark="$state_dir/${session_id}.badge"
    if [ "$state" = waiting ] && [ ! -f "$bmark" ]; then
      vitals_badge_set "$VITALS_BADGE_TEXT
$(basename "$cwd")" && : >"$bmark"
    elif [ "$state" != waiting ] && [ -f "$bmark" ]; then
      vitals_badge_clear && rm -f "$bmark"
    fi
  fi
fi

# ---- Modelo ----
[ "$VITALS_MODEL" = 1 ] && P_model="${c_model}${model}${rst}" T_model="$model"

# ---- Contexto: barra + % usado, en tres niveles ----
# Menta por debajo de VITALS_CTX_WARN, durazno hasta VITALS_CTX_ALERT y, desde
# ahí, rojo negrita con ⚠. La barra dice de un vistazo lo que antes pedía leer
# dos números, y no lleva el "|" del texto viejo, que se confundía con los
# separadores. VITALS_CTX_BAR=0 devuelve ese texto.
# Las barras van precalculadas en un arreglo y no como recorte de una cadena:
# ${s:0:n} cuenta bytes o caracteres según el locale, y el de la statusline es
# el que herede de quien lanzó a Claude Code.
if [ "$VITALS_CTX" = 1 ]; then
  if [ "$remaining" != "-" ]; then
    printf -v remaining_int '%.0f' "$remaining"
    printf -v used_int '%.0f' "$used"
    if [ "$VITALS_CTX_BAR" = 1 ]; then
      bars=(▱▱▱▱▱▱▱▱▱▱ ▰▱▱▱▱▱▱▱▱▱ ▰▰▱▱▱▱▱▱▱▱ ▰▰▰▱▱▱▱▱▱▱ ▰▰▰▰▱▱▱▱▱▱ ▰▰▰▰▰▱▱▱▱▱
            ▰▰▰▰▰▰▱▱▱▱ ▰▰▰▰▰▰▰▱▱▱ ▰▰▰▰▰▰▰▰▱▱ ▰▰▰▰▰▰▰▰▰▱ ▰▰▰▰▰▰▰▰▰▰)
      # Hacia arriba: cualquier uso enciende ya una celda, y la barra solo
      # queda vacía con 0 %.
      cells=$(((used_int + 9) / 10))
      [ "$cells" -lt 0 ] && cells=0
      [ "$cells" -gt 10 ] && cells=10
      ctx_part="ctx ${bars[$cells]} ${used_int}%"
    else
      ctx_part="ctx ${used_int}% used | ${remaining_int}% left"
    fi
    ctx_short="ctx ${used_int}%"
    sl_level "$ctx_part" "$used_int" "$VITALS_CTX_WARN" "$VITALS_CTX_ALERT"
    P_ctx="$seg" T_ctx="$seg_t"
  else
    P_ctx="${c_ok}ctx --${rst}" T_ctx="ctx --"
  fi
fi

# ---- Costo de la sesión, y a qué ritmo va ----
# El ritmo es costo / duración de reloj de la sesión (cost.total_duration_ms).
# Por debajo de 5 minutos no se muestra: el cociente de dos números pequeños es
# ruido (un primer turno de $0.30 en 20 s saldría como "$54/h").
# Aritmética entera en centavos: $cost_part, $cents y $dur_ms vienen ya hechos
# de arriba ("Costo: formateo"), así que no hace falta ni bc ni otro campo de jq.
if [ "$VITALS_COST" = 1 ] && [ -n "$cost_part" ]; then
  if [ "$VITALS_COST_RATE" = 1 ] && [ "$dur_ms" -ge 300000 ] &&
     [ -n "$cents" ] && [ "${#cents}" -le 9 ]; then
    rate=$(((10#$cents * 3600000 + dur_ms / 2) / dur_ms))
    printf -v rate_txt '$%d.%02d' "$((rate / 100))" "$((rate % 100))"
    # Sin el ritmo, para cuando la línea no quepa.
    cost_base="$cost_part"
    cost_part+=" (${rate_txt}/h)"
  fi
  P_cost="${c_cost}${cost_part}${rst}" T_cost="$cost_part"
fi

# ---- Límites de uso: 5 h y 7 días (cuentas de suscripción) ----
# "5h 34% ↻1h20m  |  7d 41%": cuánto va gastado de cada ventana, en los mismos
# tres niveles que el contexto, y cuánto falta para que se reinicie. El semanal
# va compacto —sin cuenta atrás— hasta el umbral de aviso: "7d 72% ↻2d03h".
# Claude Code solo manda rate_limits con suscripción y después de la primera
# respuesta, y cada ventana puede faltar por su cuenta: sin su porcentaje no se
# muestra, que es mejor que un "5h --" permanente para quien usa la API.
# VITALS_LIMITS=0 apaga las dos; VITALS_LIMITS_WEEK=0, solo la semanal.
if [ "$VITALS_LIMITS" = 1 ]; then
  sl_limit 5h "$lim5_pct" "$lim5_reset" 1 lim5
  [ "$VITALS_LIMITS_WEEK" = 1 ] && sl_limit 7d "$lim7_pct" "$lim7_reset" 0 lim7
fi

# ---- Rama git + '*' si hay cambios sin commitear ----
# git status puede ser caro en repos grandes; se cachea por sesión unos segundos.
if [ "$VITALS_GIT" = 1 ] && [ -d "$cwd" ]; then
  gcache="$state_dir/${session_id}.git"
  git_part=""
  if [ -f "$gcache" ] && [ $((now - $(stat -f %m "$gcache" 2>/dev/null || echo 0))) -lt "$VITALS_GIT_CACHE_SECS" ]; then
    git_part=$(cat "$gcache")
  else
    branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
    if [ -n "$branch" ]; then
      dirty=""
      [ -n "$(git -C "$cwd" status --porcelain -uno 2>/dev/null | head -n 1)" ] && dirty="*"
      git_part="⎇ ${branch}${dirty}"
    fi
    mkdir -p "$state_dir" && printf '%s' "$git_part" >"$gcache"
  fi
  [ -n "$git_part" ] && P_git="${c_git}${git_part}${rst}" T_git="$git_part"
fi

# ---- tri-audit: fase actual de la auditoría 3-IA del workspace, si hay una ----
# STOP y el gate pre-deploy se resaltan porque esperan decisión humana.
if [ "$VITALS_AUDIT" = 1 ] && [ -d "$cwd" ] && type vitals_audit_badge >/dev/null 2>&1; then
  acache="$state_dir/${session_id}.audit"
  if [ -f "$acache" ] && [ $((now - $(stat -f %m "$acache" 2>/dev/null || echo 0))) -lt "$VITALS_AUDIT_CACHE_SECS" ]; then
    badge=$(cat "$acache")
  else
    badge=$(vitals_audit_badge "$cwd")
    mkdir -p "$state_dir" && printf '%s' "$badge" >"$acache"
  fi
  case "$badge" in
    "") : ;;
    STOP*)   T_audit="⚖ $badge"; P_audit=$'\033[1;31m'"$T_audit"$'\033[0m' ;;
    *gate*)  T_audit="⚖ $badge"; P_audit=$'\033[1;33m'"$T_audit"$'\033[0m' ;;
    OK)      T_audit="⚖ ✓"; P_audit="${c_audit}${T_audit}${rst}"; audit_ok=1 ;;
    *)       T_audit="⚖ $badge"; P_audit="${c_audit}${T_audit}${rst}" ;;
  esac
fi

# ---- Badge 3IA: salud de las cuentas de tri-audit (Claude/Codex/Gemini) ----
# La statusline NUNCA llama a las IAs: muestra el cache del último
# `vitals ai --live` y, si tiene más de VITALS_AI_TTL_HOURS, dispara un
# refresco en background (una sola vez, con candado compartido entre sesiones).
# Solo se lee la línea 1 del cache; las siguientes son el detalle de los fallos,
# que enseña `vitals ai`.
if [ "$VITALS_AI_BADGE" = 1 ] && [ -f "$libfile" ]; then
  ai_cache="$state_dir/ai-health"
  ai_line=""; ai_fails=""
  if [ -f "$ai_cache" ]; then
    read -r ai_line <"$ai_cache"
    for tok in $ai_line; do
      case "$tok" in *:OK:*) : ;; *) ai_fails+="${tok%%:*} " ;; esac
    done
  fi
  ai_ttl=$((VITALS_AI_TTL_HOURS * 3600))
  # Un cache CON fallos caduca antes. Un rojo tiene dos lecturas —la cuenta
  # está caída, o la sonda tropezó— y con un solo plazo de horas la segunda
  # se quedaba en pantalla tanto como la primera: una sonda fallida de claude
  # dejó "3IA ✗ claude" cinco horas con la cuenta sana. Un cache sano conserva
  # el plazo largo, así que esto no añade ni una llamada mientras todo va bien.
  # 0 lo desactiva. El `10#` evita que un "08" se lea como octal.
  case "$VITALS_AI_RETRY_MINUTES" in '' | *[!0-9]*) VITALS_AI_RETRY_MINUTES=15 ;; esac
  ai_retry=$((10#$VITALS_AI_RETRY_MINUTES * 60))
  if [ -n "$ai_fails" ] && [ "$ai_retry" -gt 0 ] && [ "$ai_retry" -lt "$ai_ttl" ]; then
    ai_ttl=$ai_retry
  fi
  ai_age=$((now - $(stat -f %m "$ai_cache" 2>/dev/null || echo 0)))
  if [ "$ai_age" -ge "$ai_ttl" ]; then
    lock="$state_dir/ai-refresh.lock"
    lock_age=$((now - $(stat -f %m "$lock" 2>/dev/null || echo 0)))
    # candado vencido (>10 min) = refresco anterior murió; se limpia
    [ -d "$lock" ] && [ "$lock_age" -gt 600 ] && rmdir "$lock" 2>/dev/null
    if mkdir "$lock" 2>/dev/null; then
      ( "$(dirname "$libfile")/vitals" ai --live >/dev/null 2>&1; rmdir "$lock" 2>/dev/null ) &
    fi
  fi
  if [ -f "$ai_cache" ]; then
    if [ -z "$ai_fails" ]; then
      T_ai="3IA ✓"; P_ai="${c_ai}${T_ai}${rst}"; ai_ok=1
    else
      T_ai="3IA ✗ ${ai_fails% }"; P_ai=$'\033[1;31m'"$T_ai"$'\033[0m'
    fi
  fi
fi

# ---- Remote Control: Claude Code exporta CLAUDE_CODE_BRIDGE_SESSION_ID a los
# subprocesos de la statusline solo mientras el bridge está conectado (v2.1.199+).
# CLAUDE_CODE_REMOTE_SESSION_ID es el equivalente en sesiones cloud.
if [ "$VITALS_RC" = 1 ] && { [ -n "$CLAUDE_CODE_BRIDGE_SESSION_ID" ] || [ -n "$CLAUDE_CODE_REMOTE_SESSION_ID" ]; }; then
  T_rc="📡 rc"; P_rc="${c_rc}${T_rc}${rst}"
fi

# ---- Telemetría al sidebar de herdr -----------------------------------------
# El reparto es limpio: herdr sabe dónde vive cada panel, y lo que pasa dentro
# solo lo sabe vitals. Contexto, costo y salud de las 3 IAs se publican por la
# puerta oficial de metadata, con TTL corto y sin caché.
# El TTL es la respuesta al criterio de que un panel muerto no congele datos
# viejos: se midió que con --ttl-ms 3000 los tokens están a t+1s y ya no están
# a t+5s. Y es también la razón de no cachear: el dato tiene que reescribirse
# más rápido de lo que caduca. Cuesta unos 5 ms, así que con catorce sesiones
# a una llamada por segundo son unos 70 ms/s repartidos entre todas.
# Va en segundo plano para que un socket lento no congele la statusline. El `&`
# no basta: el hijo hereda stdout/stderr y quien captura la salida de la
# statusline con $(...) sigue esperando el EOF de ese descriptor mientras el
# hijo lo tenga abierto. Por eso se le cierran los tres, igual que al refresco
# de `ai --live` de arriba. El fallo no se pierde por eso: vitals_herdr captura
# stderr por su cuenta y lo deja en herdr.log.
if [ "$VITALS_HERDR_METADATA" = 1 ] && type vitals_herdr >/dev/null 2>&1 &&
   vitals_in_herdr && [ -n "${HERDR_PANE_ID:-}" ]; then
  ctx_tok="--"
  [ "$remaining" != "-" ] && ctx_tok="$(printf '%.0f' "$remaining")% libre"
  cost_tok="--"
  [ "$cost" != "-" ] && cost_tok="$(printf '$%.2f' "$cost" 2>/dev/null)"
  # El mismo cache que alimenta el badge 3IA, leído aquí sin volver a llamar a
  # ninguna IA. Sin cache todavía, se publica "--": no se inventa un ✓.
  ia_tok="--"
  if [ -f "$state_dir/ai-health" ]; then
    read -r ia_line3 <"$state_dir/ai-health"
    # Se acumula, no se reasigna: con dos IAs caídas a la vez, reasignar sólo
    # publicaría la última y el sidebar mentiría por omisión.
    ia_fails3=""
    for tok3 in $ia_line3; do
      case "$tok3" in *:OK:*) : ;; *) ia_fails3+="${tok3%%:*} " ;; esac
    done
    ia_tok="✓"
    [ -n "$ia_fails3" ] && ia_tok="✗ ${ia_fails3% }"
  fi
  # El cache se escribe SIEMPRE, aunque la publicación falle: es lo que deja al
  # hook republicar estos valores cuando el panel esté de fondo y la statusline
  # ya no corra. Escribirlo no afirma que herdr los tenga; eso lo dice el log.
  vitals_tok_write "$state_dir/${session_id}.tok" "$ctx_tok" "$cost_tok" "$ia_tok"
  vitals_herdr_metadata "$state_dir/herdr.log" "$HERDR_PANE_ID" \
    "$ctx_tok" "$cost_tok" "$ia_tok" </dev/null >/dev/null 2>&1 &
fi

# ---- Armar la línea ----
# Con el separador ya pintado (o no) en $sep. Deja la línea en $out y su ancho
# visible, en columnas, en $out_w: los caracteres del texto plano de cada
# casilla, más 1 por cada símbolo de ancho doble. Los únicos dobles que pinta
# vitals son la luz del semáforo (🟢🔴🟡⚪) y el 📡, uno por casilla; ▰▱⎇⚖↻✓✗⚠
# ocupan una columna (East Asian Width "N" en Unicode). El ancho solo es exacto
# si ${#t} cuenta caracteres: de eso se ocupa sl_render.
sep_w=5
sl_put() { # $1 = pintado  $2 = texto plano  $3 = símbolos de ancho doble que lleva
  [ -n "$1" ] || return 0
  [ -n "$out" ] && { out+="$sep"; out_w=$((out_w + sep_w)); }
  out+="$1"
  out_w=$((out_w + ${#2} + $3))
}
sl_join() {
  out="" out_w=0
  sl_put "$P_light" "$T_light" 1
  sl_put "$P_model" "$T_model" 0
  sl_put "$P_ctx"   "$T_ctx"   0
  sl_put "$P_cost"  "$T_cost"  0
  sl_put "$P_lim5"  "$T_lim5"  0
  sl_put "$P_lim7"  "$T_lim7"  0
  sl_put "$P_git"   "$T_git"   0
  sl_put "$P_audit" "$T_audit" 0
  sl_put "$P_ai"    "$T_ai"    0
  sl_put "$P_rc"    "$T_rc"    1
}

# ---- Ajuste al ancho ----
# Claude Code corta por la derecha la línea que no cabe, y lo que se pierde es
# lo que haya al final, importe o no. Aquí se decide qué se pierde: mientras la
# línea no quepa en $fit_w se va degradando paso a paso, y se para en cuanto
# cabe. El orden va de lo que menos cuesta perder a lo que más:
#   1-3   los avisos de "todo bien", que no cambian nada de lo que vayas a
#         hacer: 📡 rc, 3IA ✓ (solo sano) y ⚖ ✓ (solo con la auditoría completa);
#   4-5   lo que no pierde ni un dato: separadores estrechos (" | ") y la barra
#         del contexto, que repite el porcentaje que tiene al lado;
#   6     el ritmo ($/h), que es un derivado del costo;
#   7-8   el semanal: primero su cuenta atrás y luego entero, pero entero solo
#         si está por debajo del aviso;
#   9     la cuenta atrás del de 5 h, también solo por debajo del aviso: con el
#         límite apretado, cuándo se reinicia es justo lo que hay que saber;
#   10-11 el modelo y, al final, la rama.
# Nunca se quita el semáforo ni un segmento en aviso o en alerta (contexto o
# límite altos, 3IA ✗, ⚖ STOP, ⚖ gate), ni el costo, ni la fase de una auditoría
# en curso. Si con todo eso la línea sigue sin caber, sale así y la corta Claude
# Code, como antes.
sl_fit() {
  local step
  for step in rc ai audit sep bar rate cd7 lim7 cd5 model git; do
    [ "$out_w" -le "$fit_w" ] && return 0
    case "$step" in
      rc)    [ -n "$P_rc" ] || continue; P_rc="" ;;
      ai)    [ "$ai_ok" = 1 ] || continue; P_ai="" ;;
      audit) [ "$audit_ok" = 1 ] || continue; P_audit="" ;;
      sep)   sep=" ${c_sep}|${rst} "; sep_w=3 ;;
      bar)
        [ -n "$ctx_short" ] || continue
        sl_level "$ctx_short" "$used_int" "$VITALS_CTX_WARN" "$VITALS_CTX_ALERT"
        P_ctx="$seg" T_ctx="$seg_t"
        ;;
      rate)  [ -n "$cost_base" ] || continue; P_cost="${c_cost}${cost_base}${rst}" T_cost="$cost_base" ;;
      cd7)
        [ "$L_lim7_cd" = 1 ] || continue
        sl_level "$L_lim7_short" "$L_lim7_pct" "$VITALS_LIMITS_WARN" "$VITALS_LIMITS_ALERT"
        P_lim7="$seg" T_lim7="$seg_t"
        ;;
      lim7)
        [ -n "$P_lim7" ] && [ "$L_lim7_pct" -lt "$VITALS_LIMITS_WARN" ] || continue
        P_lim7=""
        ;;
      cd5)
        [ "$L_lim5_cd" = 1 ] && [ "$L_lim5_pct" -lt "$VITALS_LIMITS_WARN" ] || continue
        sl_level "$L_lim5_short" "$L_lim5_pct" "$VITALS_LIMITS_WARN" "$VITALS_LIMITS_ALERT"
        P_lim5="$seg" T_lim5="$seg_t"
        ;;
      model) [ -n "$P_model" ] || continue; P_model="" ;;
      git)   [ -n "$P_git" ] || continue; P_git="" ;;
    esac
    sl_join
  done
}

# El ancho disponible, en $fit_w (0 = no se sabe, o no se ajusta). Claude Code
# le pasa a la statusline el ancho del terminal en COLUMNS —el del panel, dentro
# de un multiplexor— y recomienda dejar la línea cuatro columnas más corta, que
# son las del margen que él añade a los lados (documentación oficial,
# "Size output to the terminal"). `tput cols` y `stty size` no valen: son un
# proceso por refresco y además la statusline corre sin terminal. VITALS_WIDTH
# con un número manda sobre COLUMNS y se usa tal cual, sin restarle margen: es
# el ancho que la línea no debe pasar. Cualquier otra cosa en VITALS_WIDTH se
# ignora, y un COLUMNS ausente o que no es un número deja la línea como está.
fit_w=0
if [ "$VITALS_FIT" = 1 ]; then
  case "$VITALS_WIDTH" in
    '' | *[!0-9]* | ??????*)
      case "$sl_cols" in
        '' | *[!0-9]* | ??????*) : ;;
        *) fit_w=$((10#$sl_cols - 4)) ;;
      esac
      ;;
    *) fit_w=$((10#$VITALS_WIDTH)) ;;
  esac
  [ "$fit_w" -gt 0 ] || fit_w=0
fi

# ${#t} cuenta caracteres con un locale UTF-8 y bytes con "C" (lo que hay si
# quien lanzó a Claude Code no traía locale): un ▰ contaría 3 y la línea
# parecería más ancha de lo que es. Si el entorno no trae uno UTF-8 se fija
# aquí, solo para medir y solo dentro de esta función, como hace cmd_summary en
# `vitals`; no cambia ni un byte de lo que se imprime. Si ese locale no
# existiera en la máquina se contarían bytes y la línea se degradaría de más,
# que es el lado seguro.
# Sin salto de línea final.
sl_render() {
  if [ "$fit_w" -gt 0 ]; then
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
      *UTF-8* | *utf8* | *UTF8* | *utf-8*) : ;;
      *) local LC_ALL=en_US.UTF-8 ;;
    esac
    sl_join
    sl_fit
  else
    sl_join
  fi
  printf '%s' "$out"
}
sl_render
