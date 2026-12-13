#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
demo=$(mktemp -d)
trap 'rm -rf "$demo"' EXIT
mkdir -p "$demo/Sites/"{claude-omlx-launcher,design-system,coffee-store,studio-site}
HOME="$demo" ./build/SwiftTests --render
