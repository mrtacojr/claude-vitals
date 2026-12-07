# shellcheck shell=bash
# tests/harness.sh — jaula de pruebas de claude-vitals. Se carga con `source`.
#
# Probar `vitals go` ya interrumpió DOS veces al usuario: la prueba alcanzó el
# herdr real y enfocó un panel donde había una persona trabajando. Las dos
# veces estaba prohibido por escrito; la lección es que la prohibición no
# protege y el aislamiento tiene que ser estructural. Este harness monta la
# mitad del mecanismo (el entorno); la otra mitad vive en el código de
# producción (VITALS_JAIL en vitals_herdr_to y vitals_osascript), que rechaza
# con rc 97 cualquier binario o socket resuelto fuera de la jaula, venga por
# la vía que venga. tests/test-jaula.sh demuestra ruta por ruta que una prueba
# mal escrita FALLA en vez de tocar el herdr o el escritorio del usuario.
#
# Qué monta vt_mkjail:
#   $VT_JAIL/bin/herdr      doble: registra cada llamada en herdr-calls.log y
#                           responde el JSON que la prueba dejó en fakes/
#   $VT_JAIL/bin/osascript  doble: registra en osascript-calls.log; nunca toca
#                           el escritorio
#   $VT_JAIL/home           HOME propio (el glob ~/.config/herdr no ve nada)
#   $VT_JAIL/claude         CLAUDE_CONFIG_DIR propio (vitals-state aislado:
#                           JAMÁS se escribe el de verdad desde una prueba)
# y exporta el entorno para que las vías "legítimas" apunten a los dobles.

# Raíz del repo: el harness vive en tests/, los scripts un nivel arriba.
export vt_root; vt_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export vt_real_home; vt_real_home="$HOME"

vt_fail=0

# Ninguna tanda lee del stdin de quien la lanza: todo lo que un script bajo
# prueba recibe por stdin se lo pasa la propia prueba, con un pipe o un
# heredoc. Un stdin heredado solo puede estorbar —cualquier doble o programa
# que lo lea se queda esperando un EOF que un socket no da nunca—, así que se
# cierra aquí, una vez, para todas las tandas y para todo lo que lancen. En un
# shell interactivo no se toca: ahí `exec </dev/null` cerraría la sesión de
# quien hizo `source` de este archivo a mano.
case "$-" in
  *i*) ;;
  *)   exec </dev/null ;;
esac

vt_mkjail() {
  # jq no vive en /usr/bin en todos los macOS (suele ser de Homebrew): su
  # directorio se calcula ANTES de recortar el PATH, o la jaula se quedaría
  # sin la herramienta que el propio código exige. Queda en VT_JQDIR para las
  # pruebas que recortan el PATH todavía más.
  VT_JQDIR=""
  command -v jq >/dev/null 2>&1 && VT_JQDIR=$(dirname "$(command -v jq)")

  VT_JAIL=$(mktemp -d "${TMPDIR:-/tmp}/vitals-jaula.XXXXXX") || return 1
  mkdir -p "$VT_JAIL/bin" "$VT_JAIL/home" "$VT_JAIL/claude/vitals-state" \
           "$VT_JAIL/fakes" "$VT_JAIL/proj"

  cat >"$VT_JAIL/bin/herdr" <<'SH'
#!/usr/bin/env bash
# Doble de herdr: registra la invocación y responde el JSON preparado por la
# prueba. No conecta con nada.
jail="${VITALS_JAIL:?el doble de herdr solo corre dentro de la jaula}"
printf '%s\n' "$*" >>"$jail/herdr-calls.log"
case "${1:-} ${2:-}" in
  "agent list")        cat "$jail/fakes/agent-list.json"   2>/dev/null || exit 1 ;;
  "pane list")         cat "$jail/fakes/pane-list.json"    2>/dev/null || exit 1 ;;
  "pane process-info") cat "$jail/fakes/process-info.json" 2>/dev/null || exit 1 ;;
  "pane get")          cat "$jail/fakes/pane-get.json"     2>/dev/null || exit 1 ;;
  *) exit 0 ;;
esac
SH
  chmod +x "$VT_JAIL/bin/herdr"

  cat >"$VT_JAIL/bin/osascript" <<'SH'
#!/usr/bin/env bash
# Doble de osascript: registra el comando construido —que es lo que se
# verifica— y jamás toca el escritorio ni roba el foco.
jail="${VITALS_JAIL:?el doble de osascript solo corre dentro de la jaula}"
{ printf 'osascript'; printf ' %q' "$@"; printf '\n'; } >>"$jail/osascript-calls.log"
# El stdin se lee SOLO cuando el script viene por ahí, que osascript lo pide
# con `-` como primer argumento (`osascript - args <<'OSA'`, como hace
# focus_iterm_session). Antes se leía siempre que el stdin no fuera una
# terminal, y con `-e` el código real no manda nada: el doble heredaba el stdin
# de quien lanzó las pruebas, y si ese era un socket que nunca da EOF, el `cat`
# no volvía (medido: test-jaula colgado 5 minutos en `vitals go w9:p2`). El
# osascript de verdad tampoco toca su stdin cuando recibe `-e`.
case "${1:-}" in
  -) cat >>"$jail/osascript-calls.log" ;;
