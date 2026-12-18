#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$ROOT_DIR/.tmp"
RAW_PNG="$OUT_DIR/window_view_raw.png"
OUT_PNG="$OUT_DIR/window_view.png"

mkdir -p "$OUT_DIR"

WINDOW_ID="$(swift -e '
import CoreGraphics
import Foundation

let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    exit(1)
}
for win in list {
    let owner = (win[kCGWindowOwnerName as String] as? String) ?? ""
    let layer = (win[kCGWindowLayer as String] as? Int) ?? -1
    if layer == 0 && owner.localizedCaseInsensitiveContains("Godot") {
        if let num = win[kCGWindowNumber as String] as? Int {
            print(num)
            exit(0)
        }
    }
}
exit(2)
' 2>/dev/null || true)"

if [[ -z "$WINDOW_ID" ]]; then
  echo "ERROR: No on-screen Godot window found." >&2
  exit 1
fi

screencapture -x -o -l "$WINDOW_ID" "$RAW_PNG"
sips -Z 1280 "$RAW_PNG" --out "$OUT_PNG" >/dev/null
rm -f "$RAW_PNG"

echo "Captured Godot window ($WINDOW_ID) -> $OUT_PNG"
