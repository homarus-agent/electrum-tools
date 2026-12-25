#!/usr/bin/env python3
"""Generate or restore a BIP39 mnemonic and BIP84 (m/84'/coin'/0') account keys.

Stdlib only. Outputs one JSON object on stdout:
  {"mnemonic", "derivation", "root_fingerprint", "xprv", "xpub"}

By default a new random mnemonic is generated. With --restore-stdin, the
mnemonic and optional passphrase are read as two lines from stdin instead
(use --restore with create_electrum_wallet.sh, which prompts hidden).

The xprv/xpub use SLIP-132 headers (zprv/zpub on mainnet, vprv/vpub on
testnet-like networks) so Electrum treats them as native SegWit (P2WPKH).
"""

import argparse
import hashlib
import hmac
import json
import secrets
import sys
from pathlib import Path

SECP256K1_P = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F
SECP256K1_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
G = (
    0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
    0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8,
)
HARDENED = 0x80000000

VERSIONS = {
    "mainnet": {"xprv": 0x04B2430C, "xpub": 0x04B24746},  # zprv / zpub
    "testnet": {"xprv": 0x045F18BC, "xpub": 0x045F1CF6},  # vprv / vpub
}

B58_ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"


def load_wordlist(path: Path) -> list[str]:
    words = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if len(words) != 2048 or len(set(words)) != 2048:
        raise ValueError(f"expected 2048 unique BIP39 words in {path}")
    return words


