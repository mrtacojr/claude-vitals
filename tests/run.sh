#!/usr/bin/env bash
# tests/run.sh — corre todas las tandas de pruebas de claude-vitals.
#
# Cada tanda corre en su propio proceso: el harness exporta HOME,
# CLAUDE_CONFIG_DIR y PATH doblados, y un proceso por tanda garantiza que nada
# de eso se filtre de una a otra ni al shell del que las lanza.
cd "$(dirname "$0")" || exit 1

fallas=0
for t in test-estado.sh test-jaula.sh test-hook-gc.sh test-cli.sh test-statusline.sh; do
  printf '== %s ==\n' "$t"
  bash "$t" || fallas=1
  printf '\n'
done

if [ "$fallas" -eq 0 ]; then
  echo "Todas las tandas en orden."
else
  echo "HAY FALLAS." >&2
fi
exit "$fallas"
