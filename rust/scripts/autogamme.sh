#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release -p autogamme >/dev/null
exec target/release/autogamme "$@"
