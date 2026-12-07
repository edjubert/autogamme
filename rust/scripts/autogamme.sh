#!/bin/bash
# Lance le CLI Rust autogamme depuis n'importe quel dossier.
# Usage : rust/scripts/autogamme.sh <source | --rerender DIR | --render-tab DIR> [options]
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release -p autogamme >/dev/null
exec target/release/autogamme "$@"
