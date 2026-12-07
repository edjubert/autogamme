#!/bin/bash
# Lance le CLI Rust auto_sheet depuis n'importe quel dossier.
# Usage : rust/scripts/auto_sheet.sh <source | --rerender DIR | --render-tab DIR> [options]
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --release -p auto-sheet-cli >/dev/null
exec target/release/auto-sheet-cli "$@"
