#!/usr/bin/env bash
# create_electrum_wallet.sh
# Creates TWO native SegWit (P2WPKH) BIP84 Electrum wallets from one BIP39
# seed, in offline mode, in ./wallet/:
#
#   <YYYYMMDDHHMM>-bip84_signing    full wallet (encrypted seed + account zprv)
#   <YYYYMMDDHHMM>-bip84_watchonly  read-only wallet (account zpub, no secrets)
#
# By default a new BIP39 seed is generated and printed ONCE so you can write
# it down. With --restore, an existing BIP39 mnemonic (and optional passphrase)
# is prompted for instead and the seed is not printed.
#
# Derivation path:
#   mainnet: m/84'/0'/0'  (BIP84)
#   testnet/signet/regtest: m/84'/1'/0'
#
# Usage:   ./create_electrum_wallet.sh [--restore]
# Network: mainnet by default. For testing set ELECTRUM_ARGS, e.g.
#          ELECTRUM_ARGS="--testnet" ./create_electrum_wallet.sh
# Binary:  set ELECTRUM_BIN if electrum is not in PATH (e.g. an AppImage path).
# Requires: electrum (4.x), jq, python3, and the helper files next to this script
#           (electrum_bip84.py and bip39_english.txt).
# Run it in a private terminal session.

set -euo pipefail
umask 077

usage() {
  echo "Usage: $0 [--restore]"
  echo
  echo "Creates in ./wallet/:"
  echo "  <YYYYMMDDHHMM>-bip84_signing    full wallet (encrypted)"
  echo "  <YYYYMMDDHHMM>-bip84_watchonly  read-only wallet"
  echo
  echo "  --restore   restore an existing BIP39 mnemonic instead of generating one"
}

