#!/usr/bin/env python3
"""
gen_wallets.py

Reads BIP39 mnemonics (one per line) from test-seeds.txt and, for each one,
derives the account-level wallet for the standard BIP44 / BIP49 / BIP84 /
BIP86 paths.

Outputs (in ./wallets by default):
  * <seedNN>_<fingerprint>_bip<purpose>.electrum.json
        Electrum wallet file (BIP44 -> xpub, BIP49 -> ypub, BIP84 -> zpub).
        Contains the account xprv unless --watch-only is used.
        A BIP86 (Taproot) file is written too, but Electrum cannot use it:
        Electrum has no taproot support, so importing it would give a normal
        segwit wallet with WRONG addresses. Keep it for backup or taproot-aware
        tools (BTCPay, Sparrow).
  * btcpay-import.json / btcpay-import.txt
        Public-only data for BTCPay Server: derivation scheme string,
        root fingerprint and account key path for every wallet.

Input file format (test-seeds.txt):
  * one BIP39 mnemonic per line (12/15/18/21/24 words)
  * blank lines and lines starting with '#' are ignored

Usage:
  python gen_wallets.py
  python gen_wallets.py --input test-seeds.txt --outdir wallets
  python gen_wallets.py --watch-only          # no private keys in Electrum files
  python gen_wallets.py --testnet             # testnet coin type (1')
  python gen_wallets.py --passphrase "secret" # optional BIP39 passphrase

WARNING: Output files may contain private keys. Only use this with test seeds
or on a trusted, offline machine.
"""

import argparse
import json
import os
import sys
from pathlib import Path

from bip_utils import (
    Bip32Slip10Secp256k1,
    Bip39MnemonicValidator,
    Bip39SeedGenerator,
    Bip44,
    Bip44Coins,
    Bip49,
    Bip49Coins,
    Bip84,
    Bip84Coins,
    Bip86,
    Bip86Coins,
)

# purpose -> configuration
SCHEMES = {
    44: {
        "cls": Bip44,
        "main": Bip44Coins.BITCOIN,
        "test": Bip44Coins.BITCOIN_TESTNET,
        "label": "legacy (P2PKH)",
        "btcpay_suffix": "-[legacy]",   # xpub -> force legacy P2PKH in BTCPay
        "electrum": True,               # xpub -> Electrum p2pkh
    },
    49: {
        "cls": Bip49,
        "main": Bip49Coins.BITCOIN,
        "test": Bip49Coins.BITCOIN_TESTNET,
        "label": "nested segwit (P2SH-P2WPKH)",
        "btcpay_suffix": "",            # ypub is already self-describing
        "electrum": True,               # ypub -> Electrum p2wpkh-p2sh
    },
    84: {
        "cls": Bip84,
        "main": Bip84Coins.BITCOIN,
        "test": Bip84Coins.BITCOIN_TESTNET,
        "label": "native segwit (P2WPKH)",
        "btcpay_suffix": "",            # zpub is already self-describing
        "electrum": True,               # zpub -> Electrum p2wpkh
    },
    86: {
        "cls": Bip86,
        "main": Bip86Coins.BITCOIN,
        "test": Bip86Coins.BITCOIN_TESTNET,
        "label": "taproot (P2TR)",
        "btcpay_suffix": "-[taproot]",  # xpub -> taproot in BTCPay
        "electrum": True,               # file is written, but see electrum_warning
        "electrum_warning": (
            "Electrum does not support taproot. Importing this file gives a "
            "normal segwit wallet with WRONG addresses - keep it for backup / "
            "taproot-aware tools (BTCPay, Sparrow) only."
        ),
    },
}


