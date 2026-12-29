#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../Resources/Fonts"

# shasum -c alone can silently ignore a malformed or truncated entry.
locked=$(grep -E '^[0-9a-f]{64}  ' FONTS.lock | cut -c67-)
for file in 'Geist[wght].ttf' 'GeistMono[wght].ttf' OFL.txt; do
    if ! grep -Fxq "$file" <<< "$locked" || [ ! -f "$file" ]; then
        echo "Missing font resource or checksum: $file" >&2
        exit 1
    fi
done
shasum -a 256 -c FONTS.lock
