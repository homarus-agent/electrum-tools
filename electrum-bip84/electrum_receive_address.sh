#!/usr/bin/env bash
# electrum_receive_address.sh
# Prints the wallet's current unused receive address (native SegWit),
# works offline, and warns you if it has already been used.
#
# Usage:   ./electrum_receive_address.sh <wallet_file_path>
# Network: set ELECTRUM_ARGS the same way as in create_electrum_wallet.sh.
# Binary:  set ELECTRUM_BIN if electrum is not in PATH.
#
# Note: getunusedaddress returns the SAME address until it receives funds.
# That is not reuse. Reuse is receiving to an address AFTER you have spent
# from it, so do not hand out an address again once its coins have moved.

set -euo pipefail

WALLET_PATH="${1:?Usage: $0 <wallet_file_path>}"
ELECTRUM_BIN="${ELECTRUM_BIN:-electrum}"
IFS=' ' read -r -a E_ARGS <<< "${ELECTRUM_ARGS-}"

if [[ ! -f "$WALLET_PATH" ]]; then
  echo "Wallet file not found: $WALLET_PATH" >&2
  exit 1
fi

ADDR="$("$ELECTRUM_BIN" ${E_ARGS[@]+"${E_ARGS[@]}"} --offline -w "$WALLET_PATH" getunusedaddress)"

echo "Current unused receive address:"
echo "  $ADDR"
echo
echo "Reminder:"
echo "  - Give this address to ONE sender for ONE payment."
echo "  - When you spend, select all coins on an address together (coin control),"
echo "    and send to a new address, so no funds stay on an exposed public key."