#!/usr/bin/env bash
# Fix Waydroid no-internet: UFW + nftables + dnsmasq
set -euo pipefail

NFT_CONF=/etc/nftables.conf
NET_SH=/usr/lib/waydroid/data/scripts/waydroid-net.sh
BACKUP_NFT="/etc/nftables.conf.bak.$(date +%Y%m%d%H%M%S)"
BACKUP_NET="${NET_SH}.bak.$(date +%Y%m%d%H%M%S)"

if [[ $EUID -ne 0 ]]; then
  echo "Run with: sudo $0"
  exit 1
fi

echo "==> UFW: cho phép waydroid0 (DHCP/DNS/forward)"
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow in on waydroid0 comment "waydroid dhcp/dns" || true
  ufw route allow in on waydroid0 comment "waydroid forward in" || true
  ufw route allow out on waydroid0 comment "waydroid forward out" || true
  ufw reload || true
  ufw status verbose | head -40
else
  echo "UFW không active — bỏ qua"
fi

echo "==> Backup nftables -> $BACKUP_NFT"
cp -a "$NFT_CONF" "$BACKUP_NFT"

echo "==> Cập nhật /etc/nftables.conf (cho phép waydroid0) nếu nftables service dùng file này"
cat > "$NFT_CONF" <<'EOF'
#!/usr/bin/nft -f
# vim:set ts=2 sw=2 et:

destroy table inet filter
table inet filter {
  chain input {
    type filter hook input priority filter
    policy drop

    ct state invalid drop comment "early drop of invalid connections"
    ct state {established, related} accept comment "allow tracked connections"
    iif lo accept comment "allow from loopback"
    meta l4proto { icmp, icmpv6 } accept comment "allow icmp"
    tcp dport ssh accept comment "allow sshd"
    iifname "waydroid0" accept comment "allow waydroid (DHCP/DNS)"
    pkttype host limit rate 5/second counter reject with icmpx type admin-prohibited
    counter
  }
  chain forward {
    type filter hook forward priority filter
    policy drop

    ct state {established, related} accept comment "allow tracked forward"
    iifname "waydroid0" accept comment "allow waydroid forward out"
    oifname "waydroid0" accept comment "allow waydroid forward in"
  }
}
EOF
# Chỉ nạp nếu nftables.service đang dùng — tránh đụng UFW khi inactive
if systemctl is-active --quiet nftables; then
  nft -f "$NFT_CONF"
fi
sysctl -w net.ipv4.ip_forward=1 >/dev/null

echo "==> Patch waydroid-net.sh: --bind-dynamic + --no-ping"
if [[ -f "$NET_SH" ]]; then
  cp -a "$NET_SH" "$BACKUP_NET"
  sed -i 's/--bind-interfaces/--bind-dynamic/g' "$NET_SH"
  if ! grep -q -- '--no-ping' "$NET_SH"; then
    sed -i 's/--dhcp-authoritative/--dhcp-authoritative --no-ping/g' "$NET_SH"
  fi
  sed -i 's/LXC_DHCP_PING="true"/LXC_DHCP_PING="false"/' "$NET_SH"
fi

touch /var/lib/misc/dnsmasq.waydroid0.leases
chown dnsmasq:dnsmasq /var/lib/misc/dnsmasq.waydroid0.leases 2>/dev/null || true

echo "==> Restart waydroid-net (không restart container)"
"$NET_SH" stop 2>/dev/null || true
rm -f /run/waydroid-lxc/network_up
"$NET_SH" start
ip link set waydroid0 up || true

echo "==> Kiểm tra"
ip -br addr show waydroid0 || true
pgrep -a dnsmasq | grep -E 'waydroid|192.168.240' || true

echo
echo "Xong phần root. Trong terminal user (không sudo), chạy:"
echo "  export DBUS_SESSION_BUS_ADDRESS=\${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/\$UID/bus}"
echo "  waydroid session stop"
echo "  waydroid session start"
echo "  waydroid status"