def generate_mnemonic(wordlist: list[str], words: int) -> str:
    if words not in (12, 15, 18, 21, 24):
        raise ValueError("word count must be 12, 15, 18, 21, or 24")
    checksum_bits = words * 11 // 33
    entropy_bits = words * 11 - checksum_bits
    entropy = secrets.token_bytes(entropy_bits // 8)
    checksum = hashlib.sha256(entropy).digest()[0] >> (8 - checksum_bits)
    combined = (int.from_bytes(entropy, "big") << checksum_bits) | checksum
    indices = [
        (combined >> (11 * (words - 1 - i))) & 0x7FF
        for i in range(words)
    ]
    return " ".join(wordlist[i] for i in indices)


def validate_mnemonic(mnemonic: str, wordlist: list[str]) -> str:
    words = mnemonic.strip().lower().split()
    if len(words) not in (12, 15, 18, 21, 24):
        raise ValueError("word count must be 12, 15, 18, 21, or 24")
    index = {word: i for i, word in enumerate(wordlist)}
    value = 0
    for word in words:
        if word not in index:
            raise ValueError(f"word not in BIP39 English wordlist: {word!r}")
        value = (value << 11) | index[word]
    checksum_bits = len(words) * 11 // 33
    entropy_bits = len(words) * 11 - checksum_bits
    entropy = (value >> checksum_bits).to_bytes(entropy_bits // 8, "big")
    checksum = value & ((1 << checksum_bits) - 1)
    expected = hashlib.sha256(entropy).digest()[0] >> (8 - checksum_bits)
    if checksum != expected:
        raise ValueError("invalid BIP39 mnemonic checksum")
    return " ".join(words)


def mnemonic_to_seed(mnemonic: str, passphrase: str = "") -> bytes:
    return hashlib.pbkdf2_hmac(
        "sha512",
        mnemonic.encode("utf-8"),
        b"mnemonic" + passphrase.encode("utf-8"),
        2048,
        dklen=64,
    )


def sha256(data: bytes) -> bytes:
    return hashlib.sha256(data).digest()


def hash160(data: bytes) -> bytes:
    return hashlib.new("ripemd160", sha256(data)).digest()


def point_add(p1, p2):
    if p1 is None:
        return p2
    if p2 is None:
        return p1
    x1, y1 = p1
    x2, y2 = p2
    if x1 == x2:
        if (y1 + y2) % SECP256K1_P == 0:
            return None
        lam = (3 * x1 * x1) * pow(2 * y1, SECP256K1_P - 2, SECP256K1_P) % SECP256K1_P
    else:
        lam = (y2 - y1) * pow(x2 - x1, SECP256K1_P - 2, SECP256K1_P) % SECP256K1_P
    x3 = (lam * lam - x1 - x2) % SECP256K1_P
    y3 = (lam * (x1 - x3) - y1) % SECP256K1_P
    return x3, y3


def point_mul(k: int):
    result = None
    addend = G
    while k:
        if k & 1:
            result = point_add(result, addend)
        addend = point_add(addend, addend)
        k >>= 1
    return result


def compressed_pubkey(k: int) -> bytes:
    x, y = point_mul(k)
    return bytes([2 + (y & 1)]) + x.to_bytes(32, "big")


def master_from_seed(seed: bytes) -> tuple[int, bytes]:
    digest = hmac.new(b"Bitcoin seed", seed, hashlib.sha512).digest()
    k = int.from_bytes(digest[:32], "big")
    if k == 0 or k >= SECP256K1_N:
        raise ValueError("invalid master key")
    return k, digest[32:]


def ckd_priv(k: int, chaincode: bytes, index: int) -> tuple[int, bytes]:
    if index < HARDENED:
        raise ValueError("only hardened derivation is supported")
    data = b"\x00" + k.to_bytes(32, "big") + index.to_bytes(4, "big")
    digest = hmac.new(chaincode, data, hashlib.sha512).digest()
    il = int.from_bytes(digest[:32], "big")
    child = (il + k) % SECP256K1_N
    if il >= SECP256K1_N or child == 0:
        raise ValueError("invalid child key")
    return child, digest[32:]


def b58check(payload: bytes) -> str:
    data = payload + sha256(sha256(payload))[:4]
    n = int.from_bytes(data, "big")
    out = ""
    while n:
        n, rem = divmod(n, 58)
        out = B58_ALPHABET[rem] + out
    pad = len(data) - len(data.lstrip(b"\x00"))
    return "1" * pad + out


def serialize_xkey(version: int, depth: int, parent_fp: bytes, child_number: int,
                   chaincode: bytes, keydata: bytes) -> str:
    payload = (
        version.to_bytes(4, "big")
        + bytes([depth])
        + parent_fp
        + child_number.to_bytes(4, "big")
        + chaincode
        + keydata
    )
    return b58check(payload)


def derive_bip84(mnemonic: str, coin_type: int, network: str, passphrase: str = "") -> dict:
    seed = mnemonic_to_seed(mnemonic, passphrase)
    master_k, chaincode = master_from_seed(seed)
    root_fp = hash160(compressed_pubkey(master_k))[:4]

    path = [84 + HARDENED, coin_type + HARDENED, 0 + HARDENED]
    k = master_k
    depth = 0
    parent_fp = b"\x00" * 4
    child_number = 0
    for index in path:
        parent_fp = hash160(compressed_pubkey(k))[:4]
        k, chaincode = ckd_priv(k, chaincode, index)
        depth += 1
        child_number = index

    versions = VERSIONS[network]
    xprv = serialize_xkey(
        versions["xprv"], depth, parent_fp, child_number, chaincode,
        b"\x00" + k.to_bytes(32, "big"),
    )
    xpub = serialize_xkey(
        versions["xpub"], depth, parent_fp, child_number, chaincode,
        compressed_pubkey(k),
    )
    derivation = "m/84'/%d'/0'" % coin_type
    return {
        "mnemonic": mnemonic,
        "derivation": derivation,
        "root_fingerprint": root_fp.hex(),
        "xprv": xprv,
        "xpub": xpub,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--wordlist", required=True, type=Path)
    parser.add_argument("--coin-type", type=int, default=0)
    parser.add_argument("--network", choices=("mainnet", "testnet"), default="mainnet")
    parser.add_argument("--words", type=int, default=12)
    parser.add_argument(
        "--restore-stdin",
        action="store_true",
        help="read existing mnemonic (line 1) and passphrase (line 2) from stdin",
    )
    args = parser.parse_args()

    wordlist = load_wordlist(args.wordlist)
    passphrase = ""
    if args.restore_stdin:
        mnemonic = sys.stdin.readline()
        passphrase = sys.stdin.readline().rstrip("\r\n")
        try:
            mnemonic = validate_mnemonic(mnemonic, wordlist)
        except ValueError as exc:
            print(f"Error: {exc}", file=sys.stderr)
            return 1
    else:
        mnemonic = generate_mnemonic(wordlist, args.words)
    try:
        result = derive_bip84(mnemonic, args.coin_type, args.network, passphrase)
    except ValueError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    json.dump(result, sys.stdout)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
