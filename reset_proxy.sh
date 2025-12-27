#!/bin/bash

# Script để reset HTTP proxy settings trên thiết bị Android qua ADB
# Sử dụng khi WiFi bị lỗi "connected to device, can't provide internet"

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

# Kiểm tra ADB
if ! command -v adb &> /dev/null; then
    echo -e "${RED}[ERROR] ADB không được tìm thấy${NC}"
    echo -e "${YELLOW}Hãy cài đặt: sudo apt-get install android-tools-adb${NC}"
    exit 1
fi

# Khởi động ADB server
adb start-server > /dev/null 2>&1

# Lấy danh sách thiết bị
devices=$(adb devices | grep -v "List" | grep "device$" | awk '{print $1}')

if [ -z "$devices" ]; then
    echo -e "${YELLOW}[WARNING] Không tìm thấy thiết bị nào qua ADB${NC}"
    echo -e "${YELLOW}Đảm bảo:${NC}"
    echo "  1. USB debugging đã được bật trên thiết bị"
    echo "  2. Thiết bị đã được kết nối qua USB"
    echo "  3. Bạn đã cho phép máy tính này trên thiết bị"
    exit 1
fi

# Chuyển đổi thành mảng
device_array=()
while IFS= read -r device; do
    if [ -n "$device" ]; then
        device_array+=("$device")
    fi
done <<< "$devices"

# Nếu chỉ có 1 thiết bị, tự động chọn
if [ ${#device_array[@]} -eq 1 ]; then
    SELECTED_DEVICE="${device_array[0]}"
    echo -e "${BLUE}[INFO] Tìm thấy 1 thiết bị: $SELECTED_DEVICE${NC}"
else
    # Cho phép chọn thiết bị
    echo -e "${GREEN}[INFO] Tìm thấy ${#device_array[@]} thiết bị:${NC}"
    echo ""
    
    local index=1
    for device in "${device_array[@]}"; do
        local model=$(adb -s "$device" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
        echo -e "  ${CYAN}[$index]${NC} $device"
        if [ -n "$model" ]; then
            echo -e "      Model: $model"
        fi
        echo ""
        ((index++))
    done
    
    echo -e "${BLUE}Chọn thiết bị (1-${#device_array[@]}):${NC} "
    read -r selection
    
    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#device_array[@]} ]; then
        echo -e "${RED}[ERROR] Lựa chọn không hợp lệ${NC}"
        exit 1
    fi
    
    SELECTED_DEVICE="${device_array[$((selection - 1))]}"
fi

echo ""
echo -e "${BLUE}[INFO] Đang reset proxy settings trên thiết bị: $SELECTED_DEVICE${NC}"

# Kiểm tra proxy hiện tại
current_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r')

if [ "$current_proxy" = "null" ] || [ -z "$current_proxy" ]; then
    echo -e "${GREEN}[INFO] Không có proxy nào được cấu hình${NC}"
else
    echo -e "${YELLOW}[INFO] Proxy hiện tại: $current_proxy${NC}"
fi

# Xóa port forwarding trước (nếu có)
echo -e "${BLUE}[INFO] Đang xóa port forwarding...${NC}"
adb -s "$SELECTED_DEVICE" reverse --remove-all 2>/dev/null
echo -e "${GREEN}[SUCCESS] Đã xóa port forwarding${NC}"

# Xóa proxy settings (thử nhiều phương pháp cho Android 13+)
echo -e "${BLUE}[INFO] Đang xóa proxy settings (Android 13+ compatible)...${NC}"

# Method 1: Delete
adb -s "$SELECTED_DEVICE" shell settings delete global http_proxy 2>/dev/null
sleep 0.5

# Method 2: Set to empty value (for Android 13+)
adb -s "$SELECTED_DEVICE" shell settings put global http_proxy :0 2>/dev/null
sleep 0.5

# Method 3: Delete again
adb -s "$SELECTED_DEVICE" shell settings delete global http_proxy 2>/dev/null
sleep 0.5

# Xác nhận
new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ] || [ "$new_proxy" = ":0" ]; then
    echo -e "${GREEN}[SUCCESS] Đã xóa proxy settings${NC}"
else
    echo -e "${YELLOW}[WARNING] Proxy vẫn còn: $new_proxy, thử phương pháp khác...${NC}"
    # Try setting to empty string
    adb -s "$SELECTED_DEVICE" shell settings put global http_proxy "" 2>/dev/null
    sleep 1
    new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
    if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ]; then
        echo -e "${GREEN}[SUCCESS] Đã xóa proxy settings${NC}"
    else
        echo -e "${RED}[ERROR] Không thể xóa proxy settings hoàn toàn: $new_proxy${NC}"
        echo -e "${YELLOW}[INFO] Thử khởi động lại thiết bị${NC}"
    fi
fi

# Xác nhận lại
new_proxy=$(adb -s "$SELECTED_DEVICE" shell settings get global http_proxy 2>/dev/null | tr -d '\r' | tr -d '\n')
if [ "$new_proxy" = "null" ] || [ -z "$new_proxy" ]; then
    echo -e "${GREEN}[SUCCESS] Proxy đã được reset thành công!${NC}"
    echo ""
    echo -e "${YELLOW}[NOTE] Bạn có thể cần:${NC}"
    echo "  1. Tắt và bật lại WiFi trên thiết bị"
    echo "  2. Hoặc kết nối lại mạng WiFi"
    echo "  3. Hoặc khởi động lại thiết bị"
else
    echo -e "${YELLOW}[WARNING] Proxy vẫn còn: $new_proxy${NC}"
    echo -e "${YELLOW}Thử khởi động lại thiết bị${NC}"
fi

echo ""
echo -e "${GREEN}Hoàn tất!${NC}"

