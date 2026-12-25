#!/usr/bin/env bash
# Open every wallet in a directory (default: wallets/) at once, in parallel.
#
# Usage:
#   ./open-all-wallets.sh                      # open wallets/
#   ./open-all-wallets.sh --input-dir DIR      # open DIR/seed*.electrum.json
#
# How this works (checked against the installed Electrum 4.x AppImage):
#   - Only ONE electrum process may run per data dir (~/.electrum). The first
#     `electrum --wallet ...` wins the lock; every other call attaches to it
#     over RPC and opens its wallet as an extra window of that same process.
#   - A GUI instance runs a *minimal* RPC server (only "ping" and "gui"), and
#     until its Qt GUI is fully constructed it answers attach attempts with
#     "error: Electrum is running in daemon mode. Please stop the daemon first."
#   - `electrum daemon status` does not exist in this version, so we can't poll
#     readiness that way; instead we just retry each attach until it succeeds.
set -u

# ---- arguments -------------------------------------------------------------
input_dir=wallets
while [[ $# -gt 0 ]]; do
    case $1 in
        --input-dir)
            [[ $# -ge 2 && -n $2 ]] || { echo "Error: --input-dir needs a directory argument" >&2; exit 1; }
            input_dir=$2; shift 2 ;;
        --input-dir=*)
            input_dir=${1#*=}; shift ;;
        *)
            echo "Usage: $0 [--input-dir DIR]   (default: wallets)" >&2
            exit 1 ;;
    esac
done
if [[ ! -d $input_dir ]]; then
    echo "Error: input dir '$input_dir' does not exist." >&2
    exit 1
fi

shopt -s nullglob
wallets=("$input_dir"/seed*.electrum.json)

if [[ ${#wallets[@]} -eq 0 ]]; then
    echo "No wallets found in $input_dir/" >&2
    exit 1
fi

# Extra flags for every electrum call, e.g. ELECTRUM_FLAGS="--testnet".
flags=(${ELECTRUM_FLAGS:-})

# The first wallet starts the one long-lived process.
first="${wallets[0]}"
echo "==> Opening: $first"
electrum "${flags[@]}" --wallet "$first" &

# The rest attach to that process, retrying while the first GUI starts up.
for wallet in "${wallets[@]:1}"; do
    (
        for _ in {1..60}; do
            out=$(electrum "${flags[@]}" --wallet "$wallet" 2>&1) \
                && { echo "==> Opened:  $wallet"; exit 0; }
            case $out in
                *"daemon mode"*|*"Daemon not running"*|*"DaemonNotRunning"*)
                    # First GUI not ready yet; jittered sleep so all the
                    # retries don't hit the RPC server in lockstep.
                    sleep "1.0$(printf '%03d' $((RANDOM % 500)))" ;;
                *)
                    echo "==> Failed:  $wallet" >&2
                    printf '%s\n' "$out" >&2
                    exit 1 ;;
            esac
        done
        echo "==> Gave up on: $wallet (first GUI never became ready)" >&2
        echo "(is a headless daemon running? try: electrum ${flags[*]} daemon stop)" >&2
        exit 1
    ) &
done

# All windows live in the first process; this returns once it is closed.
wait
