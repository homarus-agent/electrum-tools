# electrum bip84 quantum-hidden

Helper scripts for creating and using **offline native SegWit (P2WPKH) BIP84** Electrum wallets.

The wallets use a **BIP39 seed** and BIP84 derivation:

- mainnet: `m/84'/0'/0'`
- testnet/signet/regtest: `m/84'/1'/0'`

## Electrum seed vs BIP39 seed

`electrum create --segwit` (or plain `electrum create`, since SegWit is the
default in modern Electrum) creates a native SegWit wallet, but with an
**Electrum-format seed** derived at `m/0'` (receiving) and `m/1'` (change) —
not BIP84 `m/84'/0'/0'`. That seed is not BIP39 and will not restore the same
addresses in BIP84-compatible wallets.

These scripts therefore generate or accept a **BIP39** mnemonic, derive the
account keys at `m/84'/0'/0'` (or `m/84'/1'/0'` on testnet), and restore those
keys into Electrum. Do not use `electrum create` if you need BIP39/BIP84
portability.

`create_electrum_wallet.sh` creates two wallets from the same seed in `./wallet/`:

- `<YYYYMMDDHHMM>-bip84_signing` — full wallet containing the encrypted seed and account zprv; can spend.
- `<YYYYMMDDHHMM>-bip84_watchonly` — read-only wallet containing only the account zpub; no private keys.

By default it generates a new BIP39 seed and prints it once so you can store it
on paper. With `--restore` it prompts (hidden) for an existing BIP39 mnemonic
and optional passphrase instead, derives the same two wallets, and does not
print the seed.

## Requirements

- `electrum` (4.x)
- `jq`
- `python3` (stdlib only, used for BIP39/BIP84 key generation and restore)
- `electrum_bip84.py` and `bip39_english.txt` kept next to `create_electrum_wallet.sh`

Set `ELECTRUM_BIN` if `electrum` is not in your `PATH`. Use `ELECTRUM_ARGS="--testnet"` to try it safely first.

## Usage

```sh
chmod +x *.sh electrum_bip84.py

# 1. Create both wallets in ./wallet/. You'll be asked to set a password for the signing wallet;
#    write down the seed it prints.
ELECTRUM_ARGS="--testnet" ./create_electrum_wallet.sh

# ...or restore both wallets from an existing BIP39 mnemonic instead:
ELECTRUM_ARGS="--testnet" ./create_electrum_wallet.sh --restore

# 2. Get a fresh receive address whenever you need one (drop ELECTRUM_ARGS for mainnet).
./electrum_receive_address.sh wallet/<YYYYMMDDHHMM>-bip84_watchonly
```

The seed is a standard BIP39 mnemonic, so it can be restored in other BIP84-compatible wallets using derivation path `m/84'/0'/0'` (or `m/84'/1'/0'` on testnet).

For the signing wallet, verify that the file is encrypted (it should prompt for your password):

```sh
electrum --offline -w wallet/<YYYYMMDDHHMM>-bip84_signing getmpk
```

## How restore works

`electrum restore` has no `--bip39` or `--derivation-path` flag, so it cannot
turn a BIP39 mnemonic into a BIP84 wallet by itself. Instead,
`create_electrum_wallet.sh`:

1. derives the account-level `zprv` (mainnet; `vprv` on testnet) and `zpub`
   (`vpub`) from the BIP39 seed via `electrum_bip84.py`,
2. imports the `zprv` into the signing wallet and the `zpub` into the
   watch-only wallet using `electrum restore --offline`,
3. writes the derivation path, root fingerprint, and (for the signing wallet)
   the seed into the wallet files so Electrum knows the keys are BIP84,
4. checks that both wallets derive the same `bc1q...` (or `tb1q...` /
   `bcrt1q...`) first address before encrypting the signing wallet.

The manual equivalent of step 2 is:

```sh
# Signing wallet (zprv derived at m/84'/0'/0')
electrum --offline restore "zprv..." -w ~/.electrum/wallets/my_bip84_signing

# Watch-only wallet (zpub derived at m/84'/0'/0')
electrum --offline restore "zpub..." -w ~/.electrum/wallets/my_bip84_watchonly
```

Prefer the script: raw `electrum restore` does not add the derivation/root
fingerprint metadata or encrypt the signing wallet. To verify, compare the
first `bc1q...` address from `getunusedaddress` (or `electrum_receive_address.sh`)
with `m/84'/0'/0'/0/0` in your source wallet.

## Security notes

- Anyone with the seed controls the coins. Write it on paper only — never photograph it or store it in a cloud note or password manager.
- The watch-only wallet contains no seed/private keys, so it is safe to keep on an online machine. Keep the paper seed and signing wallet offline and use them only when spending.
- Give each address to **one sender for one payment**.
- When spending, use coin control to spend all coins from an address at once, and send any change to a new address.

See the comments at the top of each script for full details.

## Donations

If you find this project useful, you can support its development with Bitcoin.

```
bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d
```

Scan or tap:

![Bitcoin donation QR code](bc1q6jskxdgjevhs407gw0th2k3tkzg092hsymu72d.png)

## Disclaimer

Educational software, provided as-is with no warranties. Use at your own risk.