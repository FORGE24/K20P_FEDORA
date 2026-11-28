#!/bin/sh
# Phone-side: bring the modem up, then probe ath10k (WiFi) and retry until the
# phy appears.  The order matters: ath10k's QMI handshake only completes once
# the modem has booted the WCSS, which needs rmtfs+tqftpserv first.
for i in $(seq 1 60); do
    systemctl is-active --quiet rmtfs && systemctl is-active --quiet tqftpserv && break
    sleep 1
done
for r in /sys/class/remoteproc/*/; do
    if [ "$(cat "$r/name" 2>/dev/null)" = modem ]; then
        echo start > "$r/state"
    fi
done
sleep 45
i=0
while [ $i -lt 10 ]; do
    modprobe ath10k_snoc 2>/dev/null
    sleep 5
    [ -e /sys/class/ieee80211/phy0 ] && exit 0
    echo 18800000.wifi > /sys/bus/platform/drivers/ath10k_snoc/unbind 2>/dev/null
    sleep 2
    echo 18800000.wifi > /sys/bus/platform/drivers/ath10k_snoc/bind 2>/dev/null
    sleep 5
    [ -e /sys/class/ieee80211/phy0 ] && exit 0
    i=$((i+1))
done
exit 0
