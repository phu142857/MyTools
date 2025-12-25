#!/bin/bash

# Script to scan for API keys, environment variables and check if they're in .gitignore
# Usage: ./check_secrets.sh <directory_path>

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Check if directory path is provided
if [ $# -eq 0 ]; then
    echo -e "${RED}[ERROR] Please provide a directory path${NC}"
    echo "Usage: $0 <directory_path>"
    exit 1
fi

# Get the target directory
TARGET_DIR="$1"

# Check if directory exists
if [ ! -d "$TARGET_DIR" ]; then
    echo -e "${RED}[ERROR] Directory does not exist: $TARGET_DIR${NC}"
    exit 1
fi

# Convert to absolute path
TARGET_DIR="$(cd "$TARGET_DIR" && pwd)"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Secret & API Key Scanner${NC}"
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}[INFO] Scanning directory: $TARGET_DIR${NC}"
echo ""

# Check if .gitignore exists in target directory
GITIGNORE_FILE="$TARGET_DIR/.gitignore"
if [ ! -f "$GITIGNORE_FILE" ]; then
    echo -e "${YELLOW}[WARNING] .gitignore file not found in target directory!${NC}"
    GITIGNORE_EXISTS=false
else
    GITIGNORE_EXISTS=true
    echo -e "${GREEN}[INFO] Found .gitignore file${NC}"
fi

# Arrays to store results
declare -a SUSPICIOUS_FILES
declare -a NOT_IGNORED_FILES
declare -a IGNORED_FILES

# Patterns for sensitive file names
SENSITIVE_FILE_PATTERNS=(
    "*.env"
    "*.env.*"
    "*secret*"
    "*key*"
    "*password*"
    "*credential*"
    "*token*"
    "*config*.json"
    "*config*.yaml"
    "*config*.yml"
    "*.pem"
    "*.key"
    "*.p12"
    "*.pfx"
    "*.crt"
    "*.cer"
    "id_rsa"
    "id_dsa"
    "*.log"
)

# Patterns for sensitive content (common API key patterns)
SENSITIVE_CONTENT_PATTERNS=(
    "API[_-]?KEY"
    "SECRET[_-]?KEY"
    "PRIVATE[_-]?KEY"
    "ACCESS[_-]?TOKEN"
    "AUTH[_-]?TOKEN"
    "PASSWORD"
    "DATABASE[_-]?URL"
    "MONGODB[_-]?URI"
    "AWS[_-]?SECRET"
    "AWS[_-]?ACCESS[_-]?KEY"
    "GITHUB[_-]?TOKEN"
    "GOOGLE[_-]?API[_-]?KEY"
    "FIREBASE[_-]?KEY"
    "STRIPE[_-]?KEY"
    "TWILIO[_-]?KEY"
    "SENDGRID[_-]?KEY"
)

