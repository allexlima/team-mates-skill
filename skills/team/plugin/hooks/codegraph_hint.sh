#!/bin/sh
# Fast path for codegraph_hint.py: exit before starting python when the hook cannot speak
# (no scratch dir, no .codegraph index in the cwd, or this session already ran codegraph).
[ -n "${TEAM_SCRATCH:-}" ] && [ -f .codegraph/codegraph.db ] && [ ! -e "$TEAM_SCRATCH/cg-used" ] || { cat >/dev/null; exit 0; }
exec python3 -I "$(dirname "$0")/codegraph_hint.py"
