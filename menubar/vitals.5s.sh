#!/usr/bin/env bash
# <bitbar.title>claude-vitals</bitbar.title>
# <bitbar.version>1.0</bitbar.version>
# <bitbar.author>claude-vitals</bitbar.author>
# <bitbar.desc>Sesiones de Claude Code en la barra de menú: cuántas te esperan y salto de un clic.</bitbar.desc>
# <bitbar.dependencies>bash,claude-vitals</bitbar.dependencies>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
#
# Ítem de barra de menú para claude-vitals: siempre visible, sin entrar a
# Mission Control. El título dice si algo te espera; el desplegable lista las
# sesiones y al hacer clic en una salta a su ventana.
#
# Instalación: enlázalo a la carpeta de plugins de SwiftBar, p.ej.
#   ln -sf "$(pwd)/menubar/vitals.5s.sh" ~/.swiftbar/vitals.5s.sh

# El plugin vive enlazado desde la carpeta de SwiftBar. Un enlace relativo se
# resuelve contra el directorio del enlace, no contra el cwd: SwiftBar no
# promete desde dónde lanza el plugin.
self="$0"
if [ -L "$self" ]; then
  link=$(readlink "$self")
  case "$link" in
    /*) self="$link" ;;
    *)  self="$(dirname "$self")/$link" ;;
  esac
fi
root=$(cd "$(dirname "$self")/.." 2>/dev/null && pwd)
VITALS="$root/vitals"

# La librería se carga solo por vitals_fmt_age, que antes estaba copiada aquí.
# Cargarla es seguro en el entorno mínimo de SwiftBar: el archivo solo define
# funciones y una constante, no ejecuta nada ni depende del PATH. Y no añade un
# modo de fallo nuevo: `vitals` ya se niega a correr sin ella, así que una
# instalación a la que le falte dejaba la barra diciendo «Sin sesiones» —que es
# mentira— y ahora lo dice. Sale con 0 a propósito: un plugin que sale con
# error hace que SwiftBar pinte su propio aviso genérico encima de este.
libfile="$root/vitals-lib.sh"
# shellcheck source=/dev/null
[ -n "$root" ] && [ -f "$libfile" ] && . "$libfile"
if ! type vitals_fmt_age >/dev/null 2>&1; then
  echo "⚠ vitals | color=red"
  echo "---"
  echo "claude-vitals: no puedo cargar vitals-lib.sh"
  echo "Lo busqué en: ${libfile} | size=11 color=gray"
  echo "Refrescar | refresh=true"
  exit 0
fi

# Se cambia el tabulador por 0x1F antes de leer: `read` con IFS=tab colapsa
# tabuladores seguidos, así que una sesión sin badge de auditoría (o sin
# identidad, escrita por una versión anterior) desplazaba las columnas y el
# renglón acababa apuntando a la sesión equivocada.
rows=$("$VITALS" --porcelain 2>/dev/null | tr '\t' '\037')

if [ -z "$rows" ]; then
  echo "◦"
  echo "---"
  echo "Sin sesiones de Claude Code activas"
  exit 0
fi

waiting=0 working=0 idle=0
while IFS=$'\037' read -r state _ _ _ _; do
  case "$state" in
    waiting) waiting=$((waiting + 1)) ;;
    working) working=$((working + 1)) ;;
    *)       idle=$((idle + 1)) ;;
  esac
done <<<"$rows"

# El título es lo único visible sin desplegar, así que solo lleva el dato que
# exige acción: cuántas sesiones te esperan. Sin ninguna, muestra las que
# trabajan, y si tampoco hay, un punto discreto.
if [ "$waiting" -gt 0 ]; then
  echo "🔴 $waiting | color=red"
elif [ "$working" -gt 0 ]; then
  echo "🟢 $working"
else
  echo "◦"
fi

echo "---"

# La 4ª columna es la identidad de la sesión: un pane_id de herdr (w2:p3) o un
# UUID de iTerm2. Aquí no se distingue a propósito —se devuelve tal cual a
# `vitals go`, que sabe llevar cada una por su puerta: `herdr agent focus` para
# un panel, AppleScript para una ventana—. Así el plugin sirve a la vez a las
# sesiones que viven dentro de herdr y a las que no.
while IFS=$'\037' read -r state proj secs uuid badge; do
  case "$state" in
    waiting) icon="🔴"; color="red" ;;
    working) icon="🟢"; color="" ;;
    *)       icon="🟡"; color="" ;;
  esac
  label="$icon $proj · $(vitals_fmt_age "$secs")"
  # mismo criterio que el CLI: "OK" es una iteración de tri-audit completa
  case "$badge" in
    "") : ;;
    OK) label="$label · ⚖ ✓" ;;
    *)  label="$label · ⚖ $badge" ;;
  esac
  # param2 va entrecomillado: un pane_id lleva ':' y SwiftBar corta el
  # argumento en el primer espacio si no se le pone comillas.
  line="$label | bash=\"$VITALS\" param1=go param2=\"$uuid\" terminal=false refresh=true"
  [ -n "$color" ] && line="$line color=$color"
  echo "$line"
done <<<"$rows"

echo "---"
echo "$working trabajando · $waiting esperándote · $idle detenidas | size=11 color=gray"
echo "Refrescar | refresh=true"
