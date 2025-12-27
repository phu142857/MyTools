#!/bin/bash

# Mobile API Capture Tool
# Capture API calls from Android/iOS devices via ADB or WiFi connection
# Similar to Android Studio's network inspector

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color

# Configuration
PROXY_PORT=8080
MITM_PORT=8080
OUTPUT_DIR="$HOME/mobile_api_capture"
LOG_FILE="$OUTPUT_DIR/capture.log"
QR_CODE_FILE="$OUTPUT_DIR/proxy_qr.png"
MITM_CA_CERT="$HOME/.mitmproxy/mitmproxy-ca-cert.pem"
DEVICE_STATE_FILE="$OUTPUT_DIR/device_state.txt"

# Global variables
SELECTED_DEVICE=""
CONNECTION_TYPE=""
MITM_PID=""
ADB_FORWARD_PID=""
CURRENT_CAPTURE_FILE=""

# Create output directory if not exists
mkdir -p "$OUTPUT_DIR"

# Function to print header
print_header() {
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}Mobile API Capture Tool${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo ""
}

# Function to print section header
print_section() {
    local title="$1"
    echo -e "${CYAN}--- $title ---${NC}"
}

# Function to check if command exists
check_command() {
    if ! command -v "$1" &> /dev/null; then
        return 1
    fi
    return 0
}

