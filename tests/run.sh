#!/usr/bin/env bash
# tests/run.sh — corre todas las tandas de pruebas de claude-vitals.
#
# Cada tanda corre en su propio proceso: el harness exporta HOME,
# CLAUDE_CONFIG_DIR y PATH doblados, y un proceso por tanda garantiza que nada
# de eso se filtre de una a otra ni al shell del que las lanza.
cd "$(dirname "$0")" || exit 1

fallas=0
for t in test-estado.sh test-jaula.sh test-hook-gc.sh test-cli.sh test-statusline.sh test-cost.sh; do
  printf '== %s ==\n' "$t"
  # Sin stdin heredado: ver el `exec </dev/null` de harness.sh. Aquí va también
  # para que valga desde la primera línea de la tanda, antes de que cargue el
  # harness.
  bash "$t" </dev/null || fallas=1
  printf '\n'
done

if [ "$fallas" -eq 0 ]; then
  echo "Todas las tandas en orden."
else
  echo "HAY FALLAS." >&2
fi
exit "$fallas"
