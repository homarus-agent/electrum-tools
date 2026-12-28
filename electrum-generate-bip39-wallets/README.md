# generate-electrum-wallets

Batch tool. For a single wallet (generate or restore), see
[`../electrum-bip84/`](../electrum-bip84/).

Reads BIP39 mnemonics (one per line) from `test-seeds.txt` and derives the
account-level wallet for each seed on the standard BIP44 / BIP49 / BIP84 /
BIP86 paths. For every seed it writes:

- **Electrum wallet files** (`wallets/seedNN_<fingerprint>_bipNN.electrum.json`) —
  openable in Electrum for BIP44 (xpub), BIP49 (ypub) and BIP84 (zpub).
  A BIP86 (taproot) file is written too, but **Electrum does not support
  taproot**: importing it gives a normal segwit wallet with *wrong* addresses.
  Keep the BIP86 files for backup or taproot-aware tools (BTCPay, Sparrow).
- **BTCPay import files** (`wallets/btcpay-import.json` and `.txt`) — public-only
  data: derivation scheme, root fingerprint and account key path (includes BIP86
  taproot, which BTCPay does support).

## Requirements

- [uv](https://docs.astral.sh/uv/) (Python is managed automatically)

## Install

```bash
uv sync
```

## Run

```bash
uv run gen_wallets.py
```

Output is written to `./wallets/` by default.

### Options

```bash
uv run gen_wallets.py --watch-only          # no private keys in Electrum files
uv run gen_wallets.py --testnet             # testnet coin type (1')
uv run gen_wallets.py --account 1           # account index (default: 0)
uv run gen_wallets.py --passphrase "secret" # optional BIP39 passphrase (applies to all seeds)
uv run gen_wallets.py --input my-seeds.txt --outdir my-wallets
```

## Input format

One BIP39 mnemonic per line (12/15/18/21/24 words). Blank lines and lines
starting with `#` are ignored. See `test-seeds.txt` for an example using the
well-known public test vector — never use it with real funds.

## ⚠️ Security warning

By default the Electrum wallet files contain the account **xprv (private key)**.
Treat them as secrets: only use test seeds, or run this on a trusted, offline
machine, and never commit the `wallets/` directory. The BTCPay import files are
public-only and safe to move around. Use `--watch-only` to omit private keys.

## Donations

If you find this project useful, you can support its development with Bitcoin.

```
bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d
```

Scan or tap:

![Bitcoin donation QR code](bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d.png)

## Disclaimer

Educational software, provided as-is with no warranties. Use at your own risk.