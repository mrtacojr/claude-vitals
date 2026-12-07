# claude-vitals

Signos vitales de tus sesiones de [Claude Code](https://claude.com/claude-code), pensado para cuando trabajas en **muchos proyectos a la vez**: cada terminal te dice de un vistazo si Claude está trabajando, detenido, o esperándote — y si te espera, te busca él a ti.

Con treinta ventanas abiertas repartidas en varios Spaces, un ícono en la statusline mide un par de píxeles en Mission Control. Por eso la señal de "te estoy esperando" no vive solo ahí: **la ventana entera se pinta**, y `vitals go` te lleva a ella.

![demo](docs/demo.svg)

## Qué hace

**En la statusline de cada terminal:**

- **Semáforo de actividad**: 🟢 parpadeando = trabajando · 🔴 parpadeando = **esperando tu respuesta** (permiso o pregunta) · 🟡 = detenida, con el tiempo que lleva así (`🟡 25m`)
- **Modelo** en uso
- **Contexto** como barra de 10 celdas + % usado, en tres niveles: `ctx ▰▰▱▱▱▱▱▱▱▱ 12%` en verde menta, durazno a partir de `VITALS_CTX_WARN` (default 60%) y **rojo con ⚠** a partir de `VITALS_CTX_ALERT` (default 80%). La barra redondea hacia arriba: cualquier uso enciende una celda. `VITALS_CTX_BAR=0` devuelve el texto anterior (`ctx 12% used | 88% left`)
- **Costo** acumulado de la sesión en USD, con su ritmo por hora: `$1.50 ($0.42/h)`. El ritmo es costo entre duración de reloj de la sesión y solo aparece pasados 5 minutos (antes el cociente es ruido). `VITALS_COST_RATE=0` lo quita
- **Límite de uso de 5 h**: `5h 34% ↻1h20m` — porcentaje gastado de la ventana de 5 horas de tu suscripción y tiempo hasta que se reinicia, en los mismos tres niveles que el contexto (`VITALS_LIMITS_WARN`/`VITALS_LIMITS_ALERT`, default 60/80). Claude Code solo manda ese dato con cuentas de suscripción y tras la primera respuesta: sin él no se muestra nada. `VITALS_LIMITS=0` lo apaga (y al semanal con él)
- **Límite de uso de 7 días**: `7d 41%` — lo mismo para la ventana semanal, justo después del de 5 h y con sus mismos niveles y umbrales. Va **compacto** para no alargar la línea: mientras esté por debajo del aviso solo muestra el porcentaje, y desde `VITALS_LIMITS_WARN` añade la cuenta atrás, que es cuando importa saber cuándo se reinicia: `7d 72% ↻2d03h`. Cada ventana puede faltar por su cuenta y entonces solo sale la otra. `VITALS_LIMITS_WEEK=0` apaga solo el semanal
- Una ventana cuyo reinicio **ya pasó** no se muestra: Claude Code la retira del payload al vencer, así que si sigue llegando es un dato rancio, y su porcentaje —quizá en rojo con ⚠— sería el de una ventana que ya se reinició. Si la fecha de reinicio falta o no es creíble, sale el porcentaje sin cuenta atrás
- **Rama git** del workspace, con `*` si hay cambios sin commitear
- **Se ajusta al ancho** del terminal o del panel: si la línea no cabe, en vez de dejar que Claude Code la corte por la derecha (y se lleve lo que haya al final, importe o no) se acorta por pasos, parando en cuanto cabe: se van `📡 rc`, `3IA ✓` y `⚖ ✓` → separadores estrechos (` | `) → la barra del contexto (queda `ctx 12%`) → el ritmo `($/h)` → la cuenta atrás del 7d → el 7d entero si está holgado → la cuenta atrás del 5h si está holgado → el modelo → la rama. Nunca se quita el semáforo ni nada en aviso o alerta. El ancho llega en la variable `COLUMNS` que Claude Code le pasa a la statusline; `VITALS_WIDTH` lo fuerza y `VITALS_FIT=0` desactiva el ajuste
- **Registra el costo** de cada sesión por día en `~/.claude/vitals-cost/` (un archivo de texto por sesión), que es el historial que lee `vitals cost`. Solo escribe cuando el costo cambia. `VITALS_COST_LOG=0` lo apaga
- **📡 Remote Control**: aparece al final de la línea mientras la sesión está conectada a claude.ai (vía `CLAUDE_CODE_BRIDGE_SESSION_ID`, requiere Claude Code ≥ 2.1.199)
- **3IA ✓/✗**: salud de las cuentas de IA de tri-audit, sin costo por refresco: la statusline solo muestra el cache del último `vitals ai --live`, y cuando tiene más de `VITALS_AI_TTL_HOURS` (default 5h) dispara **un** re-chequeo en background con candado compartido entre todas las sesiones. Si una IA falló, sale en rojo con su nombre: `3IA ✗ codex`. Un cache **con fallos** caduca antes: se vuelve a probar a los `VITALS_AI_RETRY_MINUTES` (default 15) en vez de a las 5 h, para que un tropiezo pasajero de la sonda no deje el badge en rojo toda la tarde; el porqué del rojo lo dice `vitals ai`
- **⚖ tri-audit**: si el proyecto tiene una auditoría tri-audit activa — una metodología de auditoría multi-IA por fases que registra su avance en `.audit/estado.md`, muestra la fase en curso: `⚖ F4` (fase 4 pendiente), `⚖ F2↺` (ciclo de REWORK), `⚖ F7 gate` en amarillo (pausada esperando tu decisión pre-deploy), `⚖ STOP F4` en rojo (stop condition), `⚖ ✓` (iteración completa). También aparece en el CLI `vitals`. Sin `.audit/` no muestra nada

Cada segmento va en su propio tono pastel de la paleta de 256 colores, con los separadores en gris tenue:

| Segmento | Color | Variable |
|---|---|---|
| modelo | 117 azul cielo | `VITALS_C_MODEL` |
| contexto y límite, holgados | 115 verde menta | `VITALS_C_OK` |
| contexto y límite, en aviso | 215 durazno | `VITALS_C_WARN` |
| costo | 186 caqui claro | `VITALS_C_COST` |
| rama git | 183 lavanda | `VITALS_C_GIT` |
| ⚖ auditoría | 152 cian pálido | `VITALS_C_AUDIT` |
| 3IA ✓ | 151 verde pálido | `VITALS_C_AI` |
| 📡 rc | 146 lila grisáceo | `VITALS_C_RC` |
| separadores | 243 gris | `VITALS_C_SEP` |

Están elegidos para leerse igual sobre un fondo oscuro normal que sobre los tres con que vitals pinta la ventana (abajo): todos guardan al menos 7:1 de contraste con los cuatro. Ninguno es rojo ni amarillo puro ni va en negrita, que queda reservado a las alertas (contexto o límite altos, `⚖ STOP`, `⚖ … gate`, `3IA ✗`): siguen siendo lo único que grita. `VITALS_COLOR=0` —o una `NO_COLOR` no vacía— deja la línea sin color salvo esas alertas, como era antes.

**La ventana entera cambia de color según el estado:**

- **Fondo de la ventana completa** — la señal con más superficie visible, y la única que sigue leyéndose cuando miras 30 ventanas desde Mission Control. Los tres colores mantienen ~11:1 de contraste con el texto, así que puedes trabajar sobre ellos sin molestia:

  | Estado | Color | |
  |---|---|---|
  | esperándote | `#4a1015` | rojo |
  | trabajando | `#0f2a18` | verde |
  | detenida | `#2e2408` | ámbar |

  Cada uno se puede cambiar o desactivar por separado (`VITALS_BG_WORKING=-` deja ese estado sin pintar).
- **Badge de iTerm2** con el nombre del proyecto en letras grandes, **solo cuando te espera** — es el único estado en el que necesitas saber *cuál* proyecto es sin entrar a la ventana
- **Rebote del ícono en el Dock**, visible desde cualquier Space sin abrir Mission Control. Solo surte efecto si iTerm2 no es la app activa, que es cuando de verdad hace falta

Todo se revierte solo al responder. Si algo queda pintado porque una sesión murió de golpe, se limpia al abrir Claude en esa ventana, y `vitals reset-colors` es la escotilla manual.

**Fuera de la statusline:**

- **Color del tab de iTerm2** según el estado (verde/amarillo/rojo)
- **Notificación de macOS** si una sesión lleva más de N segundos esperando tu respuesta (default 10s, anti-ruido)
- **CLI `vitals`**: resumen de todas las sesiones de la máquina:

```
$ vitals
 1. 🔴 esperando   nxt-cotizador   2m     (necesita tu respuesta)
 2. 🟢 trabajando  apollo          8s     ⚖ F2↺
 3. 🟡 detenida    tri-audit       25m

── 3 sesiones: 1 trabajando · 1 esperándote · 1 detenidas
   vitals go   salta a la que lleva más tiempo esperándote
```

Solo lista sesiones vivas: cada estado guarda el PID de su proceso `claude`, así que una terminal que cerraste sin más deja de aparecer en vez de seguir gritando "esperando" durante días. A partir de 48 h el tiempo se muestra en días (`16d04h`), y un nombre de proyecto más largo que su columna se recorta con `…` (en `--porcelain` va siempre completo). `vitals help` muestra la ayuda; un subcomando que no existe da error y sale con código 2 en vez de listar.

- **CLI `vitals watch [segundos]`** (o `vitals --watch`): el mismo resumen repintándose solo, para dejarlo en un panel fijo. Refresca cada 2 s por defecto —cada vuelta cuesta lo que un listado, ~0.25 s de CPU con 30 sesiones; por eso no es 1— y acepta otro intervalo en segundos enteros (`vitals watch 5`). No parpadea: arma el cuadro entero y lo escribe encima del anterior, en la pantalla alternativa, así que al salir con Ctrl-C la terminal queda como estaba. Si el listado no cabe en el panel se recorta por abajo (las que te esperan van primero). Con la salida en un pipe o un archivo no hay bucle: imprime el resumen una vez y sale

- **CLI `vitals go`**: trae al frente la ventana de la sesión, cambiando de Space si hace falta. Sin argumentos va a la que lleva más tiempo esperándote; también acepta el número de la lista o parte del nombre del proyecto (`vitals go apollo`). Funciona porque el hook guarda el UUID de sesión de iTerm2 junto al estado

```
$ vitals go
→ nxt-cotizador (esperándote hace 2m)
```

Requiere permiso de Automatización de la terminal sobre iTerm2; macOS lo pide la primera vez.

- **CLI `vitals demo [hex] [segundos]`**: aplica las señales de "te espera" en la terminal donde lo corres y las revierte solo. Para calibrar el color contra Mission Control, que es donde importa que destaque: `vitals demo 6b1119 20`

- **CLI `vitals ai`**: salud de las cuentas de IA que usa tri-audit (Claude Code, OpenAI Codex CLI, Google Gemini API). Sin argumentos verifica config y credenciales al instante; con `--live` hace una llamada real a las tres **en paralelo** y reporta latencia:

```
$ vitals ai --live
Probando las 3 IAs en paralelo (timeout 60s)...

Claude   ✅ respondió en 7s
Codex    ✅ respondió en 6s
Gemini   ✅ respondió en 3s (gemini-pro-latest)
```

  Una IA que falla se reintenta **una vez** (tras `VITALS_AI_RETRY_WAIT` segundos, default 3) antes de darla por caída. El resultado queda en `~/.claude/vitals-state/ai-health` —es el cache del badge 3IA— junto con el motivo de cada fallo: la primera línea del error, sin colores, recortada, y nunca con la API key de Gemini. `vitals ai` a secas enseña ese último resultado además del chequeo de configuración, que es como se averigua por qué el badge está en rojo sin gastar otra llamada:

```
$ vitals ai
...
Última prueba real (hace 12m):
  Claude   ✅ respondió en 7s
  Codex    ❌ FALLÓ tras 2s — rc=1: ERROR: token expirado
  Gemini   ✅ respondió en 3s al 2º intento — el 1º: curl: (28) Operation timed out
```

  La sonda de Claude se lanza con `VITALS_PROBE=1` en su entorno, y `vitals-hook.sh` no hace nada cuando la ve: sin eso, el `claude -p` de la prueba se registraba como una sesión más.

- **CLI `vitals cost`**: cuánto ha gastado cada proyecto, a partir del historial que la statusline va registrando en `~/.claude/vitals-cost/` (un archivo por sesión, con el gasto de cada día). Ordenado por lo gastado en los últimos 7 días:

```
$ vitals cost
PROYECTO                            hoy     7 días    30 días      total
nxt-cotizador                     $3.27     $41.80    $126.45    $126.45
apollo                                —     $15.61     $65.61     $66.61
nxt/Documents                         —      $3.00      $3.00      $3.00

TOTAL                             $3.27     $60.41    $195.06    $196.06

Costo ESTIMADO a precio de lista de la API; con una suscripción no es lo que
pagas. Sirve para comparar proyectos, no para cuadrar una factura.
```

  El proyecto es el último componente del directorio de la sesión; si dos directorios distintos se llaman igual (varios `Documents`) salen con su carpeta padre —o con la ruta entera— en vez de sumarse. Las sesiones del mismo directorio sí se suman, y "hoy / 7 / 30 días" son días de calendario en hora local, con hoy incluido. Además:

  - `vitals cost <nombre>`: detalle por día de ese proyecto. Vale parte del nombre, sin distinguir mayúsculas, como en `vitals go`; si coinciden varios, salen todos
  - `vitals cost --days`: gasto total por día de los últimos 14 días, con una barra proporcional, para ver la tendencia
  - `vitals cost --porcelain`: TSV estable para scripts, `fecha<TAB>centavos<TAB>directorio`, una línea por día y directorio
  - `vitals cost --prune [días]`: borra el historial de las sesiones cuyo último gasto tiene más de esos días (400 por defecto) y dice cuántas borró. Es lo único que borra, y nunca corre solo

  El historial empieza a llenarse cuando se instala esta versión: de lo anterior no hay datos. Y la cifra es un **estimado** a precio de lista de la API, no lo que cobra una suscripción.

## Ítem de barra de menú (opcional)

Un contador siempre visible arriba, sin abrir Mission Control: `🔴 3` cuando hay sesiones esperándote. Al desplegarlo lista todas, y **al hacer clic en una salta a su ventana**.

Requiere [SwiftBar](https://github.com/swiftbar/SwiftBar):

```bash
brew install --cask swiftbar
mkdir -p ~/.swiftbar
ln -sf "$(pwd)/menubar/vitals.5s.sh" ~/.swiftbar/vitals.5s.sh
defaults write com.ameba.SwiftBar PluginDirectory -string "$HOME/.swiftbar"
open -a SwiftBar
```

El plugin no habla con el estado directamente: consume `vitals --porcelain`, una línea TSV por sesión (`estado`, `proyecto`, `segundos`, `identidad`, `badge`), así que cualquier otra barra o script puede usar la misma fuente.

### Si el ícono no aparece

El ícono lo dibuja SwiftBar, no vitals, así que el diagnóstico se hace de fuera hacia dentro. Los tres motivos por los que no se ve, en orden de frecuencia:

**1. SwiftBar no está corriendo.** Tener la app instalada no es tenerla corriendo:

```bash
pgrep -x SwiftBar || echo "SwiftBar no está corriendo"
```

Si no devuelve un PID, ábrela (`open -a SwiftBar`). Que la app esté en `/Applications` y que el plugin funcione a mano no dice nada sobre si está en ejecución.

**2. No arranca sola al iniciar sesión.** SwiftBar se registra con `SMAppService`, y esos registros **no** salen en la lista clásica de ítems de inicio: hay que mirar Ajustes del Sistema → General → Ítems de inicio → *Permitir en segundo plano*. El diagnóstico falso más común es concluir "no está configurada" porque no aparece en la lista de arriba. Su propia preferencia tampoco es prueba de nada por sí sola:

```bash
defaults read com.ameba.SwiftBar SwiftBarLaunchAtLogin   # 1 = quiere arrancar sola
```

Un `1` ahí y una ausencia en la lista clásica no se contradicen: son dos cosas distintas.

**3. Está corriendo pero algo lo esconde.** Bartender, Ice y similares ocultan ítems de la barra de menú, y suelen tener una regla general (del tipo *All Other Items*) que hace que **cualquier ítem nuevo nazca escondido**. Si `pgrep -x SwiftBar` sí devuelve un PID, ábrelo y busca `claude-vitals` entre los ítems ocultos antes de tocar nada más. Que SwiftBar recuerde dónde lo pusiste es señal de que el ítem existió alguna vez:

```bash
defaults read com.ameba.SwiftBar | grep "NSStatusItem Preferred Position"
```

**Comprobar el plugin sin depender de la app.** Esto lo ejecuta como lo haría SwiftBar —con su entorno mínimo, que no hereda tu `PATH`— y es la forma de separar "el plugin está roto" de "la app no lo está mostrando":

```bash
env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin bash ~/.swiftbar/vitals.5s.sh; echo "exit=$?"
```

Debe salir con `exit=0`, una primera línea con el contador y una línea por sesión. Si eso funciona, el problema no está en vitals.

### Por qué vitals puede listar más sesiones que herdr

`vitals` lista **todas** las sesiones vivas de la máquina, vivan o no dentro de un panel de herdr. `herdr agent list` solo puede listar las suyas. Una sesión de Claude Code abierta directamente en una ventana de terminal es un caso previsto y sigue funcionando —su clic la alcanza por AppleScript en vez de por `herdr agent focus`—, así que si los dos conteos no coinciden, la diferencia son esas sesiones. No es un fantasma ni un estado sin limpiar.

## Cómo funciona

Tres piezas:

1. **`vitals.sh`** (statusline): Claude Code invoca el comando configurado en `statusLine` de `~/.claude/settings.json` en cada refresco, pasándole un JSON por stdin (modelo, ventana de contexto, costo, límites de uso, session_id, workspace...). Con `refreshInterval: 1` se re-ejecuta cada segundo, lo que permite el parpadeo y el conteo de tiempo detenido. La consulta a git se cachea unos segundos para no castigar repos grandes. Si el stdin llega vacío o no es JSON, imprime solo `vitals: sin datos` y sale con 0 sin tocar ningún archivo: Claude Code deja la barra en blanco cuando la statusline no imprime nada o falla, y eso no se distinguiría de no tenerla instalada.

2. **`vitals-hook.sh`** (hooks): invocado en los eventos del ciclo de vida de cada sesión. Escribe el estado en `~/.claude/vitals-state/<session_id>` (línea 1: estado · 2: directorio del proyecto · 3: identidad de la ventana —el `pane_id` de herdr si la sesión vive en un panel, el UUID de iTerm2 si no— que es lo que permite `vitals go` · 4: PID de `claude`, que es lo que distingue una sesión viva de una terminal cerrada · 5: marca de formato, que dice que el estado lo escribió código que clasifica por `notification_type`; un archivo sin la marca lo dejó una versión anterior y su `waiting` se trata como sospechoso, no como palabra santa), pinta las señales visuales y dispara la notificación de macOS:
   - `UserPromptSubmit` / `PostToolUse` / `PostToolUseFailure` → `working` (verde). El tercero es opcional: cubre el comando que apruebas y termina en error
   - `Stop` / `StopFailure` / `SessionStart` → `idle` (amarillo). `StopFailure` es el turno que muere por un error de API: llega en lugar de `Stop`, y se queda en amarillo sin notificación sea cual sea el error (rate limit, servidor, autenticación…), porque no hay nada que contestar y un error así suele tumbar muchas sesiones a la vez
   - `Notification` → depende del `notification_type`, no de que haya llegado una notificación:
     - permiso o pregunta (`permission_prompt`, `worker_permission_prompt`, `agent_needs_input`, `quota_auto_resume_stale`) → `waiting` (rojo) + notificación de macOS si sigue esperando tras `VITALS_NOTIFY_DELAY`
     - reanudación automática tras un límite de uso (`quota_auto_resume_fired`) → `working` (verde): Claude Code retoma la tarea por su cuenta
     - inactividad o fin de tarea (`idle_prompt`, `agent_completed`, `quota_auto_resume_disabled`) → `idle` (amarillo), **sin** notificación: una sesión que lleva un minuto quieta no te necesita, y una espera por límite de uso que termina sin continuar tampoco tiene nada que contestar
     - cualquier otro tipo, incluido uno que invente una versión futura → **conserva** el estado que ya tenía, que es la degradación segura: no inventa un bloqueo ni borra uno real. Aquí caen a propósito los de un servidor MCP que pide un dato (`elicitation_dialog`, `elicitation_url_dialog`): posponer la respuesta con Esc no produce ningún evento, y sería un rojo que no se apaga solo
   - `SessionEnd` → borra el estado y restaura tab, fondo y badge

   Como mucho una vez cada `VITALS_GC_INTERVAL` segundos (default 60) recoge basura: se van los estados cuyo proceso `claude` ya no existe, los caches sin sesión y los temporales viejos de `herdr.log`. `SessionEnd` limpia lo suyo de inmediato.

3. **`vitals`** (CLI): lee `~/.claude/vitals-state/`, descarta las sesiones muertas y lista el resto, las que te esperan primero. `vitals go` trae al frente la sesión: con AppleScript si vive en una ventana de iTerm2, con `herdr agent focus` si vive en un panel de herdr.

## Dentro de herdr

[herdr](https://github.com/humanlayer/herdr) mete muchas sesiones de agente en
una sola ventana. Eso deja sin sentido a media herramienta: el fondo de ventana,
el badge y el color de tab son señales de *ventana*, y ahí catorce sesiones
comparten una. vitals lo detecta por `HERDR_ENV=1` y se reparte el trabajo:

- **herdr manda en el exterior** de la sesión: dónde vive y cómo llegar. Bajo
  herdr, vitals apaga fondo, badge, tab y rebote del Dock, y no emite ni una
  secuencia propietaria de iTerm2 —aunque `TERM_PROGRAM` siga diciendo
  `iTerm.app`, porque el panel lo hereda del cliente y ahí quien lee no es
  iTerm2—. `vitals go` y el clic en la barra de menú delegan en
  `herdr agent focus`, y además levantan la ventana que hospeda a herdr, que
  `agent focus` por sí solo no hace.
- **vitals manda en el interior**: contexto, costo, modelo, rama git y salud de
  las 3 cuentas de IA. herdr no ve nada de eso, así que la statusline lo publica
  como tokens de metadata con un TTL corto: si la sesión muere, sus datos se van
  solos y el sidebar no se queda enseñando un contexto de hace media hora.

vitals también le dice a herdr en qué estado está cada sesión, que lo sabe de
primera mano porque se lo cuenta Claude Code, en vez de que herdr lo deduzca
leyendo el título del terminal. La clasificación sale del campo
`notification_type` del payload del hook, no de adivinar sobre el texto: una
notificación de inactividad (`idle_prompt`) ya no se confunde con una sesión
bloqueada esperando permiso (`permission_prompt`).

Y es **una sola tabla**: el estado interno de vitals y el que se le reporta a
herdr salen de la misma clasificación, con dos vocabularios (`waiting`↔`blocked`,
`idle`↔`idle`, `working`↔`working`). Así el número de sesiones que vitals dice
que te esperan y el de bloqueadas que dice `herdr agent list` no pueden
divergir: son la misma cuenta.

Tres cosas más que solo pasan dentro de un panel:

- **La notificación de macOS se identifica por el título del panel.** Fuera de
  herdr el título es el nombre del directorio, que no distingue nada cuando
  varias sesiones corren en el mismo (`~/Documents`); dentro, herdr ya tiene un
  nombre útil —el resumen de la conversación— y vitals lo usa. Se pide después
  del retraso anti-ruido, o sea fuera del plazo del hook, y si herdr no
  contesta se vuelve al nombre del directorio.
- **La identidad de una sesión quieta se reconcilia al vuelo.** La línea 3 del
  archivo de estado solo se reescribe cuando la sesión recibe un evento, así que
  una que lleva un día sin actividad puede conservar el UUID de iTerm2 anterior
  —el mismo en todos los paneles, porque lo heredan del cliente— y su clic
  llevaría a la ventana equivocada. `vitals` resuelve esas filas preguntándole a
  herdr (`pane list` + `pane process-info`) qué panel tiene ese PID de `claude`
  en primer plano, y solo la reata si además coincide el directorio. **No
  escribe nada**: un `pane_id` guardado envejece mal, uno recalculado no puede.
  Si ninguna fila lo necesita, no se hace ni una llamada; se puede apagar con
  `VITALS_HERDR_RECONCILE=0`. Tampoco se pregunta por las sesiones abiertas en
  una ventana de terminal a secas, que tienen la misma pinta (un UUID) pero
  nunca serán un panel: se distinguen porque su proceso `claude` nació sin
  `HERDR_ENV=1` en el entorno (`ps eww`). Ante la duda —`ps` no enseña el
  entorno de ese proceso— se pregunta como siempre.
- **El estado de una sesión quieta también se reconcilia.** Un `waiting` escrito
  por una versión anterior —la que traducía cualquier `Notification` a
  "esperando"— no se corrige solo: el evento que lo corregiría es justo el que
  una sesión quieta no recibe, y se midieron siete sesiones seis días en rojo
  mientras `herdr agent list` decía cero bloqueadas. La regla es por calidad
  del dato: un `waiting` **con** marca de formato (línea 5) es palabra de
  primera mano y nadie lo pisa, ni herdr; uno **sin** marca es sospechoso y en
  el listado se contrasta contra lo que herdr ve hoy (`agent list`): `blocked`
  lo confirma y sigue en rojo, `working`/`idle`/`done` lo desmienten, y sin
  respuesta —o sin panel identificable— se queda el rojo, que es la degradación
  segura. Igual que la identidad, **al vuelo y sin escribir nada**: cualquier
  evento real reescribe el archivo con marca y la consulta se extingue sola.
  Comparte el interruptor `VITALS_HERDR_RECONCILE`.

Fuera de herdr no cambia absolutamente nada.

### Ver el contexto y el costo en el sidebar de herdr

vitals **no** toca la configuración de herdr. Si quieres esos datos en el
sidebar, pega esto en tu `config.toml` de herdr:

```toml
[ui.sidebar.agents.rows_by_agent]
claude = [
  ["state_icon", "workspace", "tab"],
  ["terminal_title_stripped"],
  ["$ctx", "$cost"],
  ["$ia"],
]
```

`$ctx`, `$cost` y `$ia` son los tokens que publica vitals. La clave (`claude`)
tiene que coincidir con la etiqueta que muestre `herdr agent list`; si en tu
caso es otra, cámbiala también en `VITALS_HERDR_AGENT`.

Los fallos al hablar con herdr no se pierden ni tumban la sesión: quedan en
`~/.claude/vitals-state/herdr.log`, que se recorta solo.

## Instalación

```bash
git clone https://github.com/mrtacojr/claude-vitals.git
cd claude-vitals
ln -sf "$(pwd)/vitals.sh" ~/.claude/statusline-command.sh
ln -sf "$(pwd)/vitals-hook.sh" ~/.claude/vitals-hook.sh
ln -sf "$(pwd)/vitals" /usr/local/bin/vitals   # o cualquier dir de tu PATH
```

Y en `~/.claude/settings.json` configura la statusline y los hooks (si ya tienes hooks propios, agrega las entradas de vitals junto a las tuyas, no las reemplaces):

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline-command.sh",
    "refreshInterval": 1
  },
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "PostToolUseFailure": [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "StopFailure":      [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "Notification":     [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "SessionStart":     [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "$HOME/.claude/vitals-hook.sh", "async": true, "timeout": 5 }] }]
  }
}
```

`PostToolUseFailure` es opcional pero recomendado. Sin él, un comando que apruebas y termina en error no produce ningún evento, y la sesión se queda en rojo hasta la siguiente herramienta que salga bien. `StopFailure` va en el mismo saco: cuando un turno termina por un error de API, Claude Code lo emite en lugar de `Stop`; sin registrarlo, la sesión se queda en verde "trabajando" hasta tu siguiente prompt aunque ya no haga nada.

Límite conocido: Claude Code no emite ningún evento cuando respondes a un permiso; el siguiente llega al terminar la herramienta. Si esta tarda, la sesión sigue en "te espera" hasta que acaba, y el aviso de macOS puede sonar aunque ya hayas respondido.

Las sesiones abiertas toman los hooks al reiniciarlas. Nota: la primera notificación puede requerir que autorices "Script Editor"/osascript en Ajustes → Notificaciones.

**Si en un proyecto no aparece la línea de vitals:** revisa si ese repo trae su propia `statusLine` en `.claude/settings.json`. La configuración del proyecto manda sobre la tuya, así que ahí Claude Code ejecuta la statusline del repo y no esta (los hooks sí siguen funcionando, porque se suman: la sesión aparece en `vitals`, pero sin tu línea ni su registro de costo). Para recuperarla sin tocar lo que el repo comparte, crea `.claude/settings.local.json` en ese proyecto con el mismo bloque `statusLine` de arriba: es tuyo, no se sube, y tiene prioridad sobre el del proyecto.

## Configuración

Todo es opcional y viene encendido por defecto. Para cambiar algo:

```bash
cp vitals.conf.example ~/.claude/vitals.conf
```

y descomenta lo que quieras: apagar módulos (`VITALS_COST=0`), cambiar el umbral de alerta de contexto (`VITALS_CTX_ALERT=90`), el retraso de la notificación (`VITALS_NOTIFY_DELAY=30`), etc. Ver [`vitals.conf.example`](vitals.conf.example).

Algunas que no se explican solas:

| Variable | Default | Qué hace |
|---|---|---|
| `VITALS_COLOR` | `1` | Color por segmento en la statusline. `0` = solo las alertas en rojo/amarillo. `NO_COLOR` no vacía hace lo mismo |
| `VITALS_C_MODEL`, `VITALS_C_OK`, … | ver tabla de arriba | Número (0–255) de la paleta de 256 colores para cada segmento. Un valor que no sea un número en ese rango se ignora |
| `VITALS_CTX_WARN` / `VITALS_CTX_ALERT` | `60` / `80` | % de contexto usado a partir del cual el segmento pasa a durazno / a rojo con ⚠ |
| `VITALS_LIMITS_WARN` / `VITALS_LIMITS_ALERT` | `60` / `80` | Lo mismo para el % gastado de los límites de 5 h y de 7 días. El de aviso es además el punto desde el que el semanal muestra su cuenta atrás |
| `VITALS_LIMITS_WEEK` | `1` | Límite de 7 días (`7d 41%`) junto al de 5 h. `0` deja solo el de 5 h; `VITALS_LIMITS=0` apaga los dos |
| `VITALS_FIT` | `1` | Acortar la línea por pasos cuando no cabe en el ancho del terminal. `0` = no acortar nunca (la corta Claude Code por la derecha) |
| `VITALS_WIDTH` | vacío | Vacío = autodetectar: `COLUMNS` (lo exporta Claude Code) menos 4 columnas de margen. Un número = columnas que la línea no debe pasar, tal cual; úsalo si usas `padding` en `statusLine` o si tu Claude Code no exporta `COLUMNS`. Lo que no sea un número se ignora |
| `VITALS_COST_LOG` | `1` | Registrar el costo por sesión y día en `~/.claude/vitals-cost/` para `vitals cost`. Independiente de `VITALS_COST`, que solo decide si el costo se muestra. `0` = no registrar |
| `VITALS_AI_TTL_HOURS` | `5` | Edad del cache del badge 3IA a partir de la cual la statusline lanza un re-chequeo en background |
| `VITALS_AI_RETRY_MINUTES` | `15` | Lo mismo, pero cuando el cache trae algún fallo. `0` = no adelantar el re-chequeo |
| `VITALS_AI_RETRY_WAIT` | `3` | Segundos de pausa antes del reintento de una IA que falló en `vitals ai --live`. `0` = reintentar de inmediato |
| `VITALS_GC_INTERVAL` | `60` | Segundos mínimos entre dos recolecciones de basura del hook (estados de sesiones muertas y sus caches). `0` = en cada evento |
| `VITALS_PROBE` | — | No es configuración: `vitals ai --live` la pone en `1` solo para su sonda de `claude`, y el hook sale de inmediato si no está vacía. No la definas en tu shell: apagaría los hooks de todas tus sesiones |

## Requisitos

- macOS: el color de tab, el badge, el rebote del Dock y `vitals go` son de iTerm2; las notificaciones usan `osascript`
- Dentro de [herdr](https://github.com/humanlayer/herdr) esas señales se apagan solas y `vitals go` usa `herdr agent focus`; no hace falta configurar nada
- El **fondo de ventana** funciona además en kitty, WezTerm, Ghostty y xterm: en iTerm2 se usa su secuencia propia y en el resto OSC 11/111, que es el estándar
- El resto de la statusline y del CLI necesita `bash`, `jq` y el `stat` de BSD (macOS)

## Ideas / pendientes

- [x] Semáforo de actividad por sesión (verde/amarillo/rojo + color de tab en iTerm2)
- [x] Costo de la sesión
- [x] Rama de git del workspace con indicador de cambios
- [x] Alerta de contexto alto
- [x] Tiempo detenido
- [x] Notificación de macOS cuando Claude espera tu respuesta
- [x] CLI `vitals` con el resumen de todas las sesiones
- [x] Configuración por módulos
- [x] Indicador 📡 de Remote Control activo
- [x] Fase de auditoría tri-audit del proyecto (⚖)
- [x] `vitals ai [--live]`: salud de las 3 cuentas de IA (Claude/Codex/Gemini)
- [x] Badge 3IA en la statusline con cache y refresco en background cada N horas
- [x] Fondo de la ventana completa según el estado (rojo/verde/ámbar)
- [x] Badge de iTerm2 con estado y proyecto, y rebote del Dock
- [x] `vitals go`: saltar a la ventana que te espera
- [x] Descartar sesiones muertas por PID en vez de por antigüedad
- [x] Ítem de barra de menú con contador y salto de un clic (SwiftBar)
- [x] Reconciliar contra herdr el `waiting` heredado de versiones anteriores
- [x] Jaula de pruebas: imposible alcanzar el herdr o el osascript reales desde un test
- [x] Color por segmento, barra de contexto en tres niveles y costo por hora
- [x] Límites de uso de 5 h y de 7 días con cuenta atrás al reinicio
- [x] La sonda de `vitals ai --live` no dispara los hooks; reintento y detalle del fallo en el badge 3IA
- [x] `vitals watch`: el listado refrescándose solo, sin parpadeo
- [x] `vitals cost`: historial de costo estimado por proyecto (hoy / 7 / 30 días, por día, `--porcelain`, `--prune`)
- [x] La línea se ajusta al ancho del panel, quitando primero lo menos urgente
- [x] `StopFailure`: un turno que muere por error de API ya no deja la sesión en verde

## Pruebas

```bash
bash tests/run.sh
```

Las pruebas corren dentro de una **jaula** (`tests/harness.sh`): un directorio
temporal con dobles de `herdr` y `osascript`, un `HOME` y un
`CLAUDE_CONFIG_DIR` propios. La mitad estructural vive en el código de
producción: con la variable `VITALS_JAIL` definida, `vitals_herdr_to` —el único
punto del repo que ejecuta el binario de herdr— rechaza con `rc 97` cualquier
binario o socket que se resuelva fuera de la jaula, venga por la vía que venga
(`HERDR_BIN_PATH`, el PATH, un sidecar `.herdr`, un socket heredado o el glob
de `~/.config/herdr/sessions`), y `vitals_osascript` hace lo mismo con el
escritorio. `tests/test-jaula.sh` lo demuestra por medición: una prueba
deliberadamente mal escrita por cada vía falla en voz alta, con un canario
fuera de la jaula que delataría cualquier ejecución real. En producción
`VITALS_JAIL` no existe y no cambia nada.

## Contribuir

Issues y PRs son bienvenidos. La única regla: la salida debe caber en una línea de terminal.

## Licencia

[MIT](LICENSE)
