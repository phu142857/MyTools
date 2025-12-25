#!/bin/bash

# Exit if not run as root
if [ "$EUID" -ne 0 ]; then
    echo "This script must be run as root. Try: sudo ./reset_deviceid.sh"
    exit 1
fi

echo "[INFO] Removing machine-id..."
rm -f /etc/machine-id
rm -f /var/lib/dbus/machine-id

echo "[INFO] Regenerating machine-id..."
systemd-machine-id-setup

echo "[INFO] Regenerating dbus UUID..."
dbus-uuidgen --ensure

echo "[SUCCESS] machine-id + dbus-id have been reset!"
echo "You should reboot for the changes to take full effect."

reboot
