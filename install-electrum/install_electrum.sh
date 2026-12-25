#!/usr/bin/env bash
# install_electrum.sh
# Usage: ./install_electrum.sh [Electrum-X.Y.Z-x86_64.AppImage]
# Expects in the same folder:
#   - the AppImage (auto-detected if no argument is given)
#   - <AppImage>.asc   (signature file from electrum.org, may contain several signatures)
#   - ThomasV.asc      (public key from electrum.org)
#
# Requires a valid signature from ThomasV's key (fingerprint below), then installs
# the AppImage to ~/.local/lib/electrum/ with a launcher at ~/.local/bin/electrum.
# On systems without FUSE 2 (Ubuntu 24.04+ / 26.04 default), the launcher falls
# back to APPIMAGE_EXTRACT_AND_RUN=1.
#
# IMPORTANT: confirm EXPECTED_FPR yourself against electrum.org and at
# least one other trusted source before relying on this script.

set -euo pipefail

EXPECTED_FPR="6694D8DE7BE8EE5631BED9502BD5824B7F9470E6"

if [ "$#" -gt 1 ]; then
    echo "Usage: $0 [Electrum-AppImage-file]" >&2
    exit 1
fi

if [ "$#" -eq 1 ]; then
    APPIMAGE="$1"
else
    shopt -s nullglob
    candidates=( ./*.AppImage )
    shopt -u nullglob
    if [ "${#candidates[@]}" -ne 1 ]; then
        echo "Error: pass the AppImage as argument (found ${#candidates[@]} candidates)" >&2
        exit 1
    fi
    APPIMAGE="${candidates[0]}"
fi

SIG="${APPIMAGE}.asc"
KEY="ThomasV.asc"

for f in "$APPIMAGE" "$SIG" "$KEY"; do
    if [ ! -f "$f" ]; then
        echo "Error: missing file '$f'" >&2
        exit 1
    fi
done

# Temporary keyring so your main GPG keyring stays untouched
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
chmod 700 "$GNUPGHOME"

echo "Importing signing key..."
gpg --quiet --import "$KEY" 2>/dev/null

IMPORTED_FPRS="$(gpg --with-colons --fingerprint | awk -F: '/^fpr/ {print $10}')"
echo "Imported key fingerprints:"
echo "$IMPORTED_FPRS" | sed 's/^/  /'

if ! echo "$IMPORTED_FPRS" | grep -qx "$EXPECTED_FPR"; then
    echo "ERROR: expected key $EXPECTED_FPR not found in imported keys." >&2
    exit 1
fi

echo
echo "Verifying signature (other developers' signatures may show"
echo "'No public key'; that is normal and can be ignored)..."
echo
gpg --verify "$SIG" "$APPIMAGE" || true

# Machine-readable check: require a VALIDSIG from the expected key
STATUS="$(gpg --status-fd 1 --verify "$SIG" "$APPIMAGE" 2>/dev/null || true)"

if echo "$STATUS" | awk -v fpr="$EXPECTED_FPR" \
    '$1=="[GNUPG:]" && $2=="VALIDSIG" && $NF==fpr {found=1} END {exit !found}'; then
    echo
    echo "OK: valid signature from key $EXPECTED_FPR"
else
    echo
    echo "SIGNATURE VERIFICATION FAILED: no valid signature from the expected key." >&2
    echo "Do NOT run this file." >&2
    exit 1
fi

# Install AppImage (owner-only)
LIBDIR="$HOME/.local/lib/electrum"
BINDIR="$HOME/.local/bin"
mkdir -p "$LIBDIR" "$BINDIR"
install -m 700 "$APPIMAGE" "$LIBDIR/electrum.AppImage"

# Launcher: use FUSE if libfuse2 is available, otherwise extract-and-run
cat > "$BINDIR/electrum" <<'EOF'
#!/bin/sh
APPIMAGE="$HOME/.local/lib/electrum/electrum.AppImage"
if command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q 'libfuse\.so\.2'; then
    exec "$APPIMAGE" "$@"
else
    export APPIMAGE_EXTRACT_AND_RUN=1
    exec "$APPIMAGE" "$@"
fi
EOF
chmod 700 "$BINDIR/electrum"

echo
echo "Installed to $BINDIR/electrum"
echo "Run it with: $BINDIR/electrum"
if ! ldconfig -p 2>/dev/null | grep -q 'libfuse\.so\.2'; then
    echo
    echo "NOTE: libfuse2 not detected. The launcher will use slow extract-and-run mode."
    echo "      For faster starts: sudo apt install libfuse2t64"
fi
