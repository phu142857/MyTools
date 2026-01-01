#!/bin/bash

# Script to reset HTTP proxy settings on Android devices via ADB
# Used when WiFi shows: "connected to device, can't provide internet"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Reset Android HTTP Proxy Settings${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Check ADB availability
if ! command -v adb &> /dev/null; then
    echo -e "${RED}[ERROR] ADB not found${NC}"
    echo -e "${YELLOW}Install with: sudo apt-get install android-tools-adb${NC}"
    exit 1
fi

# Start ADB server
adb start-server > /dev/null 2>&1

# Get connected devices
devices=$(adb devices | grep -v "List" | grep "device$" | awk '{print $1}')

if [ -z "$devices" ]; then
    echo -e "${YELLOW}[WARNING] No ADB devices found${NC}"
    echo -e "${YELLOW}Make sure:${NC}"
    echo "  1. USB debugging is enabled"
    echo "  2. Device is connected via USB"
    echo "  3. Computer is authorized on the device"
    exit 1
fi

# Convert to array
device_array=()
while IFS= read -r device; do
    if [ -n "$device" ]; then
        device_array+=("$device")
    fi
done <<< "$devices"

# Auto-select if only one device
if [ ${#device_array[@]} -eq 1 ]; then
    SELECTED_DEVICE="${device_array[0]}"
    echo -e "${BLUE}[INFO] One device detected: $SELECTED_DEVICE${NC}"
else
    echo -e "${GREEN}[INFO] ${#device_array[@]} devices detected:${NC}"
    echo ""

    index=1
    for device in "${device_array[@]}"; do
        model=$(adb -s "$device" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
        echo -e "  ${CYAN}[$index]${NC} $device"
        if [ -n "$model" ]; then
            echo -e "      Model: $model"
        fi
        echo ""
        ((index++))
    done

    echo -e "${BLUE}Select device (1-${#device_array[@]}):${NC} "
    read -r selection

    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#device_array[@]} ]; then
        echo -e "${RED}[ERROR] Invalid selection${NC}"
        exit 1
    fi

    SELECTED_DEVICE="${device_array[$((selection - 1))]}"
fi

echo ""
echo -e "${BLUE}[INFO] Resetting proxy settings on device: $SELECTED_DEVICE${NC}"

# Check current proxy
current_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r')

if [ "$current_proxy" = "null" ] || [ -z "$current_proxy" ]; then
    echo -e "${GREEN}[INFO] No proxy is currently configured${NC}"
else
    echo -e "${YELLOW}[INFO] Current proxy: $current_proxy${NC}"
fi

# Remove port forwarding (if any)
echo -e "${BLUE}[INFO] Removing port forwarding...${NC}"
adb -s "$SELECTED_DEVICE" reverse --remove-all 2>/dev/null
echo -e "${GREEN}[SUCCESS] Port forwarding removed${NC}"

# Remove proxy settings (Android 13+ compatible)
echo -e "${BLUE}[INFO] Clearing proxy settings (Android 13+ compatible)...${NC}"

# Method 1: Delete
adb -s "$SELECTED_DEVICE" shell settings delete global http_proxy 2>/dev/null
sleep 0.5

# Method 2: Set empty value
adb -s "$SELECTED_DEVICE" shell settings put global http_proxy :0 2>/dev/null
sleep 0.5

# Method 3: Delete again
adb -s "$SELECTED_DEVICE" shell settings delete global http_proxy 2>/dev/null
sleep 0.5

# Verify
new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ] || [ "$new_proxy" = ":0" ]; then
    echo -e "${GREEN}[SUCCESS] Proxy settings cleared${NC}"
else
    echo -e "${YELLOW}[WARNING] Proxy still exists: $new_proxy, trying alternative method...${NC}"
    adb -s "$SELECTED_DEVICE" shell settings put global http_proxy "" 2>/dev/null
    sleep 1
    new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
    if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ]; then
        echo -e "${GREEN}[SUCCESS] Proxy settings cleared${NC}"
    else
        echo -e "${RED}[ERROR] Failed to completely clear proxy settings: $new_proxy${NC}"
        echo -e "${YELLOW}[INFO] Try rebooting the device${NC}"
    fi
fi

# Final verification
new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ]; then
    echo -e "${GREEN}[SUCCESS] Proxy reset completed successfully!${NC}"
    echo ""
    echo -e "${YELLOW}[NOTE] You may need to:${NC}"
    echo "  1. Toggle WiFi off and on"
    echo "  2. Reconnect to the WiFi network"
    echo "  3. Reboot the device"
else
    echo -e "${YELLOW}[WARNING] Proxy still present: $new_proxy${NC}"
    echo -e "${YELLOW}Try rebooting the device${NC}"
fi

echo ""
echo -e "${GREEN}Done!${NC}"