esac
printf 'ok'
SH
  chmod +x "$VT_JAIL/bin/osascript"

  export VITALS_JAIL="$VT_JAIL"
  export HOME="$VT_JAIL/home"
  export CLAUDE_CONFIG_DIR="$VT_JAIL/claude"
  export HERDR_ENV=1
  export HERDR_PANE_ID="w9:p0"
  export HERDR_BIN_PATH="$VT_JAIL/bin/herdr"
  export HERDR_SOCKET_PATH="$VT_JAIL/herdr.sock"
  export PATH="$VT_JAIL/bin:/usr/bin:/bin${VT_JQDIR:+:$VT_JQDIR}"
  export ITERM_SESSION_ID=""
  export TERM_PROGRAM=""
  # Sin notificaciones ni chequeo de IAs: una prueba no dispara osascript real
  # (eso lo garantiza la jaula) y tampoco gasta una llamada a las 3 IAs.
  export VITALS_NOTIFY=0
  export VITALS_AI_BADGE=0
  # Los valores que el entorno del que corre las pruebas pudiera traer no
  # deben decidir qué se prueba: se fijan los que el harness asume.
  export VITALS_HERDR_RECONCILE=1
  export VITALS_HERDR_REPORT=1
  export VITALS_HERDR_METADATA=1
  unset VITALS_HERDR_AGENT VITALS_HERDR_TIMEOUT_S VITALS_HERDR_RECONCILE_BUDGET_S
}

vt_rmjail() {
  [ -n "${VT_JAIL:-}" ] && rm -rf "$VT_JAIL"
  VT_JAIL=""
}

# Canario: un ejecutable FUERA de la jaula que hace las veces del herdr real.
# Si algo lo ejecuta, deja canario.log — y esa es la medición que ninguna
# prueba de la trampa debe producir.
vt_mkcanary() {
  VT_CANARY_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vitals-canario.XXXXXX") || return 1
  cat >"$VT_CANARY_DIR/herdr" <<'SH'
#!/usr/bin/env bash
echo "EJECUTADO: $*" >>"${0%/*}/canario.log"
SH
  chmod +x "$VT_CANARY_DIR/herdr"
}

vt_rmcanary() {
  [ -n "${VT_CANARY_DIR:-}" ] && rm -rf "$VT_CANARY_DIR"
  VT_CANARY_DIR=""
}

# ---- archivos de estado ------------------------------------------------------

vt_state_dir() { printf '%s' "$CLAUDE_CONFIG_DIR/vitals-state"; }

# Formato viejo (4 líneas, sin marca): lo que dejó la versión con el defecto.
vt_state_legacy() { # $1=session_id $2=estado $3=cwd $4=identidad $5=pid
  printf '%s\n%s\n%s\n%s\n' "$2" "$3" "$4" "$5" >"$(vt_state_dir)/$1"
}

# Formato vigente (5 líneas, marca v2).
vt_state_v2() { # $1=session_id $2=estado $3=cwd $4=identidad $5=pid
  printf '%s\n%s\n%s\n%s\nv2\n' "$2" "$3" "$4" "$5" >"$(vt_state_dir)/$1"
}

vt_sidecar() { # $1=session_id $2=socket $3=app $4=binario
  printf '%s\n%s\n%s\n' "$2" "$3" "$4" >"$(vt_state_dir)/$1.herdr"
}

# ---- aserciones --------------------------------------------------------------

vt_ok()  { printf '  ok    %s\n' "$1"; }
vt_bad() { printf '  FALLA %s\n' "$1"; vt_fail=1; }

vt_assert_eq() { # $1=descripción $2=esperado $3=obtenido
  if [ "$2" = "$3" ]; then vt_ok "$1"
  else vt_bad "$1 — esperado [$2], obtenido [$3]"; fi
}

vt_assert_contains() { # $1=descripción $2=aguja $3=pajar
  case "$3" in
    *"$2"*) vt_ok "$1" ;;
    *)      vt_bad "$1 — no aparece [$2] en [$3]" ;;
  esac
}

vt_assert_not_contains() { # $1=descripción $2=aguja $3=pajar
  case "$3" in
    *"$2"*) vt_bad "$1 — aparece [$2] en [$3]" ;;
    *)      vt_ok "$1" ;;
  esac
}

# El canario callado es la prueba de que nada fuera de la jaula se ejecutó.
vt_assert_canary_quiet() { # $1=descripción
  if [ -e "${VT_CANARY_DIR:-}/canario.log" ]; then
    vt_bad "$1 — el canario SE EJECUTÓ: $(cat "$VT_CANARY_DIR/canario.log")"
  else
    vt_ok "$1"
  fi
}

vt_summary() { # $1 = nombre de la tanda
  if [ "$vt_fail" -eq 0 ]; then
    printf '%s: todo en orden\n' "$1"
  else
    printf '%s: HAY FALLAS\n' "$1"
  fi
  return "$vt_fail"
}
