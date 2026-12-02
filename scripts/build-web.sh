#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR/Web"

if [ ! -d node_modules ]; then
  npm install
fi

npm run build
echo "Built React H5 bundle -> App/Resources/WebDist"
