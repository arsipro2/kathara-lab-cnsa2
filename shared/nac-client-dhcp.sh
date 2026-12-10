#!/bin/bash
# Poll actual wired supplicant authorization; do not rely on Wi-Fi CONNECTED event.
set -u
AUTH=0
while true; do
    if wpa_cli -i eth0 status 2>/dev/null | grep -qi '^suppPortStatus=Authorized$'; then
        if [ "$AUTH" -eq 0 ] || ! ip -4 -o addr show dev eth0 | grep -q ' inet '; then
        sleep 2
        if timeout 30 dhclient -1 -v eth0; then
            AUTH=1
        fi
    fi
    elif [ "$AUTH" -eq 1 ]; then
        dhclient -r eth0 2>/dev/null || true
        ip -4 addr flush dev eth0
        AUTH=0
    fi
    sleep 2
done
