#!/usr/bin/env bash
# Roda um roteiro Lua no Mesen2 sem interface (usa mesen_run.sh da skill snes-otimizacao).
# Uso: tools/run_mesen.sh rom.sfc saida_dir roteiro.lua   (FRAMES, MIN_FILL etc. pelo ambiente)
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
SC="$(ls -d $HOME/.claude/plugins/marketplaces/snes-skillset/plugins/snes-otimizacao/skills/snes-otimizacao/scripts)"
export LABELS="$(realpath -m "${LABELS:-$R/build/labels.txt}")"
[ -n "${EXPECTED:-}" ] && export EXPECTED="$(realpath "$EXPECTED")"
[ "$#" -ge 3 ] && set -- "$1" "$2" "$(realpath "$3")"
exec "$SC/mesen_run.sh" "$@"
