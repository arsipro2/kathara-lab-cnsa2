#!/bin/bash
# IEEE 802.1X NAC - OVS authorization gate
# VLAN 40 - single NAC client

set -u

BRIDGE="s1"

echo "Waiting for NAC client EAPOL frame..."

while true; do
    MAC=$(timeout 10 tcpdump -i eth6 -e -nn -l -c 1 \
        'ether proto 0x888e' 2>/dev/null \
        | grep -Eo '([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}' \
        | head -n 1)

    if [[ "$MAC" =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]]; then
        break
    fi
done

echo "Detected NAC client MAC: $MAC"

PORT=$(ovs-vsctl get Interface nac-ovs ofport)

if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [ "$PORT" -le 0 ]; then
    echo "ERROR: Invalid NAC port: $PORT"
    exit 1
fi

# Block unauthenticated traffic in both directions
ovs-ofctl -O OpenFlow13 add-flow "$BRIDGE" \
    "priority=210,in_port=$PORT,actions=drop"

ovs-ofctl -O OpenFlow13 add-flow "$BRIDGE" \
    "priority=210,dl_dst=$MAC,actions=drop"

AUTH=0

while true; do
    STATUS=$(hostapd_cli -p /run/hostapd -i eth6 sta "$MAC" 2>/dev/null)

    if echo "$STATUS" | grep -q '\[AUTHORIZED\]'; then
        if [ "$AUTH" -eq 0 ]; then
            ovs-ofctl -O OpenFlow13 add-flow "$BRIDGE" \
                "priority=220,in_port=$PORT,actions=NORMAL"

            ovs-ofctl -O OpenFlow13 add-flow "$BRIDGE" \
                "priority=220,dl_dst=$MAC,actions=NORMAL"

            AUTH=1
            echo "AUTHORIZED $MAC"
        fi
    elif [ "$AUTH" -eq 1 ]; then
        ovs-ofctl -O OpenFlow13 --strict del-flows "$BRIDGE" \
            "priority=220,in_port=$PORT"

        ovs-ofctl -O OpenFlow13 --strict del-flows "$BRIDGE" \
            "priority=220,dl_dst=$MAC"

        AUTH=0
        echo "UNAUTHORIZED $MAC"
    fi

    sleep 1
done