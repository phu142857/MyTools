#!/usr/bin/env bash
# Fix virt-manager/libvirt no-internet: UFW blocks DHCP/forward on virbr0
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run with: sudo $0"
  exit 1
fi

BRIDGE=virbr0
NET=default

echo "==> UFW: cho phép $BRIDGE (DHCP/DNS/forward)"
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow in on "$BRIDGE" comment "libvirt dhcp/dns" || true
  ufw allow out on "$BRIDGE" comment "libvirt out" || true
  ufw route allow in on "$BRIDGE" comment "libvirt forward in" || true
  ufw route allow out on "$BRIDGE" comment "libvirt forward out" || true
  ufw allow in on "$BRIDGE" to any port 67 proto udp || true
  ufw allow in on "$BRIDGE" to any port 68 proto udp || true
  ufw allow in on "$BRIDGE" to any port 53 || true
  ufw reload || true
  echo "--- ufw status ---"
  ufw status verbose
else
  echo "UFW không active"
fi

echo "==> IP forward"
sysctl -w net.ipv4.ip_forward=1 >/dev/null

if command -v virsh >/dev/null; then
  echo "==> Đảm bảo libvirt network $NET đang active (không destroy khi VM đang chạy)"
  if ! virsh net-info "$NET" 2>/dev/null | grep -q "Active:.*yes"; then
    virsh net-start "$NET"
  fi
  virsh net-autostart "$NET" 2>/dev/null || true
fi

ip link set "$BRIDGE" up 2>/dev/null || true
# Gắn lại vnet* vào bridge nếu bị rớt sau thao tác mạng
for v in /sys/class/net/vnet*/uevent; do
  [[ -e "$v" ]] || continue
  ifn=$(basename "$(dirname "$v")")
  ip link set "$ifn" master "$BRIDGE" 2>/dev/null || true
  ip link set "$ifn" up 2>/dev/null || true
done
ip link set "$BRIDGE" up 2>/dev/null || true

echo "==> Kiểm tra"
ip -br addr show "$BRIDGE" || true
pgrep -a dnsmasq | grep -E 'libvirt|virbr|default.conf' || true
ss -ulnp | grep -E "virbr0|:67" || true

echo
echo "Xong. Trong Windows VM: Disable/Enable adapter hoặc ipconfig /renew"
echo "Kiểm tra:"
echo "  virsh -c qemu:///system domifaddr win10"
echo "  cat /var/lib/libvirt/dnsmasq/virbr0.status"
