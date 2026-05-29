#!/usr/bin/env bash
# Orchestrator: run the full Nix VM test matrix.
#
# Sequentially boots a macOS VM (Tart, vm-test-nix-foundation.sh) and a
# Linux VM (Lima, vm-test-nix-linux.sh), collects exit codes, prints a
# combined report.
#
# Usage:
#   bash _test/vm-test-nix.sh              # run both
#   bash _test/vm-test-nix.sh macos        # run only macOS
#   bash _test/vm-test-nix.sh linux        # run only Linux
#
# Requires: tart (macOS leg), lima (Linux leg).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${LOG_DIR:-/tmp/vm-test-nix-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$LOG_DIR"

RUN_MACOS=true
RUN_LINUX=true
case "${1:-}" in
  macos) RUN_LINUX=false ;;
  linux) RUN_MACOS=false ;;
  ""|both) ;;
  *) echo "Usage: $0 [macos|linux|both]"; exit 2 ;;
esac

MACOS_RC=0
LINUX_RC=0

set -o pipefail

if $RUN_MACOS; then
  echo "======================================================================"
  echo "  Leg 1/2: macOS (Tart) — darwin-rebuild switch in VM"
  echo "  Log: $LOG_DIR/macos.log"
  echo "======================================================================"
  bash "$SCRIPT_DIR/vm-test-nix-foundation.sh" 2>&1 | tee "$LOG_DIR/macos.log"
  MACOS_RC=${PIPESTATUS[0]}
fi

if $RUN_LINUX; then
  echo ""
  echo "======================================================================"
  echo "  Leg 2/2: Linux (Lima) — flake eval + cross-platform darwin eval"
  echo "  Log: $LOG_DIR/linux.log"
  echo "======================================================================"
  bash "$SCRIPT_DIR/vm-test-nix-linux.sh" 2>&1 | tee "$LOG_DIR/linux.log"
  LINUX_RC=${PIPESTATUS[0]}
fi

echo ""
echo "======================================================================"
echo "  Summary"
echo "======================================================================"
$RUN_MACOS && printf "  macOS (Tart):  %s\n" "$([[ $MACOS_RC -eq 0 ]] && echo "PASS ✓" || echo "FAIL ✗ (rc=$MACOS_RC)")"
$RUN_LINUX && printf "  Linux (Lima):  %s\n" "$([[ $LINUX_RC -eq 0 ]] && echo "PASS ✓" || echo "FAIL ✗ (rc=$LINUX_RC)")"
echo "  Logs:          $LOG_DIR"
echo "======================================================================"

[[ $MACOS_RC -eq 0 && $LINUX_RC -eq 0 ]] || exit 1
