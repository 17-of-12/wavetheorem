#!/usr/bin/env bash
# check-privilege.sh - no mutating systemctl without sudo -n, anywhere in this tree's automation.
#
# A bare `systemctl kill|stop|start|restart|reload|enable|disable|daemon-reload` is polkit action
# org.freedesktop.systemd1.manage-units for a non-root caller, and `pkcheck` on this host answers
# auth_admin_keep: it always asks, and it asks the logged-in desktop session rather than the service.
# On 2026-12-12 07:38:21 that put an authorisation dialog on Shawn's screen for a service nobody was
# sitting in front of -- and this tree's window drivers stop and start the production unit on every
# card window, so an unanswered dialog there does not merely annoy: it leaves a restore path stuck
# and the card held.
#
# The pattern catches four shapes, each of which a narrower form missed in testing on the sibling
# fleet-filter tree:
#   1. `systemctl restart x`
#   2. `/usr/bin/systemctl restart x`          (path prefix)
#   3. `["/usr/bin/systemctl","restart","x"]`  (quoted argv; the separator class, not a space)
#   4. `` `/bin/systemctl stop x` ``           (any non-word character before the word, so a
#                                              backtick, quote, bracket or comma counts while
#                                              `mysystemctl` does not)
# `sudo -n` is exempt in every spelling, including `["sudo","-n","systemctl",...]`, via a 20-character
# window between the three tokens.
#
# Usage: check-privilege.sh [ROOT ...]   (default: this repository's scripts/, tools/ and bin/)
# Exit:  0 clean, 1 findings, 2 usage.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)

roots=("$@")
if [ "${#roots[@]}" -eq 0 ]; then
    for d in scripts tools bin; do
        [ -d "$repo/$d" ] && roots+=("$repo/$d")
    done
fi
[ "${#roots[@]}" -gt 0 ] || { echo "check-privilege: nothing to scan" >&2; exit 2; }

# Double-quoted so the class can carry a literal single quote.
pattern="(^|[^[:alnum:]_.-])([^[:space:]]*/)?systemctl[\"',[:space:]]+(kill|stop|start|restart|reload|enable|disable|mask|unmask|daemon-reload)"

hits=$(
    grep -rnE "$pattern" "${roots[@]}" 2>/dev/null \
        | grep -vP 'sudo.{0,20}-n.{0,20}systemctl' \
        | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' \
        | grep -vE '(^|/)check-privilege\.sh:' \
        || true
)

if [ -n "$hits" ]; then
    echo "a mutating systemctl without sudo -n becomes a polkit dialog:"
    printf '%s\n' "$hits"
    echo "use: sudo -n systemctl ... (a bare call asks the desktop session, which cannot answer)"
    exit 1
fi
echo "no mutating systemctl outside sudo -n"
