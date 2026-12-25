#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

resolve_godot() {
  if [[ -n "${GODOT_BIN:-}" && -x "$GODOT_BIN" ]]; then
    echo "$GODOT_BIN"
    return 0
  fi
  if command -v mise >/dev/null 2>&1; then
    local mise_bin
    if mise_bin="$(mise which godot 2>/dev/null || true)" && [[ -n "$mise_bin" && -x "$mise_bin" ]]; then
      echo "$mise_bin"
      return 0
    fi
    if mise_bin="$(mise which Godot 2>/dev/null || true)" && [[ -n "$mise_bin" && -x "$mise_bin" ]]; then
      echo "$mise_bin"
      return 0
    fi
  fi
  for candidate in godot godot4 Godot Godot_v4.8-stable_linux.x86_64; do
    if command -v "$candidate" >/dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  echo "ERROR: godot binary not found via GODOT_BIN, mise, or PATH." >&2
  exit 1
}

GODOT_BIN="$(resolve_godot)"
echo "Using Godot: $GODOT_BIN ($("$GODOT_BIN" --version))"

echo "[1/4] Importing project resources and class_name cache..."
"$GODOT_BIN" --headless --path "$ROOT_DIR" --import >/dev/null 2>&1 || {
  "$GODOT_BIN" --headless --path "$ROOT_DIR" --import
  exit 1
}

echo "[2/4] Syntax-checking all GDScript files under scripts/ and tests/..."
SCRIPT_COUNT=0
while IFS= read -r script_file; do
  [[ -z "$script_file" ]] && continue
  SCRIPT_COUNT=$((SCRIPT_COUNT + 1))
  output="$("$GODOT_BIN" --headless --path "$ROOT_DIR" --check-only --script "$script_file" 2>&1)" || {
    echo "FAIL syntax check: $script_file" >&2
    echo "$output" >&2
    exit 1
  }
  if echo "$output" | grep -Eq "Parse Error|SCRIPT ERROR"; then
    echo "FAIL script error in: $script_file" >&2
    echo "$output" >&2
    exit 1
  fi
done < <(find scripts tests -type f -name '*.gd' | sort)

if [[ "$SCRIPT_COUNT" -eq 0 ]]; then
  echo "ERROR: no .gd files found to check." >&2
  exit 1
fi
echo "  Checked $SCRIPT_COUNT scripts cleanly."

echo "[3/4] Smoke-testing main scene headless startup (--quit-after 30)..."
smoke_output="$("$GODOT_BIN" --headless --path "$ROOT_DIR" --quit-after 30 2>&1)" || {
  echo "FAIL headless main scene startup" >&2
  echo "$smoke_output" >&2
  exit 1
}
if echo "$smoke_output" | grep -Eq "Parse Error|SCRIPT ERROR"; then
  echo "FAIL runtime script error during headless startup:" >&2
  echo "$smoke_output" >&2
  exit 1
fi

echo "[4/4] Running headless physics & FSM automated test suite..."
test_output="$("$GODOT_BIN" --headless --path "$ROOT_DIR" res://tests/test_runner.tscn 2>&1)" || {
  echo "$test_output" >&2
  exit 1
}
echo "$test_output" | grep -E "^(\[PASS\]|\[FAIL\]|===)" || echo "$test_output"
if echo "$test_output" | grep -Eq "\[FAIL\]|Parse Error|SCRIPT ERROR"; then
  echo "FAIL headless test suite reported errors." >&2
  exit 1
fi
if ! echo "$test_output" | grep -Eq "^=== Test Summary: [1-9][0-9]* passed, 0 failed ==="; then
  echo "FAIL headless test suite did not report passing tests (0-tests-ran guard)." >&2
  exit 1
fi

echo "ALL CHECKS PASSED."
