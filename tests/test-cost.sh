#!/usr/bin/env bash
# shellcheck disable=SC2154  # vt_root lo define harness.sh
# tests/test-cost.sh — `vitals cost`: el lector del historial de costo.
#
# La statusline escribe $CLAUDE_CONFIG_DIR/vitals-cost/<session_id>; aquí solo
# se prueba al que lee. El formato es un contrato entre los dos (está en la
# cabecera de la sección "vitals cost" de `vitals`), así que los archivos de
# estas pruebas se escriben a mano, tal como los dejaría el escritor.
#
# Lo que esto vigila, por orden:
#   A  sin datos: directorio inexistente o vacío → mensaje que lo explica, rc 0
#   B  --porcelain: formato exacto, sesiones del mismo cwd sumadas, cwd con
#      espacios, y todo lo que no es un archivo de sesión v1, ignorado
#   C  la tabla: cortes de hoy / 7 / 30 días, orden, TOTAL, tocayos sin
#      mezclar, nombre largo recortado, también con locale "C"
#   D  --days: los últimos 14 días, con sus huecos
#   E  <proyecto>: subcadena sin distinguir mayúsculas
#   F  --prune: borra solo las sesiones viejas, y solo sesiones
#   G  la nota del estimado sale en toda salida humana y nunca en --porcelain
#
# Las fechas se generan relativas a hoy con `date -v`, igual que hará quien
# use esto; una corrida que cruce la medianoche puede fallar una vez.

set -u
cd "$(dirname "$0")" || exit 1
# shellcheck source=/dev/null
. ./harness.sh

