#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
if [[ "${1:-}" == "--monado" ]]; then
  shift
  export XR_RUNTIME_JSON="${XR_RUNTIME_JSON:-$HOME/monado/build/openxr_monado-dev.json}"
  exec godot --path . res://study/desktop_review.tscn "$@" -- --monado
fi
exec godot --xr-mode off --path . res://study/desktop_review.tscn "$@"
