#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$ROOT_DIR/.swift-format"

cd "$ROOT_DIR"

MODE="format"
if [[ "${1:-}" == "--check" ]]; then
    MODE="lint"
    shift
fi

if [[ $# -gt 0 ]]; then
    TARGETS=("$@")
else
    TARGETS=("Sources" "Tests")
fi

if [[ "$MODE" == "lint" ]]; then
    swift format lint --strict --parallel --configuration "$CONFIG" -r "${TARGETS[@]}"
else
    swift format format --in-place --parallel --configuration "$CONFIG" -r "${TARGETS[@]}"
fi