# Function to check if a file is ignored by gitignore
check_gitignore() {
    local file_path="$1"
    local relative_path="${file_path#$TARGET_DIR/}"
    
    if [ "$GITIGNORE_EXISTS" = false ]; then
        return 1
    fi
    
    # Use git check-ignore if git is available
    if command -v git &> /dev/null; then
        # Change to target directory for git check-ignore
        if (cd "$TARGET_DIR" && git check-ignore -q "$relative_path" 2>/dev/null); then
            return 0
        fi
    fi
    
    # Fallback: check manually against .gitignore patterns
    while IFS= read -r pattern; do
        # Skip empty lines and comments
        [[ -z "$pattern" || "$pattern" =~ ^[[:space:]]*# ]] && continue
        
        # Remove leading/trailing whitespace
        pattern=$(echo "$pattern" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        
        # Check if pattern matches
        if [[ "$relative_path" == $pattern ]] || [[ "$relative_path" == */$pattern ]]; then
            return 0
        fi
    done < "$GITIGNORE_FILE"
    
    return 1
}

# Function to check if file contains sensitive content
check_sensitive_content() {
    local file_path="$1"
    
    # Skip binary files
    if ! file "$file_path" | grep -q "text"; then
        return 1
    fi
    
    # Check for sensitive patterns
    for pattern in "${SENSITIVE_CONTENT_PATTERNS[@]}"; do
        if grep -qiE "$pattern" "$file_path" 2>/dev/null; then
            return 0
        fi
    done
    
    return 1
}

# Function to draw progress bar
draw_progress_bar() {
    local current=$1
    local total=$2
    local width=50
    local percentage=$((current * 100 / total))
    local filled=$((current * width / total))
    local empty=$((width - filled))
    
    # Build progress bar string
    local bar=""
    local i=0
    for ((i=0; i<filled; i++)); do
        bar+="█"
    done
    for ((i=0; i<empty; i++)); do
        bar+="░"
    done
    
    # Print progress bar on same line
    printf "\r${BLUE}[INFO] Scanning: [%s] %d%% (%d/%d files)${NC}" "$bar" "$percentage" "$current" "$total"
}

# Scan all files in current directory and subdirectories
echo -e "${BLUE}[INFO] Counting files...${NC}"

# Count total files first (excluding .git directory)
TOTAL_FILES=0
while IFS= read -r -d '' file; do
    [[ "$file" == *"/.git/"* ]] && continue
    ((TOTAL_FILES++))
done < <(find "$TARGET_DIR" -type f -print0 2>/dev/null)

if [ $TOTAL_FILES -eq 0 ]; then
    echo -e "${YELLOW}[WARNING] No files found in directory${NC}"
    exit 0
fi

echo -e "${BLUE}[INFO] Found $TOTAL_FILES file(s) to scan${NC}"
echo ""

# Counter for progress
CURRENT_FILE=0

# Find all files (excluding .git directory)
while IFS= read -r -d '' file; do
    # Skip .git directory
    [[ "$file" == *"/.git/"* ]] && continue
    
    ((CURRENT_FILE++))
    draw_progress_bar $CURRENT_FILE $TOTAL_FILES
    
    file_name=$(basename "$file")
    relative_path="${file#$TARGET_DIR/}"
    
    is_sensitive=false
    is_ignored=false
    
    # Check if filename matches sensitive patterns
    for pattern in "${SENSITIVE_FILE_PATTERNS[@]}"; do
        if [[ "$file_name" == $pattern ]]; then
            is_sensitive=true
            SUSPICIOUS_FILES+=("$relative_path")
            break
        fi
    done
    
    # Check if file contains sensitive content
    if check_sensitive_content "$file"; then
        if [ "$is_sensitive" = false ]; then
            is_sensitive=true
            SUSPICIOUS_FILES+=("$relative_path")
        fi
    fi
    
    # If file is sensitive, check if it's in gitignore
    if [ "$is_sensitive" = true ]; then
        if check_gitignore "$file"; then
            is_ignored=true
            IGNORED_FILES+=("$relative_path")
        else
            NOT_IGNORED_FILES+=("$relative_path")
        fi
    fi
    
done < <(find "$TARGET_DIR" -type f -print0 2>/dev/null)

# Print newline after progress bar
echo ""
echo ""

# Print results
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Scan Results${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

if [ ${#SUSPICIOUS_FILES[@]} -eq 0 ]; then
    echo -e "${GREEN}[SUCCESS] No suspicious files found!${NC}"
    exit 0
fi

echo -e "${YELLOW}[WARNING] Found ${#SUSPICIOUS_FILES[@]} suspicious file(s)${NC}"
echo ""

# Files that are properly ignored
if [ ${#IGNORED_FILES[@]} -gt 0 ]; then
    echo -e "${GREEN}[OK] Files properly ignored in .gitignore (${#IGNORED_FILES[@]}):${NC}"
    for file in "${IGNORED_FILES[@]}"; do
        echo -e "  ${GREEN}✓${NC} $file"
    done
    echo ""
fi

# Files that are NOT ignored (SECURITY RISK)
if [ ${#NOT_IGNORED_FILES[@]} -gt 0 ]; then
    echo -e "${RED}[SECURITY RISK] Files NOT in .gitignore (${#NOT_IGNORED_FILES[@]}):${NC}"
    for file in "${NOT_IGNORED_FILES[@]}"; do
        echo -e "  ${RED}✗${NC} $file"
    done
    echo ""
    echo -e "${RED}[ACTION REQUIRED] Please add these files to .gitignore!${NC}"
    echo ""
    
    # Show suggested gitignore entries
    echo -e "${YELLOW}Suggested .gitignore entries:${NC}"
    for file in "${NOT_IGNORED_FILES[@]}"; do
        echo "$file"
    done
    echo ""
    
    exit 1
else
    echo -e "${GREEN}[SUCCESS] All suspicious files are properly ignored!${NC}"
    exit 0
fi

