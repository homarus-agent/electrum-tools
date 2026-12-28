# Electrum tools

Everything Electrum-related lives under this directory, grouped by workflow.
The tools intentionally stay in separate subdirectories because they have
different trust boundaries and dependency models.

| Directory | What it does | Dependencies |
|---|---|---|
| [`electrum-bip84/`](electrum-bip84/) | Single-wallet offline workflow: generate a new BIP39 seed or restore an existing one, create an encrypted signing wallet + a watch-only BIP84 wallet, and print receive addresses | `electrum`, `jq`, `python3` (stdlib only) |
| [`electrum-generate-bip39-wallets/`](electrum-generate-bip39-wallets/) | Batch tool: derive many BIP39 seeds on BIP44/49/84/86 into Electrum wallet files and BTCPay import data | `uv` + `bip_utils` |
| [`install-electrum/`](install-electrum/) | Verify the Electrum AppImage signature against ThomasV's key and install it under `~/.local` | `gpg` |

## Which one do I want?

- **Create or restore one wallet on an offline machine** → `electrum-bip84/create_electrum_wallet.sh`
  (use `--restore` for an existing mnemonic). It is stdlib-only Python on purpose:
  no pip/uv install is needed for the code that touches seeds, and it derives
  BIP39/BIP84 `zprv`/`zpub` itself, so `bip_utils` is not needed for one wallet.
- **Process a list of seeds / export to BTCPay / BIP44/49/86** → `electrum-generate-bip39-wallets/`.
- **Install or verify the Electrum binary itself** → `install-electrum/`.

## Security

- The `electrum-bip84` signing wallet and the batch Electrum files contain
  private keys. Treat them as secrets; `wallets/` output is gitignored.
- The watch-only wallets and BTCPay import files contain public keys only.
- Only the `electrum-bip84` helper is dependency-free; the batch tool pulls
  `bip_utils` through `uv`, so only run it where that is acceptable.

## Donations

If you find this project useful, you can support its development with Bitcoin.

```
bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d
```

Scan or tap:

![Bitcoin donation QR code](bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d.png)

## Disclaimer

Educational software, provided as-is with no warranties. Use at your own risk.