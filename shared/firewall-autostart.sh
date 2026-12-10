#!/bin/ash
set -e

LOG_FILE="/var/log/openwrt-configurations.log"
mkdir -p /tmp/log /var/log

{
    echo "Starting OpenWrt with saved UCI configuration..."

    # Захватываем адрес Docker до того, как netifd изменит eth1.
    WAN_CIDR=$(ip -4 addr show dev eth1 2>/dev/null |
        awk '$1 == "inet" { print $2; exit }')

    WAN_GATEWAY=$(ip -4 route show 2>/dev/null | awk '
        $1 == "default" {
            gateway = ""; device = ""
            for (i = 2; i < NF; i++) {
                if ($i == "via") gateway = $(i + 1)
                if ($i == "dev") device = $(i + 1)
            }
            if (device == "eth1" && gateway != "") {
                print gateway
                exit
            }
        }')

    if [ -z "$WAN_CIDR" ] || [ -z "$WAN_GATEWAY" ]; then
        echo "ERROR: Cannot capture Docker address/gateway on eth1."
        exit 1
    fi

    WAN_IPADDR=${WAN_CIDR%/*}
    WAN_PREFIX=${WAN_CIDR#*/}
    WAN_NETMASK=$(awk -v prefix="$WAN_PREFIX" 'BEGIN {
        if (prefix !~ /^[0-9]+$/ || prefix > 32) exit 1
        for (i = 0; i < 4; i++) {
            bits = prefix > 8 ? 8 : prefix
            if (bits < 0) bits = 0
            printf "%s%d", i ? "." : "", 256 - 2 ^ (8 - bits)
            prefix -= bits
        }
        print ""
    }')

    echo "Docker WAN: $WAN_IPADDR/$WAN_PREFIX via $WAN_GATEWAY"

    # Исправление dnsmasq в контейнере по-прежнему нужно после lclean.
    DNSMASQ_INIT="/etc/init.d/dnsmasq"
    if [ -f "$DNSMASQ_INIT" ]; then
        sed -i \
            -e '/^[[:space:]]*procd_add_jail /s/^/#/' \
            -e '/^[[:space:]]*procd_add_jail_mount/s/^/#/' \
            -e '/^[[:space:]]*\[ -e "\$hostsfile" \] && procd_add_jail_mount /s/^/#/' \
            "$DNSMASQ_INIT"
    fi

    attempts=0
    until ubus call network.interface dump >/dev/null 2>&1; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge 30 ]; then
            echo "ERROR: OpenWrt network service is not ready."
            exit 1
        fi
        sleep 1
    done

    # Меняем только WAN. VLAN, DHCP, firewall и WireGuard
    # берутся из сохранённого volume /etc/config.
    uci set network.wan='interface'
    uci set network.wan.proto='static'
    uci set network.wan.device='eth1'
    uci set network.wan.ipaddr="$WAN_IPADDR"
    uci set network.wan.netmask="$WAN_NETMASK"
    uci set network.wan.gateway="$WAN_GATEWAY"
    uci commit network

    /etc/init.d/network restart
    /etc/init.d/dnsmasq restart
    ifup wg0

    echo "nameserver 10.18.10.53" > /etc/resolv.conf
    echo "Saved OpenWrt configuration applied."
} >"$LOG_FILE" 2>&1

status=$?
cat "$LOG_FILE"
exit "$status"