tab=$(printf '\t')
nota="Costo ESTIMADO a precio de lista de la API"
hace() { date -v-"$1"d +%Y-%m-%d; }
# Un archivo de sesión como lo deja el escritor: $1 = id, $2 = cwd, y luego
# pares "días_atrás cents".
sesion() {
  local f="$cdir/$1" cwd="$2"
  shift 2
  printf 'v1\n%s\n0\n' "$cwd" >"$f"
  while [ $# -ge 2 ]; do
    printf '%s\t%s\n' "$(hace "$1")" "$2" >>"$f"
    shift 2
  done
}
fila() { printf '%s\n' "$1" | grep -F -- "$2" | head -n 1 | tr -s ' '; }

# ---- A: sin datos ------------------------------------------------------------
vt_mkjail
cdir="$CLAUDE_CONFIG_DIR/vitals-cost"
for caso in "sin directorio" "directorio vacío"; do
  [ "$caso" = "directorio vacío" ] && mkdir -p "$cdir"
  for arg in "" --days apollo; do
    # shellcheck disable=SC2086  # $arg vacío = sin argumento
    out=$("$vt_root/vitals" cost $arg 2>&1); rc=$?
    vt_assert_eq       "A: $caso, cost $arg: sale con 0" "0" "$rc"
    vt_assert_contains "A: ...dice que aún no hay datos" "Todavía no hay costo registrado" "$out"
    vt_assert_contains "A: ...y que no los hay de antes de instalar esta versión" \
      "desde que se instaló esta versión" "$out"
    vt_assert_contains "A: ...con la nota del estimado" "$nota" "$out"
  done
  out=$("$vt_root/vitals" cost --porcelain 2>&1); rc=$?
  vt_assert_eq "A: $caso, --porcelain: nada, ni un error, y rc 0" "0|" "$rc|$out"
  out=$("$vt_root/vitals" cost --prune 2>&1); rc=$?
  vt_assert_eq "A: $caso, --prune: nada que borrar y rc 0" "0" "$rc"
  vt_assert_contains "A: ...y lo dice" "Nada que borrar" "$out"
done
vt_rmjail

# ---- datos para B..G ---------------------------------------------------------
vt_mkjail
cdir="$CLAUDE_CONFIG_DIR/vitals-cost"
mkdir -p "$cdir"
p_apollo="$HOME/code/apollo"
p_esp="$HOME/code/Reportes. DataOffice."
p_doc_a="$HOME/nxt/Documents"
p_doc_b="$HOME/personal/Documents"
p_largo="/srv/Reclutamiento - Gerente AI Automations"
p_viejo="/srv/viejo"

# apollo: dos sesiones del mismo cwd (una con barra final). Hoy 250+77, hace 3
# días 1234, hace 6 días 100 (último día dentro de los 7), hace 7 días 1000
# (primero fuera), hace 29 días 10 (último dentro de los 30), hace 30 días 5000
# (primero fuera).
sesion a1 "$p_apollo"  30 5000  7 1000  3 1234  0 250
sesion a2 "$p_apollo/" 29 10    6 100   0 77
sesion e1 "$p_esp"     1 300
sesion d1 "$p_doc_a"   2 4500
sesion d2 "$p_doc_b"   2 40    0 5
sesion l1 "$p_largo"   20 123456
sesion v1 "$p_viejo"   500 50
# Lo que comparte directorio y NO es una sesión v1 legible. Nada de esto debe
# sumar ni dar error:
printf 'v2\n%s\n0\n%s\t999999\n' "$p_apollo" "$(hace 0)" >"$cdir/otra-version"
: >"$cdir/vacio"
printf 'v1\n' >"$cdir/solo-version"
printf 'v1\n%s' "$p_apollo" >"$cdir/a-medias"                    # sin días todavía
printf 'v1\nruta/relativa\n0\n%s\t999999\n' "$(hace 0)" >"$cdir/sin-cwd"
printf 'basura\n' >"$cdir/basura"
cp "$cdir/a1" "$cdir/a1.tmp.X3kQ9"                               # temporal del escritor, ya completo
cp "$cdir/a1" "$cdir/.a1.swp"
mkdir "$cdir/un-directorio"
# Líneas de día mal formadas dentro de una sesión buena: solo cuenta la buena.
{
  printf 'v1\n%s\n0\n' "$p_esp"
  printf '%s\t200\n' "$(hace 1)"
  printf 'no es un día\n'
  printf '%s 999999\n' "$(hace 1)"          # espacio en vez de tabulador
  printf '%s\t12x\n' "$(hace 1)"
  printf '%s\t-5\n' "$(hace 1)"
  printf '2026-13-45\t999999\n'
  printf '%s\t999999\textra\n' "$(hace 1)"
  printf '%s\t0\n' "$(hace 4)"              # día sin gasto: no es una fila
  printf '%s' "$(hace 0)"                   # última línea cortada a media escritura
} >"$cdir/e2"

# ---- B: --porcelain ----------------------------------------------------------
porc=$("$vt_root/vitals" cost --porcelain 2>&1); rc=$?
vt_assert_eq "B: --porcelain sale con 0" "0" "$rc"
vt_assert_eq "B: tres campos en TODAS las líneas" "" \
  "$(printf '%s\n' "$porc" | awk -F'\t' 'NF != 3 {print NF ": " $0}')"
vt_assert_eq "B: fecha AAAA-MM-DD, cents entero y cwd absoluto en cada línea" "" \
  "$(printf '%s\n' "$porc" | grep -Ev "^[0-9]{4}-[0-9]{2}-[0-9]{2}${tab}[0-9]+${tab}/")"
vt_assert_eq "B: una línea por (día, cwd): 12" "12" "$(printf '%s\n' "$porc" | wc -l | tr -d ' ')"
vt_assert_eq "B: ordenado por fecha y luego por cwd" "$porc" \
  "$(printf '%s\n' "$porc" | LC_ALL=C sort -t "$tab" -k1,1 -k3)"
vt_assert_contains "B: dos sesiones del mismo cwd el mismo día se suman (250+77)" \
  "$(hace 0)${tab}327${tab}$p_apollo" "$porc"
vt_assert_not_contains "B: ...y la barra final del cwd no hace otro proyecto" "$p_apollo/" "$porc"
vt_assert_contains "B: cwd con espacios, entero; líneas malas ignoradas (300+200)" \
  "$(hace 1)${tab}500${tab}$p_esp" "$porc"
vt_assert_not_contains "B: nada de lo corrupto, temporal o de otra versión suma" "999999" "$porc"
vt_assert_eq "B: el temporal completo del escritor no duplica la sesión" \
  "$(hace 3)${tab}1234${tab}$p_apollo" "$(printf '%s\n' "$porc" | grep "^$(hace 3)")"
vt_assert_not_contains "B: un día con 0 cents no es una fila" "$(hace 4)" "$porc"
vt_assert_contains "B: los tocayos van cada uno con su cwd" \
  "$(hace 2)${tab}4500${tab}$p_doc_a" "$porc"
vt_assert_contains "B: ...sin mezclarse" "$(hace 2)${tab}40${tab}$p_doc_b" "$porc"
vt_assert_not_contains "B: --porcelain no lleva la nota" "ESTIMADO" "$porc"
err=$("$vt_root/vitals" cost --porcelain 2>&1 >/dev/null)
vt_assert_eq "B: y nada por stderr, ni con un directorio y basura al lado" "" "$err"

# ---- C: la tabla -------------------------------------------------------------
# Cada fila se compara con sus espacios colapsados: aquí importan las cifras,
# no el ancho de las columnas, que tiene su propia prueba más abajo.
#   apollo   hoy 327 · 7d 327+1234+100 = 1661 · 30d 1661+1000+10 = 2671 · total 7671
#   Reportes hoy —   · 7d 500 · 30d 500 · total 500
#   nxt/Doc  hoy —   · 7d 4500 · …
#   pers/Doc hoy 5   · 7d 45 · …
#   largo    solo 30d · viejo solo total
for loc in es_MX.UTF-8 C; do
  tabla=$(LC_ALL="$loc" LANG="$loc" "$vt_root/vitals" cost 2>&1); rc=$?
  vt_assert_eq "C[$loc]: vitals cost sale con 0" "0" "$rc"
  vt_assert_eq "C[$loc]: cabecera con las cuatro columnas" \
    "PROYECTO hoy 7 días 30 días total" "$(fila "$tabla" PROYECTO)"
  vt_assert_eq "C[$loc]: cortes de hoy / 7 / 30 días (6 y 29 días atrás dentro, 7 y 30 fuera)" \
    "apollo \$3.27 \$16.61 \$26.71 \$76.71" "$(fila "$tabla" apollo)"
  vt_assert_eq "C[$loc]: un periodo sin gasto es una raya; cwd con espacios" \
    "Reportes. DataOffice. — \$5.00 \$5.00 \$5.00" "$(fila "$tabla" Reportes)"
  vt_assert_eq "C[$loc]: dos cwd con el mismo basename, cada uno con su padre" \
    "nxt/Documents — \$45.00 \$45.00 \$45.00" "$(fila "$tabla" nxt/Documents)"
  vt_assert_eq "C[$loc]: ...y sin sumarse" \
    "personal/Documents \$0.05 \$0.45 \$0.45 \$0.45" "$(fila "$tabla" personal/Documents)"
  vt_assert_eq "C[$loc]: no queda ninguna fila 'Documents' a secas" "" \
    "$(printf '%s\n' "$tabla" | grep '^Documents')"
  vt_assert_eq "C[$loc]: nombre largo recortado con … y gasto solo en 30 días" \
    "Reclutamiento - Gerente AI … — — \$1234.56 \$1234.56" "$(fila "$tabla" Reclutamiento)"
  vt_assert_eq "C[$loc]: lo de hace 500 días solo cuenta en el total" \
    "viejo — — — \$0.50" "$(fila "$tabla" viejo)"
  vt_assert_eq "C[$loc]: fila de TOTAL" \
    "TOTAL \$3.32 \$67.06 \$1311.72 \$1362.22" "$(fila "$tabla" TOTAL)"
  vt_assert_eq "C[$loc]: ordenada por gasto de 7 días, de más a menos" \
    "nxt/Documents apollo Reportes. personal/Documents Reclutamiento viejo TOTAL " \
    "$(printf '%s\n' "$tabla" | awk '/^PROYECTO/ {on = 1; next} on && NF {printf "%s ", $1} /^TOTAL/ {exit}')"
  vt_assert_contains "C[$loc]: las columnas se alinean por caracteres (… y — incluidos)" \
    "Reclutamiento - Gerente AI …          —          —   \$1234.56   \$1234.56" "$tabla"
  vt_assert_contains "C[$loc]: ...igual que la cabecera, con sus acentos" \
    "PROYECTO                            hoy     7 días    30 días      total" "$tabla"
  vt_assert_contains "C[$loc]: la nota del estimado" "$nota" "$tabla"
done

# Tocayos que comparten también el padre: se distinguen por la ruta con ~.
sesion t1 "$HOME/a/x/gemelo" 0 100
sesion t2 "$HOME/b/x/gemelo" 0 200
tabla=$("$vt_root/vitals" cost 2>&1)
virg="~"   # en una variable: aquí la virgulilla es texto, no una ruta a expandir
vt_assert_eq "C: mismo padre y mismo basename → ruta abreviada con ~" \
  "$virg/a/x/gemelo \$1.00 \$1.00 \$1.00 \$1.00" "$(fila "$tabla" "$virg/a/x/gemelo")"
vt_assert_eq "C: ...las dos, sin sumarse" \
  "$virg/b/x/gemelo \$2.00 \$2.00 \$2.00 \$2.00" "$(fila "$tabla" "$virg/b/x/gemelo")"
rm -f "$cdir/t1" "$cdir/t2"

# ---- D: --days ---------------------------------------------------------------
dias=$("$vt_root/vitals" cost --days 2>&1); rc=$?
vt_assert_eq "D: --days sale con 0" "0" "$rc"
vt_assert_eq "D: 14 líneas de día, de hace 13 días a hoy" "14|$(hace 13)|$(hace 0)" \
  "$(printf '%s\n' "$dias" | grep -c '^20[0-9][0-9]-')|$(printf '%s\n' "$dias" | grep '^20' | head -n 1 | cut -c1-10)|$(printf '%s\n' "$dias" | grep '^20' | tail -n 1 | cut -c1-10)"
vt_assert_contains "D: el día suma todos los proyectos (hace 2 días: 4500+40)" \
  "$(hace 2) " "$dias"
vt_assert_eq "D: ...con su importe" "\$45.40" "$(fila "$dias" "$(hace 2)" | cut -d' ' -f3)"
vt_assert_eq "D: hoy: 327+5" "\$3.32" "$(fila "$dias" "$(hace 0)" | cut -d' ' -f3)"
vt_assert_eq "D: un día sin gasto sale igual, con una raya y sin barra" "—" \
  "$(fila "$dias" "$(hace 5)" | cut -d' ' -f3-)"
vt_assert_eq "D: el día más caro lleva la barra entera (30) y los demás, proporcional" "30|2" \
  "$(fila "$dias" "$(hace 2)" | grep -o '█' | wc -l | tr -d ' ')|$(fila "$dias" "$(hace 0)" | grep -o '█' | wc -l | tr -d ' ')"
vt_assert_eq "D: el día de la semana es el de verdad" \
  "$(LC_ALL=C date -v-2d +%u)" \
  "$(fila "$dias" "$(hace 2)" | awk '{ split("lun mar mié jue vie sáb dom", d, " "); for (i = 1; i <= 7; i++) if (d[i] == $2) print i }')"
vt_assert_eq "D: total de los 14 días (lo de hace 20, 29, 30 y 500 queda fuera)" \
  "total \$77.06" "$(fila "$dias" total)"
vt_assert_contains "D: la nota del estimado" "$nota" "$dias"

# ---- E: <proyecto> -----------------------------------------------------------
det=$("$vt_root/vitals" cost APOL 2>&1); rc=$?
vt_assert_eq       "E: cost <proyecto> sale con 0" "0" "$rc"
vt_assert_contains "E: subcadena sin distinguir mayúsculas; cabecera con la ruta abreviada" \
  "apollo — ~/code/apollo" "$det"
vt_assert_eq "E: una línea por día con gasto, en orden cronológico" \
  "$(hace 30) $(hace 29) $(hace 7) $(hace 6) $(hace 3) $(hace 0) " \
  "$(printf '%s\n' "$det" | awk '$1 ~ /^20[0-9][0-9]-/ {printf "%s ", $1}')"
vt_assert_eq "E: el día suma las sesiones del proyecto" "\$3.27" \
  "$(fila "$det" "$(hace 0)" | cut -d' ' -f4)"
vt_assert_eq "E: total del proyecto y cuántos días" "total \$76.71 (6 días con gasto)" \
  "$(fila "$det" total | sed 's/^ //')"
vt_assert_not_contains "E: sin filas de otros proyectos" "Documents" "$det"
vt_assert_contains "E: la nota del estimado" "$nota" "$det"

det=$("$vt_root/vitals" cost "dataoffice" 2>&1)
vt_assert_contains "E: proyecto con espacios en el cwd" \
  "Reportes. DataOffice. — ~/code/Reportes. DataOffice." "$det"
det=$("$vt_root/vitals" cost documents 2>&1)
vt_assert_contains "E: si coinciden dos tocayos salen los dos, separados" "nxt/Documents — ~/nxt/Documents" "$det"
vt_assert_contains "E: ...cada uno con su bloque" "personal/Documents — ~/personal/Documents" "$det"
det=$("$vt_root/vitals" cost nxt/doc 2>&1)
vt_assert_not_contains "E: y el padre sirve para quedarse con uno" "personal" "$det"
out=$("$vt_root/vitals" cost no-existe 2>&1); rc=$?
vt_assert_eq "E: sin coincidencias: lo dice y sale con 1" \
  "1|Ningún proyecto con costo registrado coincide con 'no-existe'." "$rc|$out"
out=$("$vt_root/vitals" cost --inventada 2>/dev/null); rc=$?
vt_assert_eq "E: una opción desconocida no se toma por un proyecto: código 2, nada por stdout" \
  "2|" "$rc|$out"

# ---- F: --prune --------------------------------------------------------------
antes=$(find "$cdir" -mindepth 1 | LC_ALL=C sort)
for malo in 0 abc 1.5; do
  out=$("$vt_root/vitals" cost --prune "$malo" 2>/dev/null); rc=$?
  vt_assert_eq "F: --prune '$malo': código 2 y no borra nada" "2||$antes" \
    "$rc|$out|$(find "$cdir" -mindepth 1 | LC_ALL=C sort)"
done
"$vt_root/vitals" cost >/dev/null 2>&1; "$vt_root/vitals" cost --days >/dev/null 2>&1
"$vt_root/vitals" cost apollo >/dev/null 2>&1; "$vt_root/vitals" cost --porcelain >/dev/null 2>&1
vt_assert_eq "F: ninguna otra forma de vitals cost borra nada" "$antes" \
  "$(find "$cdir" -mindepth 1 | LC_ALL=C sort)"

out=$("$vt_root/vitals" cost --prune 600 2>&1); rc=$?
vt_assert_eq "F: con un plazo más largo que el dato más viejo, no borra nada" "0|$antes" \
  "$rc|$(find "$cdir" -mindepth 1 | LC_ALL=C sort)"
vt_assert_contains "F: ...y lo dice" "Nada que borrar" "$out"

# Una sesión cuyo ÚLTIMO día es reciente no se borra aunque empezara hace mucho.
sesion v2 "$p_viejo" 900 10 450 20 5 30
sesion v3 "$p_viejo" 401 10
sesion v4 "$p_viejo" 400 10
antes=$(find "$cdir" -mindepth 1 | LC_ALL=C sort)
out=$("$vt_root/vitals" cost --prune 2>&1); rc=$?
vt_assert_eq       "F: --prune (400 por defecto) sale con 0" "0" "$rc"
vt_assert_contains "F: ...y dice cuántos borró" "Borrados 2 archivos de sesión" "$out"
vt_assert_eq "F: borra las sesiones con último gasto hace más de 400 días, y SOLO esas" \
  "$(printf '%s\n' "$antes" | grep -v -e '/v1$' -e '/v3$')" \
  "$(find "$cdir" -mindepth 1 | LC_ALL=C sort)"
vt_assert_eq "F: la de hace justo 400 días se queda; la que tiene un día reciente, también" "si|si" \
  "$([ -f "$cdir/v4" ] && echo si)|$([ -f "$cdir/v2" ] && echo si)"
out=$("$vt_root/vitals" cost --prune 30 2>&1)
vt_assert_contains "F: --prune 30 con una sola vieja: singular" "Borrado 1 archivo de sesión" "$out"
vt_assert_eq "F: ...era v4; lo corrupto, lo temporal y el directorio siguen ahí" "no|si|si|si|si|si" \
  "$([ -f "$cdir/v4" ] || echo no)|$([ -f "$cdir/a1.tmp.X3kQ9" ] && echo si)|$([ -f "$cdir/otra-version" ] && echo si)|$([ -f "$cdir/vacio" ] && echo si)|$([ -f "$cdir/a-medias" ] && echo si)|$([ -d "$cdir/un-directorio" ] && echo si)"
vt_assert_eq "F: y las sesiones con gasto reciente, intactas" "si|si|si" \
  "$([ -f "$cdir/a1" ] && echo si)|$([ -f "$cdir/l1" ] && echo si)|$([ -f "$cdir/v2" ] && echo si)"

# ---- G: muchos archivos, un solo lector --------------------------------------
# 600 sesiones: lo que se vigila es que el total cuadre (ningún archivo se
# pierde ni se cuenta dos veces) y que no tarde lo que tardarían 600 procesos.
hoy=$(hace 0)
i=0
while [ "$i" -lt 600 ]; do
  printf 'v1\n/srv/muchos/p%s\n0\n%s\t1\n' "$((i % 7))" "$hoy" >"$cdir/m$i"
  i=$((i + 1))
done
t0=$SECONDS
porc=$("$vt_root/vitals" cost --porcelain 2>&1)
vt_assert_eq "G: 600 sesiones: 7 proyectos y ni un centavo perdido" "7|600" \
  "$(printf '%s\n' "$porc" | grep -c '/srv/muchos/')|$(printf '%s\n' "$porc" | awk -F'\t' '$3 ~ /muchos/ {s += $2} END {print s + 0}')"
if [ $((SECONDS - t0)) -le 3 ]; then vt_ok "G: ...leídas en un instante (un solo awk)"
else vt_bad "G: leer 600 sesiones tardó $((SECONDS - t0))s"; fi
vt_assert_contains "G: la ayuda lista vitals cost" "vitals cost --prune" "$("$vt_root/vitals" help 2>&1)"
vt_assert_contains "G: ...y vitals watch" "vitals watch [s]" "$("$vt_root/vitals" help 2>&1)"
vt_rmjail

vt_summary "test-cost"