RESTORE=0
if [[ $# -gt 0 ]]; then
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --restore)
      RESTORE=1
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
fi
if [[ $# -gt 1 ]]; then
  usage >&2
  exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ELECTRUM_BIN="${ELECTRUM_BIN:-electrum}"
PYTHON_BIN="${PYTHON_BIN:-python3}"
IFS=' ' read -r -a E_ARGS <<< "${ELECTRUM_ARGS-}"

electrum_cli() {
  "$ELECTRUM_BIN" ${E_ARGS[@]+"${E_ARGS[@]}"} "$@"
}

if ! command -v jq >/dev/null 2>&1; then
  echo "jq is required. Install it first (e.g. sudo apt install jq)." >&2
  exit 1
fi

if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  echo "python3 is required (for BIP39/BIP84 key generation)." >&2
  exit 1
fi

BIP84_HELPER="$SCRIPT_DIR/electrum_bip84.py"
WORDLIST="$SCRIPT_DIR/bip39_english.txt"
if [[ ! -f "$BIP84_HELPER" || ! -f "$WORDLIST" ]]; then
  echo "Missing helper files: $BIP84_HELPER and/or $WORDLIST" >&2
  exit 1
fi

WALLET_DIR="$PWD/wallet"
STAMP="$(date +%Y%m%d%H%M)"
SIGNING_WALLET="$WALLET_DIR/${STAMP}-bip84_signing"
WATCHONLY_WALLET="$WALLET_DIR/${STAMP}-bip84_watchonly"

if [[ -e "$SIGNING_WALLET" || -e "$WATCHONLY_WALLET" ]]; then
  echo "Refusing to overwrite existing wallet file(s) for timestamp $STAMP:" >&2
  echo "  $SIGNING_WALLET" >&2
  echo "  $WATCHONLY_WALLET" >&2
  exit 1
fi

mkdir -p "$WALLET_DIR"

COIN_TYPE=0
BIP84_NETWORK="mainnet"
for arg in ${E_ARGS[@]+"${E_ARGS[@]}"}; do
  case "$arg" in
    --testnet|--testnet4|--signet|--regtest)
      COIN_TYPE=1
      BIP84_NETWORK="testnet"
      ;;
  esac
done

patch_wallet_metadata() {
  local wallet="$1"
  local derivation="$2"
  local root_fp="$3"
  local seed="${4-}"
  local tmp="${wallet}.tmp.$$"

  if [[ -n "$seed" ]]; then
    if ! jq --arg derivation "$derivation" \
            --arg root_fp "$root_fp" \
            --rawfile seed <(printf '%s' "$seed") \
            '.keystore.derivation = $derivation
             | .keystore.root_fingerprint = $root_fp
             | .keystore.seed = $seed' "$wallet" > "$tmp"; then
      rm -f -- "$tmp"
      return 1
    fi
  else
    if ! jq --arg derivation "$derivation" \
            --arg root_fp "$root_fp" \
            '.keystore.derivation = $derivation
             | .keystore.root_fingerprint = $root_fp' "$wallet" > "$tmp"; then
      rm -f -- "$tmp"
      return 1
    fi
  fi
  chmod 600 "$tmp"
  mv -f -- "$tmp" "$wallet"
}

if [[ "$RESTORE" -eq 1 ]]; then
  echo "Restoring from an existing BIP39 mnemonic (input hidden)..."
  IFS= read -r -s -p "BIP39 mnemonic: " SEED_INPUT
  echo
  if [[ -z "${SEED_INPUT// /}" ]]; then
    echo "Error: empty mnemonic." >&2
    exit 1
  fi
  IFS= read -r -s -p "BIP39 passphrase (Enter for none): " PASSPHRASE_INPUT
  echo
  BIP84_JSON="$(printf '%s\n%s\n' "$SEED_INPUT" "$PASSPHRASE_INPUT" | \
    "$PYTHON_BIN" "$BIP84_HELPER" --wordlist "$WORDLIST" \
    --coin-type "$COIN_TYPE" --network "$BIP84_NETWORK" --restore-stdin)" || {
      echo "Error: could not derive BIP84 keys from the supplied mnemonic." >&2
      exit 1
    }
  unset SEED_INPUT PASSPHRASE_INPUT
else
  echo "Generating a BIP39 seed and BIP84 account keys..."
  BIP84_JSON="$("$PYTHON_BIN" "$BIP84_HELPER" --wordlist "$WORDLIST" \
    --coin-type "$COIN_TYPE" --network "$BIP84_NETWORK")" || {
      echo "Error: could not generate BIP39/BIP84 keys." >&2
      exit 1
    }
fi
SEED="$(printf '%s' "$BIP84_JSON" | jq -r '.mnemonic')"
XPRV="$(printf '%s' "$BIP84_JSON" | jq -r '.xprv')"
XPUB="$(printf '%s' "$BIP84_JSON" | jq -r '.xpub')"
DERIVATION="$(printf '%s' "$BIP84_JSON" | jq -r '.derivation')"
ROOT_FP="$(printf '%s' "$BIP84_JSON" | jq -r '.root_fingerprint')"
unset BIP84_JSON

echo "Derivation path: $DERIVATION"
echo
echo "Creating signing wallet:    $SIGNING_WALLET"
echo "Creating watch-only wallet: $WATCHONLY_WALLET"
echo

electrum_cli --offline -w "$SIGNING_WALLET" restore "$XPRV" --encrypt_file false >/dev/null
unset XPRV
patch_wallet_metadata "$SIGNING_WALLET" "$DERIVATION" "$ROOT_FP" "$SEED"

electrum_cli --offline -w "$WATCHONLY_WALLET" restore "$XPUB" --encrypt_file false >/dev/null
unset XPUB
patch_wallet_metadata "$WATCHONLY_WALLET" "$DERIVATION" "$ROOT_FP"

echo "Checking that both wallets derive the same first receive address..."
SIGN_ADDR="$(electrum_cli --offline -w "$SIGNING_WALLET" getunusedaddress)"
WATCH_ADDR="$(electrum_cli --offline -w "$WATCHONLY_WALLET" getunusedaddress)"
if [[ "$SIGN_ADDR" != "$WATCH_ADDR" ]]; then
  echo "ERROR: signing and watch-only wallets derived different addresses." >&2
  echo "Signing:    $SIGN_ADDR" >&2
  echo "Watch-only: $WATCH_ADDR" >&2
  exit 1
fi
ADDR="$WATCH_ADDR"

if [[ "$ADDR" =~ ^(bc|tb|bcrt)1q ]]; then
  echo "OK: first unused address is native SegWit (P2WPKH): $ADDR"
else
  echo "WARNING: the address does not start with bc1q/tb1q/bcrt1q: $ADDR" >&2
  echo "Do not use these wallets until you understand why." >&2
  exit 1
fi

echo
echo "Encrypting the signing wallet. Electrum will ask you twice for a password."
echo "Use a strong one, and do not leave it empty."
echo
electrum_cli --offline -w "$SIGNING_WALLET" password --password "" >/dev/null

if [[ "$RESTORE" -eq 0 ]]; then
  echo
  echo "================ WRITE THIS SEED DOWN ON PAPER ================"
  echo "$SEED"
  echo "================================================================"
  echo "Anyone with this seed controls your coins. Do not photograph it,"
  echo "type it into a cloud note, or store it in a password manager."
  echo
  read -r -p "Press Enter after you have written it down (the screen will be cleared)..." _
  unset SEED
  clear
else
  unset SEED
fi

echo "Created wallets in: $WALLET_DIR"
echo "  Signing (encrypted full): $SIGNING_WALLET"
echo "  Watch-only (no keys):     $WATCHONLY_WALLET"
echo "First unused address: $ADDR"
echo
echo "The watch-only wallet contains no seed or private keys and can be kept"
echo "on your online machine to receive coins and track the balance."
echo "Keep the paper seed offline; to spend, use the signing wallet or restore"
echo "the BIP39 seed in a BIP84-compatible wallet."
echo
echo "To confirm the signing wallet is encrypted, run:"
echo "  $ELECTRUM_BIN ${ELECTRUM_ARGS-} --offline -w \"$SIGNING_WALLET\" getmpk"
echo "It should ask for your password before printing the master public key."
echo
echo "To open the watch-only wallet online"
echo "electrum  -w wallet/202612240957-bip84_watchonly"
echo