# Function to check dependencies
check_dependencies() {
    local missing_deps=()
    
    if ! check_command adb; then
        missing_deps+=("adb (Android Debug Bridge)")
    fi
    
    if ! check_command mitmproxy; then
        missing_deps+=("mitmproxy")
    fi
    
    if ! check_command qrencode; then
        missing_deps+=("qrencode (for QR code generation)")
    fi
    
    if ! check_command python3; then
        missing_deps+=("python3")
    fi
    
    if [ ${#missing_deps[@]} -gt 0 ]; then
        echo -e "${RED}[ERROR] Missing dependencies:${NC}"
        for dep in "${missing_deps[@]}"; do
            echo -e "  ${RED}✗${NC} $dep"
        done
        echo ""
        echo -e "${YELLOW}Install instructions:${NC}"
        echo "  Ubuntu/Debian: sudo apt-get install android-tools-adb mitmproxy qrencode python3"
        echo "  Arch Linux: sudo pacman -S android-tools mitmproxy qrencode python"
        echo "  macOS: brew install android-platform-tools mitmproxy qrencode python3"
        return 1
    fi
    
    return 0
}

# Function to get local IP address
get_local_ip() {
    # Try to get IP from common network interfaces
    local ip=""
    
    # Try eth0, wlan0, en0, etc.
    for interface in eth0 wlan0 en0 enp0s3 enp0s8; do
        ip=$(ip addr show "$interface" 2>/dev/null | grep -oP 'inet \K[\d.]+' | head -1)
        if [ -n "$ip" ]; then
            echo "$ip"
            return 0
        fi
    done
    
    # Fallback: try hostname -I
    ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    if [ -n "$ip" ]; then
        echo "$ip"
        return 0
    fi
    
    # Last resort: try ifconfig
    ip=$(ifconfig 2>/dev/null | grep -oP 'inet \K[\d.]+' | grep -v '127.0.0.1' | head -1)
    if [ -n "$ip" ]; then
        echo "$ip"
        return 0
    fi
    
    echo "127.0.0.1"
}

# Function to list ADB devices
list_adb_devices() {
    print_section "Scanning for ADB devices"
    
    # Start ADB server if not running
    adb start-server > /dev/null 2>&1
    
    # Get list of devices
    local devices=$(adb devices | grep -v "List" | grep "device$" | awk '{print $1}')
    
    if [ -z "$devices" ]; then
        echo -e "${YELLOW}[WARNING] No devices found via ADB${NC}"
        echo -e "${YELLOW}Make sure:${NC}"
        echo "  1. USB debugging is enabled on your device"
        echo "  2. Device is connected via USB"
        echo "  3. You've authorized the computer on your device"
        return 1
    fi
    
    # Convert to array
    local device_array=()
    while IFS= read -r device; do
        if [ -n "$device" ]; then
            device_array+=("$device")
        fi
    done <<< "$devices"
    
    echo -e "${GREEN}[INFO] Found ${#device_array[@]} device(s):${NC}"
    echo ""
    
    local index=1
    for device in "${device_array[@]}"; do
        local model=$(adb -s "$device" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
        local android_version=$(adb -s "$device" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')
        echo -e "  ${CYAN}[$index]${NC} $device"
        if [ -n "$model" ]; then
            echo -e "      Model: $model"
        fi
        if [ -n "$android_version" ]; then
            echo -e "      Android: $android_version"
        fi
        echo ""
        ((index++))
    done
    
    # Let user select device
    echo -e "${BLUE}Select device (1-${#device_array[@]}):${NC} "
    read -r selection
    
    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#device_array[@]} ]; then
        echo -e "${RED}[ERROR] Invalid selection${NC}"
        return 1
    fi
    
    SELECTED_DEVICE="${device_array[$((selection - 1))]}"
    echo -e "${GREEN}[SUCCESS] Selected device: $SELECTED_DEVICE${NC}"
    return 0
}

# Function to setup ADB connection
setup_adb_connection() {
    print_section "Setting up ADB connection"
    
    if ! list_adb_devices; then
        return 1
    fi
    
    # Forward port from device to local machine
    echo -e "${BLUE}[INFO] Forwarding port $MITM_PORT...${NC}"
    adb -s "$SELECTED_DEVICE" reverse tcp:$MITM_PORT tcp:$MITM_PORT
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}[SUCCESS] Port forwarding established${NC}"
        
        # Set proxy on device
        echo -e "${BLUE}[INFO] Setting proxy on device...${NC}"
        local local_ip=$(get_local_ip)
        adb -s "$SELECTED_DEVICE" shell settings put global http_proxy "$local_ip:$MITM_PORT"
        
        if [ $? -eq 0 ]; then
            echo -e "${GREEN}[SUCCESS] Proxy configured on device${NC}"
            echo -e "${YELLOW}[NOTE] Proxy: $local_ip:$MITM_PORT${NC}"
            echo ""
            echo -e "${RED}═══════════════════════════════════════════════════════════${NC}"
            echo -e "${RED}⚠️  CẢNH BÁO QUAN TRỌNG:${NC}"
            echo -e "${RED}═══════════════════════════════════════════════════════════${NC}"
            echo -e "${YELLOW}• KHÔNG được tháo USB trước khi dừng script!${NC}"
            echo -e "${YELLOW}• Script sẽ TỰ ĐỘNG xóa proxy khi bạn dừng capture${NC}"
            echo -e "${YELLOW}• Nếu tháo USB trước, proxy sẽ vẫn còn và WiFi sẽ bị lỗi${NC}"
            echo -e "${YELLOW}• Nếu WiFi bị lỗi, kết nối USB lại và chạy option 6 hoặc ./reset_proxy.sh${NC}"
            echo -e "${RED}═══════════════════════════════════════════════════════════${NC}"
            echo ""
            CONNECTION_TYPE="adb"
            save_device_state
            return 0
        else
            echo -e "${YELLOW}[WARNING] Could not set proxy automatically${NC}"
            echo -e "${YELLOW}Please set proxy manually:${NC}"
            echo "  Host: $local_ip"
            echo "  Port: $MITM_PORT"
            CONNECTION_TYPE="adb"
            save_device_state
            return 0
        fi
    else
        echo -e "${RED}[ERROR] Failed to forward port${NC}"
        return 1
    fi
}

# Function to generate QR code for WiFi proxy
generate_wifi_qr() {
    print_section "Generating WiFi Proxy QR Code"
    
    local local_ip=$(get_local_ip)
    local proxy_url="http://$local_ip:$MITM_PORT"
    
    echo -e "${BLUE}[INFO] Local IP: $local_ip${NC}"
    echo -e "${BLUE}[INFO] Proxy Port: $MITM_PORT${NC}"
    echo ""
    
    # Generate QR code with proxy settings in a clear format
    local qr_text="HTTP Proxy Configuration
Host: $local_ip
Port: $MITM_PORT
Type: HTTP

Manual Setup Instructions:
1. Go to WiFi Settings
2. Long press your WiFi network
3. Select Modify/Advanced
4. Set Proxy: Manual
5. Hostname: $local_ip
6. Port: $MITM_PORT"
    
    echo -e "${BLUE}[INFO] Generating QR code...${NC}"
    echo "$qr_text" | qrencode -o "$QR_CODE_FILE" -s 10 -m 2
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}[SUCCESS] QR code generated: $QR_CODE_FILE${NC}"
        echo ""
        echo -e "${YELLOW}════════════════════════════════════════${NC}"
        echo -e "${YELLOW}Proxy Configuration:${NC}"
        echo -e "${YELLOW}════════════════════════════════════════${NC}"
        echo -e "  ${CYAN}Host:${NC} $local_ip"
        echo -e "  ${CYAN}Port:${NC} $MITM_PORT"
        echo -e "  ${CYAN}Type:${NC} HTTP"
        echo ""
        echo -e "${YELLOW}To connect via WiFi:${NC}"
        echo "  1. Open WiFi settings on your device"
        echo "  2. Long press on your WiFi network"
        echo "  3. Select 'Modify network' or 'Advanced options'"
        echo "  4. Set proxy to 'Manual'"
        echo "  5. Enter Host: $local_ip"
        echo "  6. Enter Port: $MITM_PORT"
        echo ""
        echo -e "${YELLOW}For iOS:${NC}"
        echo "  Settings > WiFi > (i) icon > Configure Proxy > Manual"
        echo ""
        echo -e "${YELLOW}For Android:${NC}"
        echo "  Settings > WiFi > Long press network > Modify > Advanced > Proxy"
        echo ""
        
        # Open QR code image automatically
        echo -e "${BLUE}[INFO] Opening QR code image...${NC}"
        
        if check_command xdg-open; then
            xdg-open "$QR_CODE_FILE" 2>/dev/null &
            echo -e "${GREEN}[SUCCESS] QR code image opened${NC}"
        elif check_command feh; then
            feh "$QR_CODE_FILE" 2>/dev/null &
            echo -e "${GREEN}[SUCCESS] QR code image opened${NC}"
        elif check_command eog; then
            eog "$QR_CODE_FILE" 2>/dev/null &
            echo -e "${GREEN}[SUCCESS] QR code image opened${NC}"
        else
            echo -e "${YELLOW}[INFO] QR code saved to: $QR_CODE_FILE${NC}"
            echo -e "${YELLOW}Open it manually to view the proxy configuration${NC}"
        fi
        
        CONNECTION_TYPE="wifi"
        return 0
    else
        echo -e "${RED}[ERROR] Failed to generate QR code${NC}"
        return 1
    fi
}

# Function to install mitmproxy certificate on device (ADB)
install_mitm_cert_adb() {
    if [ "$CONNECTION_TYPE" != "adb" ]; then
        return 0
    fi
    
    print_section "Installing mitmproxy Certificate"
    
    if [ ! -f "$MITM_CA_CERT" ]; then
        echo -e "${YELLOW}[WARNING] mitmproxy certificate not found at: $MITM_CA_CERT${NC}"
        echo -e "${YELLOW}Certificate will be generated when mitmproxy starts${NC}"
        return 0
    fi
    
    echo -e "${BLUE}[INFO] Installing certificate on device...${NC}"
    
    # Copy certificate to device
    adb -s "$SELECTED_DEVICE" push "$MITM_CA_CERT" /sdcard/mitmproxy-ca-cert.pem
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}[SUCCESS] Certificate copied to device${NC}"
        echo -e "${YELLOW}[NOTE] Please install the certificate manually:${NC}"
        echo "  1. Open Settings > Security > Install from storage"
        echo "  2. Select 'mitmproxy-ca-cert.pem' from Downloads"
        echo "  3. Name it 'mitmproxy' and set credential use to 'VPN and apps'"
    else
        echo -e "${YELLOW}[WARNING] Could not copy certificate automatically${NC}"
        echo -e "${YELLOW}Please install manually from: $MITM_CA_CERT${NC}"
    fi
}

# Function to start mitmproxy
start_mitmproxy() {
    print_section "Starting mitmproxy"
    
    # Check if port is already in use
    if lsof -Pi :$MITM_PORT -sTCP:LISTEN -t >/dev/null 2>&1 ; then
        echo -e "${YELLOW}[WARNING] Port $MITM_PORT is already in use${NC}"
        echo -e "${YELLOW}Do you want to kill the process? (y/n):${NC} "
        read -r answer
        if [ "$answer" = "y" ] || [ "$answer" = "Y" ]; then
            lsof -ti:$MITM_PORT | xargs kill -9 2>/dev/null
            sleep 1
        else
            echo -e "${RED}[ERROR] Cannot start mitmproxy on port $MITM_PORT${NC}"
            return 1
        fi
    fi
    
    # Create output file for captured requests
    CURRENT_CAPTURE_FILE="$OUTPUT_DIR/captured_requests_$(date +%Y%m%d_%H%M%S).txt"
    
    # Get script directory to find addon file
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local addon_file="$script_dir/mitmproxy_addon.py"
    
    # Check if addon file exists
    if [ ! -f "$addon_file" ]; then
        echo -e "${RED}[ERROR] mitmproxy addon not found: $addon_file${NC}"
        return 1
    fi
    
    echo -e "${BLUE}[INFO] Starting mitmproxy on port $MITM_PORT...${NC}"
    echo -e "${BLUE}[INFO] Output will be saved to: $CURRENT_CAPTURE_FILE${NC}"
    echo ""
    
    # Start mitmproxy in the background using the addon script
    # Pass output file as argument to the addon
    mitmdump -p $MITM_PORT \
        --set stream_large_bodies=1 \
        --set confdir="$HOME/.mitmproxy" \
        -s "$addon_file" "$CURRENT_CAPTURE_FILE" > "$LOG_FILE" 2>&1 &
    
    MITM_PID=$!
    
    # Wait a moment for mitmproxy to start
    sleep 2
    
    # Check if process is still running
    if ! kill -0 $MITM_PID 2>/dev/null; then
        echo -e "${RED}[ERROR] Failed to start mitmproxy${NC}"
        echo -e "${YELLOW}Check log file: $LOG_FILE${NC}"
        return 1
    fi
    
    echo -e "${GREEN}[SUCCESS] mitmproxy started (PID: $MITM_PID)${NC}"
    echo -e "${BLUE}[INFO] Capturing API calls...${NC}"
    echo -e "${BLUE}[INFO] Press Ctrl+C to stop capturing${NC}"
    echo ""
    
    # Install certificate if using ADB
    if [ "$CONNECTION_TYPE" = "adb" ]; then
        install_mitm_cert_adb
    else
        echo -e "${YELLOW}[NOTE] For HTTPS traffic, install mitmproxy certificate:${NC}"
        echo "  Visit: http://mitm.it on your device browser"
        echo "  Or copy from: $MITM_CA_CERT"
    fi
    
    echo ""
    echo -e "${CYAN}=== Capturing started ===${NC}"
    echo -e "${CYAN}Captured requests are being saved to: $CURRENT_CAPTURE_FILE${NC}"
    echo -e "${CYAN}You can view live capture from the main menu (option 4)${NC}"
    echo ""
    
    return 0
}

# Function to cleanup proxy settings on device (supports Android 13+)
cleanup_proxy() {
    local device="$1"
    
    if [ -z "$device" ]; then
        # Try to get device from state file if available
        if [ -f "$DEVICE_STATE_FILE" ]; then
            device=$(cat "$DEVICE_STATE_FILE" 2>/dev/null | head -1)
        fi
        
        # Try to get first connected device
        if [ -z "$device" ]; then
            device=$(adb devices | grep -v "List" | grep "device$" | awk '{print $1}' | head -1)
        fi
    fi
    
    if [ -z "$device" ]; then
        return 0
    fi
    
    # Remove port forwarding first
    adb -s "$device" reverse --remove-all >/dev/null 2>&1
    
    # Try multiple methods to remove proxy (Android 13+ compatibility)
    # Method 1: Delete the setting
    adb -s "$device" shell settings delete global http_proxy >/dev/null 2>&1
    
    # Method 2: Set to empty value (for Android 13+)
    adb -s "$device" shell settings put global http_proxy :0 >/dev/null 2>&1
    
    # Method 3: Try delete again
    adb -s "$device" shell settings delete global http_proxy >/dev/null 2>&1
    
    # Remove state file
    rm -f "$DEVICE_STATE_FILE"
}

# Function to save device state
save_device_state() {
    if [ -n "$SELECTED_DEVICE" ] && [ "$CONNECTION_TYPE" = "adb" ]; then
        echo "$SELECTED_DEVICE" > "$DEVICE_STATE_FILE"
        echo "$CONNECTION_TYPE" >> "$DEVICE_STATE_FILE"
    fi
}

# Function to stop capturing
stop_capture() {
    print_section "Stopping capture"
    
    # Kill mitmproxy
    if [ -n "$MITM_PID" ] && kill -0 $MITM_PID 2>/dev/null; then
        echo -e "${BLUE}[INFO] Stopping mitmproxy...${NC}"
        kill $MITM_PID 2>/dev/null
        wait $MITM_PID 2>/dev/null
        echo -e "${GREEN}[SUCCESS] mitmproxy stopped${NC}"
    fi
    
    # ALWAYS cleanup proxy settings - try multiple methods to ensure cleanup
    local cleanup_device=""
    
    # Method 1: Use SELECTED_DEVICE if available and connection is ADB
    if [ "$CONNECTION_TYPE" = "adb" ] && [ -n "$SELECTED_DEVICE" ]; then
        cleanup_device="$SELECTED_DEVICE"
    fi
    
    # Method 2: Try to get device from state file
    if [ -z "$cleanup_device" ] && [ -f "$DEVICE_STATE_FILE" ]; then
        cleanup_device=$(cat "$DEVICE_STATE_FILE" 2>/dev/null | head -1)
    fi
    
    # Method 3: Try to get first connected device
    if [ -z "$cleanup_device" ]; then
        cleanup_device=$(adb devices 2>/dev/null | grep -v "List" | grep "device$" | awk '{print $1}' | head -1)
    fi
    
    # Cleanup proxy if we have a device
    if [ -n "$cleanup_device" ]; then
        # Check if device is still connected
        local device_connected=$(adb devices 2>/dev/null | grep "$cleanup_device" | grep "device$")
        
        if [ -z "$device_connected" ]; then
            echo -e "${RED}[ERROR] Thiết bị không còn kết nối qua USB!${NC}"
            echo -e "${RED}[ERROR] Không thể xóa proxy tự động.${NC}"
            echo -e "${YELLOW}[INFO] Bạn cần:${NC}"
            echo -e "${YELLOW}  1. Kết nối USB lại${NC}"
            echo -e "${YELLOW}  2. Chạy option 6 trong menu hoặc ./reset_proxy.sh${NC}"
            echo -e "${YELLOW}  3. Hoặc xóa proxy thủ công trong Settings > WiFi trên điện thoại${NC}"
            return 1
        fi
        
        echo -e "${BLUE}[INFO] Removing port forwarding...${NC}"
        adb -s "$cleanup_device" reverse --remove-all 2>/dev/null
        
        echo -e "${BLUE}[INFO] Removing proxy settings (Android 13+ compatible)...${NC}"
        
        # Try multiple methods to remove proxy
        # Method 1: Delete
        adb -s "$cleanup_device" shell settings delete global http_proxy 2>/dev/null
        sleep 0.5
        
        # Method 2: Set to empty value (for Android 13+)
        adb -s "$cleanup_device" shell settings put global http_proxy :0 2>/dev/null
        sleep 0.5
        
        # Method 3: Delete again
        adb -s "$cleanup_device" shell settings delete global http_proxy 2>/dev/null
        sleep 0.5
        
        # Verify proxy was removed
        local remaining_proxy=$(adb -s "$cleanup_device" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
        if [ "$remaining_proxy" = "null" ] || [ -z "$remaining_proxy" ] || [ "$remaining_proxy" = ":0" ]; then
            echo -e "${GREEN}[SUCCESS] Proxy settings removed successfully${NC}"
            echo -e "${GREEN}[SUCCESS] Bây giờ bạn có thể tháo USB an toàn${NC}"
        else
            echo -e "${YELLOW}[WARNING] Proxy vẫn còn: $remaining_proxy${NC}"
            echo -e "${YELLOW}[INFO] Thử phương pháp khác...${NC}"
            # Try setting to empty string
            adb -s "$cleanup_device" shell settings put global http_proxy "" 2>/dev/null
            sleep 1
            remaining_proxy=$(adb -s "$cleanup_device" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
            if [ "$remaining_proxy" = "null" ] || [ -z "$remaining_proxy" ]; then
                echo -e "${GREEN}[SUCCESS] Proxy đã được xóa${NC}"
            else
                echo -e "${RED}[ERROR] Vẫn không thể xóa proxy tự động: $remaining_proxy${NC}"
                echo -e "${YELLOW}[INFO] Hãy chạy ./reset_proxy.sh để thử lại${NC}"
            fi
        fi
        
        echo -e "${GREEN}[SUCCESS] ADB cleanup completed${NC}"
    else
        echo -e "${RED}[ERROR] Không tìm thấy thiết bị để cleanup!${NC}"
        echo -e "${YELLOW}[WARNING] Proxy có thể vẫn còn trên điện thoại${NC}"
        echo -e "${YELLOW}[INFO] Nếu WiFi bị lỗi, hãy:${NC}"
        echo -e "${YELLOW}  1. Kết nối USB lại${NC}"
        echo -e "${YELLOW}  2. Chạy option 6 trong menu hoặc ./reset_proxy.sh${NC}"
    fi
    
    # Clean up QR code
    if [ -f "$QR_CODE_FILE" ]; then
        rm -f "$QR_CODE_FILE"
    fi
    
    # Remove state file
    rm -f "$DEVICE_STATE_FILE"
    
    echo -e "${GREEN}[SUCCESS] Capture stopped${NC}"
}

# Function to show capture menu
show_capture_menu() {
    clear
    print_header
    
    echo -e "${CYAN}Connection Options:${NC}"
    echo ""
    echo -e "  ${GREEN}[1]${NC} Connect via ADB (USB)"
    echo -e "  ${GREEN}[2]${NC} Connect via WiFi (QR Code)"
    echo -e "  ${GREEN}[3]${NC} View captured requests"
    echo -e "  ${GREEN}[4]${NC} View live capture (tail -f)"
    echo -e "  ${GREEN}[5]${NC} Stop current capture"
    echo -e "  ${GREEN}[6]${NC} Cleanup proxy settings (nếu WiFi bị lỗi)"
    echo -e "  ${GREEN}[7]${NC} Exit"
    echo ""
    echo -ne "${BLUE}Select option (1-7):${NC} "
}

# Function to view captured requests
view_captured_requests() {
    print_section "Captured Requests"
    
    local capture_files=($(ls -t "$OUTPUT_DIR"/captured_requests_*.txt 2>/dev/null))
    
    if [ ${#capture_files[@]} -eq 0 ]; then
        echo -e "${YELLOW}[INFO] No captured requests found${NC}"
        echo -e "${YELLOW}Start a capture session first${NC}"
        sleep 2
        return 0
    fi
    
    echo -e "${GREEN}[INFO] Found ${#capture_files[@]} capture file(s)${NC}"
    echo ""
    
    local index=1
    for file in "${capture_files[@]}"; do
        local filename=$(basename "$file")
        local size=$(du -h "$file" | cut -f1)
        local modified=$(stat -c %y "$file" 2>/dev/null | cut -d'.' -f1)
        echo -e "  ${CYAN}[$index]${NC} $filename"
        echo -e "      Size: $size | Modified: $modified"
        ((index++))
    done
    
    echo ""
    echo -e "${BLUE}Select file to view (1-${#capture_files[@]}) or 0 to go back:${NC} "
    read -r selection
    
    if [ "$selection" = "0" ]; then
        return 0
    fi
    
    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#capture_files[@]} ]; then
        echo -e "${RED}[ERROR] Invalid selection${NC}"
        sleep 2
        return 1
    fi
    
    local selected_file="${capture_files[$((selection - 1))]}"
    
    # Show file content with less or cat
    if command -v less &> /dev/null; then
        less "$selected_file"
    else
        cat "$selected_file"
    fi
}

# Function to view live capture
view_live_capture() {
    print_section "Live Capture View"
    
    # Use current capture file if available, otherwise find the most recent
    local target_file=""
    if [ -n "$CURRENT_CAPTURE_FILE" ] && [ -f "$CURRENT_CAPTURE_FILE" ]; then
        target_file="$CURRENT_CAPTURE_FILE"
    else
        target_file=$(ls -t "$OUTPUT_DIR"/captured_requests_*.txt 2>/dev/null | head -1)
    fi
    
    if [ -z "$target_file" ] || [ ! -f "$target_file" ]; then
        echo -e "${YELLOW}[INFO] No capture file found${NC}"
        echo -e "${YELLOW}Start a capture session first${NC}"
        sleep 2
        return 0
    fi
    
    echo -e "${BLUE}[INFO] Viewing live capture from: $(basename "$target_file")${NC}"
    echo -e "${YELLOW}[INFO] Press Ctrl+C to stop viewing and return to menu${NC}"
    echo ""
    echo -e "${CYAN}════════════════════════════════════════${NC}"
    echo ""
    
    # Use tail -f to follow the file
    if command -v tail &> /dev/null; then
        tail -f "$target_file"
    else
        echo -e "${RED}[ERROR] tail command not found${NC}"
        sleep 2
    fi
}

# Trap Ctrl+C and exit signals to ensure cleanup
cleanup_on_exit() {
    echo ""
    echo -e "${YELLOW}[INFO] Đang dọn dẹp proxy settings...${NC}"
    echo -e "${YELLOW}[INFO] Vui lòng ĐỢI cho đến khi cleanup hoàn tất!${NC}"
    stop_capture
    exit 0
}

trap 'cleanup_on_exit' INT TERM EXIT

# Main function
main() {
    # Check dependencies first
    if ! check_dependencies; then
        trap - INT TERM EXIT  # Remove trap before exit
        exit 1
    fi
    
    # Cleanup any leftover proxy settings from previous runs
    if [ -f "$DEVICE_STATE_FILE" ]; then
        echo -e "${YELLOW}[INFO] Phát hiện state file từ lần chạy trước, đang cleanup proxy...${NC}"
        local prev_device=$(cat "$DEVICE_STATE_FILE" 2>/dev/null | head -1)
        if [ -n "$prev_device" ]; then
            adb -s "$prev_device" reverse --remove-all >/dev/null 2>&1
            # Try multiple methods for Android 13+
            adb -s "$prev_device" shell settings delete global http_proxy >/dev/null 2>&1
            adb -s "$prev_device" shell settings put global http_proxy :0 >/dev/null 2>&1
            adb -s "$prev_device" shell settings delete global http_proxy >/dev/null 2>&1
            rm -f "$DEVICE_STATE_FILE"
            echo -e "${GREEN}[INFO] Đã cleanup proxy settings từ lần chạy trước${NC}"
            sleep 1
        fi
    fi
    
    while true; do
        show_capture_menu
        read -r choice
        
        case $choice in
            1)
                if setup_adb_connection; then
                    if start_mitmproxy; then
                        echo ""
                        echo -e "${GREEN}[INFO] Capture is running. Press Enter to stop...${NC}"
                        echo ""
                        echo -e "${RED}⚠️  LƯU Ý: KHÔNG tháo USB cho đến khi bạn nhấn Enter để dừng!${NC}"
                        echo -e "${YELLOW}Proxy sẽ được xóa tự động khi bạn dừng capture${NC}"
                        echo ""
                        read -r
                        stop_capture
                        echo ""
                        echo -e "${YELLOW}[INFO] Proxy đã được xóa. Bây giờ bạn có thể tháo USB an toàn.${NC}"
                        echo -e "${YELLOW}[INFO] Nếu WiFi vẫn có vấn đề, kết nối USB lại và chạy: ./reset_proxy.sh${NC}"
                        sleep 3
                    fi
                else
                    echo -e "${RED}[ERROR] Failed to setup ADB connection${NC}"
                    sleep 2
                fi
                ;;
            2)
                if generate_wifi_qr; then
                    if start_mitmproxy; then
                        echo ""
                        echo -e "${GREEN}[INFO] Capture is running. Press Enter to stop...${NC}"
                        read -r
                        stop_capture
                    fi
                else
                    echo -e "${RED}[ERROR] Failed to generate QR code${NC}"
                    sleep 2
                fi
                ;;
            3)
                view_captured_requests
                ;;
            4)
                view_live_capture
                ;;
            5)
                stop_capture
                sleep 2
                ;;
            6)
                print_section "Cleanup Proxy Settings"
                local cleanup_device=""
                
                # Try to get device from state file
                if [ -f "$DEVICE_STATE_FILE" ]; then
                    cleanup_device=$(cat "$DEVICE_STATE_FILE" 2>/dev/null | head -1)
                fi
                
                # Try to get first connected device
                if [ -z "$cleanup_device" ]; then
                    adb start-server > /dev/null 2>&1
                    cleanup_device=$(adb devices 2>/dev/null | grep -v "List" | grep "device$" | awk '{print $1}' | head -1)
                fi
                
                if [ -n "$cleanup_device" ]; then
                    echo -e "${BLUE}[INFO] Đang cleanup proxy trên thiết bị: $cleanup_device${NC}"
                    
                    # Check current proxy
                    local current_proxy=$(adb -s "$cleanup_device" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
                    if [ "$current_proxy" != "null" ] && [ -n "$current_proxy" ]; then
                        echo -e "${YELLOW}[INFO] Proxy hiện tại: $current_proxy${NC}"
                    fi
                    
                    # Remove port forwarding first
                    adb -s "$cleanup_device" reverse --remove-all >/dev/null 2>&1
                    
                    # Remove proxy (thử nhiều phương pháp cho Android 13+)
                    echo -e "${BLUE}[INFO] Đang xóa proxy settings...${NC}"
                    adb -s "$cleanup_device" shell settings delete global http_proxy >/dev/null 2>&1
                    sleep 0.5
                    adb -s "$cleanup_device" shell settings put global http_proxy :0 >/dev/null 2>&1
                    sleep 0.5
                    adb -s "$cleanup_device" shell settings delete global http_proxy >/dev/null 2>&1
                    sleep 0.5
                    
                    # Verify
                    local new_proxy=$(adb -s "$cleanup_device" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
                    if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ] || [ "$new_proxy" = ":0" ]; then
                        echo -e "${GREEN}[SUCCESS] Đã xóa proxy settings${NC}"
                        echo -e "${YELLOW}[NOTE] Hãy tắt/bật lại WiFi trên thiết bị để áp dụng${NC}"
                    else
                        echo -e "${YELLOW}[WARNING] Proxy vẫn còn: $new_proxy${NC}"
                        echo -e "${YELLOW}Thử phương pháp khác...${NC}"
                        adb -s "$cleanup_device" shell settings put global http_proxy "" >/dev/null 2>&1
                        sleep 1
                        new_proxy=$(adb -s "$cleanup_device" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
                        if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ]; then
                            echo -e "${GREEN}[SUCCESS] Đã xóa proxy settings${NC}"
                        else
                            echo -e "${YELLOW}Hãy chạy ./reset_proxy.sh hoặc khởi động lại thiết bị${NC}"
                        fi
                    fi
                    
                    rm -f "$DEVICE_STATE_FILE"
                else
                    echo -e "${RED}[ERROR] Không tìm thấy thiết bị qua ADB${NC}"
                    echo -e "${YELLOW}Đảm bảo thiết bị đã được kết nối qua USB và USB debugging đã bật${NC}"
                fi
                sleep 3
                ;;
            7)
                stop_capture
                echo -e "${GREEN}[INFO] Exiting...${NC}"
                trap - INT TERM EXIT  # Remove trap before normal exit
                exit 0
                ;;
            *)
                echo -e "${RED}[ERROR] Invalid option${NC}"
                sleep 1
                ;;
        esac
    done
}

# Run main function
main
