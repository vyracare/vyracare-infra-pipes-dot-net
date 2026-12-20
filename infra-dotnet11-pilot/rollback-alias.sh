#!/usr/bin/env bash
set -euo pipefail

readonly FUNCTION_NAME="vyracare-dotnet11-pilot-dev"
readonly ALIAS_NAME="dotnet11-pilot"

if [[ $# -gt 1 ]]; then
  echo "usage: $0 [previous-numeric-version]" >&2
  exit 2
fi

if [[ $# -eq 1 ]]; then
  previous_version="$1"
  if [[ ! "$previous_version" =~ ^[0-9]+$ ]]; then
    echo "previous version must be a numeric published version" >&2
    exit 2
  fi
  exec aws lambda update-alias \
    --function-name "$FUNCTION_NAME" \
    --name "$ALIAS_NAME" \
    --function-version "$previous_version"
fi

exec aws lambda delete-alias \
  --function-name "$FUNCTION_NAME" \
  --name "$ALIAS_NAME"