def read_mnemonics(path: Path):
    """Yield (line_number, mnemonic) for each non-empty, non-comment line."""
    with path.open("r", encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, start=1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            # normalise whitespace and case
            mnemonic = " ".join(line.lower().split())
            yield lineno, mnemonic


def write_private_file(path: Path, content: str):
    """Write a file readable only by the current user (where supported)."""
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(content)


def build_electrum_wallet(xpub, xprv, derivation, fingerprint, watch_only):
    """Build an Electrum standard-wallet JSON structure (best effort)."""
    keystore = {
        "type": "bip32",
        "xpub": xpub,
        "derivation": derivation,
        "root_fingerprint": fingerprint,
        "pw_hash_version": 1,
    }
    if not watch_only:
        keystore["xprv"] = xprv
    return {
        "keystore": keystore,
        "wallet_type": "standard",
        "use_encryption": False,
        "seed_version": 52,
        "stored_height": 0,
    }


def derive_account(seed_bytes, purpose, testnet, account):
    """Return (xpub, xprv, path) for the account node of the given purpose."""
    cfg = SCHEMES[purpose]
    coin = cfg["test"] if testnet else cfg["main"]
    coin_type = 1 if testnet else 0

    ctx = cfg["cls"].FromSeed(seed_bytes, coin)
    acct = ctx.Purpose().Coin().Account(account)

    xpub = acct.PublicKey().ToExtended()
    xprv = acct.PrivateKey().ToExtended()
    path = f"m/{purpose}'/{coin_type}'/{account}'"
    return xpub, xprv, path


def main():
    parser = argparse.ArgumentParser(
        description="Generate Electrum / BTCPay importable wallets from BIP39 seeds."
    )
    parser.add_argument("--input", default="test-seeds.txt", help="seed file (default: test-seeds.txt)")
    parser.add_argument("--outdir", default="wallets", help="output directory (default: wallets)")
    parser.add_argument("--passphrase", default="", help="optional BIP39 passphrase applied to all seeds")
    parser.add_argument("--account", type=int, default=0, help="account index (default: 0)")
    parser.add_argument("--testnet", action="store_true", help="use testnet coin type / key versions")
    parser.add_argument("--watch-only", action="store_true", help="omit private keys from Electrum files")
    args = parser.parse_args()

    input_path = Path(args.input)
    if not input_path.is_file():
        print(f"Error: input file '{input_path}' not found.", file=sys.stderr)
        sys.exit(1)

    purposes = [44, 49, 84, 86]

    outdir = Path(args.outdir)
    outdir.mkdir(parents=True, exist_ok=True)

    validator = Bip39MnemonicValidator()
    btcpay_entries = []
    seen = set()
    seed_counter = 0

    for lineno, mnemonic in read_mnemonics(input_path):
        if mnemonic in seen:
            print(f"[line {lineno}] duplicate seed, skipping")
            continue
        seen.add(mnemonic)

        if not validator.IsValid(mnemonic):
            print(f"[line {lineno}] invalid BIP39 mnemonic (bad word or checksum), skipping")
            continue

        seed_counter += 1
        seed_bytes = Bip39SeedGenerator(mnemonic).Generate(args.passphrase)

        # Master (root) fingerprint, used by Electrum and BTCPay
        master = Bip32Slip10Secp256k1.FromSeed(seed_bytes)
        fingerprint = master.PublicKey().FingerPrint().ToHex()

        print(f"[line {lineno}] seed #{seed_counter:02d}  fingerprint {fingerprint}")

        for purpose in purposes:
            cfg = SCHEMES[purpose]
            xpub, xprv, path = derive_account(seed_bytes, purpose, args.testnet, args.account)

            # ---- Electrum wallet file ----
            if cfg["electrum"]:
                wallet = build_electrum_wallet(xpub, xprv, path, fingerprint, args.watch_only)
                fname = f"seed{seed_counter:02d}_{fingerprint}_bip{purpose}.electrum.json"
                write_private_file(outdir / fname, json.dumps(wallet, indent=4))
                print(f"    BIP{purpose}: wrote {fname}")
                if cfg.get("electrum_warning"):
                    print(f"             WARNING: {cfg['electrum_warning']}")
            else:
                print(f"    BIP{purpose}: no Electrum file (Electrum does not support {cfg['label']})")

            # ---- BTCPay entry (public data only) ----
            btcpay_entries.append(
                {
                    "seed_line": lineno,
                    "seed_index": seed_counter,
                    "root_fingerprint": fingerprint,
                    "purpose": purpose,
                    "script_type": cfg["label"],
                    "account_key_path": path[2:],  # BTCPay wants it without the leading "m/"
                    "extended_public_key": xpub,
                    "derivation_scheme": xpub + cfg["btcpay_suffix"],
                }
            )

    if not btcpay_entries:
        print("No valid seeds found, nothing written.", file=sys.stderr)
        sys.exit(1)

    # BTCPay JSON (public data only)
    with (outdir / "btcpay-import.json").open("w", encoding="utf-8") as fh:
        json.dump(btcpay_entries, fh, indent=4)

    # BTCPay human-readable text
    lines = [
        "BTCPay Server import data",
        "Store settings -> Wallet -> Connect an existing wallet -> Enter extended public key",
        "Paste 'Derivation scheme'; optionally fill in fingerprint and account key path.",
        "",
    ]
    for e in btcpay_entries:
        lines += [
            f"Seed #{e['seed_index']:02d} (file line {e['seed_line']}) - BIP{e['purpose']} {e['script_type']}",
            f"  Derivation scheme : {e['derivation_scheme']}",
            f"  Root fingerprint  : {e['root_fingerprint']}",
            f"  Account key path  : {e['account_key_path']}",
            "",
        ]
    (outdir / "btcpay-import.txt").write_text("\n".join(lines), encoding="utf-8")

    print()
    print(f"Done. {seed_counter} seed(s) processed, output in '{outdir}/'.")
    if not args.watch_only:
        print("NOTE: Electrum files contain private keys. Handle them accordingly.")


if __name__ == "__main__":
    main()
