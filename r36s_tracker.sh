#!/bin/bash

# ==================== CONFIGURATION ====================
API_URL="http://192.168.0.101:3000/api"
API_KEY="331f22271a5cbe2ee2950e733cd60382c7d8e586e658497c2c8374bc6c431149"
DEVICE_ID="r36s_$(cat /etc/machine-id 2>/dev/null || echo "default")"
DEVICE_NAME="My R36S"

RETROARCH_SAVES="$HOME/.config/retroarch/saves"
PPSSPP_SAVES="$HOME/.config/ppsspp/PSP"
N64_SAVES="$HOME/.config/mupen64plus"

LOG_FILE="$HOME/r36s_tracker.log"
STATE_FILE="$HOME/.r36s_current_game.state"
LAST_BACKUP_FILE="$HOME/.r36s_last_backup.timestamp"

PING_INTERVAL=30
BACKUP_INTERVAL=3600

# ==================== LOGGING ====================
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# ==================== API CALL ====================
api_call() {
    local method="$1"
    local endpoint="$2"
    local data="$3"
    if [ "$method" = "GET" ]; then
        curl -s -X GET "${API_URL}${endpoint}" -H "x-api-key: ${API_KEY}" -H "Content-Type: application/json"
    elif [ "$method" = "POST" ]; then
        curl -s -X POST "${API_URL}${endpoint}" -H "x-api-key: ${API_KEY}" -H "Content-Type: application/json" -d "$data"
    elif [ "$method" = "UPLOAD" ]; then
        curl -s -X POST "${API_URL}${endpoint}" -H "x-api-key: ${API_KEY}" -F "backup=@${data}" -F "deviceId=${DEVICE_ID}"
    fi
}

# ==================== DEVICE ====================
register_device() {
    log "Registering device: $DEVICE_ID"
    local response=$(api_call "POST" "/device/register" "{\"deviceId\":\"$DEVICE_ID\",\"deviceName\":\"$DEVICE_NAME\"}")
    if echo "$response" | grep -q "success"; then
        log "Device registered successfully"
        return 0
    else
        log "Failed to register device: $response"
        return 1
    fi
}

# ==================== SESSION ====================
start_session() {
    local game_name="$1"
    local platform="$2"
    local core="$3"
    log "Starting session: $game_name [$platform - $core]"
    local response=$(api_call "POST" "/gameplay/start" "{\"deviceId\":\"$DEVICE_ID\",\"gameName\":\"$game_name\",\"platform\":\"$platform\",\"core\":\"$core\"}")
    if echo "$response" | grep -q "success"; then
        log "Session started successfully"
        echo "$game_name|$platform|$core|$(date +%s)" > "$STATE_FILE"
        return 0
    else
        log "Failed to start session: $response"
        return 1
    fi
}

end_session() {
    if [ ! -f "$STATE_FILE" ]; then return 0; fi
    local state=$(cat "$STATE_FILE")
    local game_name=$(echo "$state" | cut -d'|' -f1)
    log "Ending session: $game_name"
    local response=$(api_call "POST" "/gameplay/end" "{\"deviceId\":\"$DEVICE_ID\",\"gameName\":\"$game_name\"}")
    if echo "$response" | grep -q "success"; then
        log "Session ended successfully"
        rm -f "$STATE_FILE"
        return 0
    else
        log "Failed to end session: $response"
        return 1
    fi
}

send_ping() {
    if [ ! -f "$STATE_FILE" ]; then return 0; fi
    local state=$(cat "$STATE_FILE")
    local game_name=$(echo "$state" | cut -d'|' -f1)
    api_call "POST" "/gameplay/ping" "{\"deviceId\":\"$DEVICE_ID\",\"gameName\":\"$game_name\"}" > /dev/null 2>&1
}

# ==================== BACKUP ====================
should_backup() {
    if [ ! -f "$LAST_BACKUP_FILE" ]; then return 0; fi
    local last_backup=$(cat "$LAST_BACKUP_FILE")
    local now=$(date +%s)
    local elapsed=$((now - last_backup))
    if [ $elapsed -ge $BACKUP_INTERVAL ]; then return 0; fi
    return 1
}

backup_saves() {
    log "Creating save backup..."
    local backup_file="/tmp/saves_backup_$(date +%Y%m%d_%H%M%S).tar.gz"
    tar -czf "$backup_file" -C "$RETROARCH_SAVES" . 2>/dev/null
    tar -rzf "$backup_file" -C "$PPSSPP_SAVES" . 2>/dev/null
    tar -rzf "$backup_file" -C "$N64_SAVES" . 2>/dev/null
    if [ ! -f "$backup_file" ]; then log "Failed to create backup"; return 1; fi
    log "Uploading backup to server..."
    local response=$(api_call "UPLOAD" "/backup" "$backup_file")
    if echo "$response" | grep -q "success"; then
        log "Backup uploaded successfully"
        rm -f "$backup_file"
        echo "$(date +%s)" > "$LAST_BACKUP_FILE"
        return 0
    else
        log "Failed to upload backup: $response"
        rm -f "$backup_file"
        return 1
    fi
}

manual_backup() {
    log "Manual backup requested"
    register_device
    backup_saves
}

# ==================== GAME DETECTION ====================
# Detect NDS game
get_nds_game() {
    local pid=$(pgrep -x drastic)
    if [ -z "$pid" ]; then
        echo ""
        return 1
    fi
    local rom=$(ps -o args= -p $pid | grep -oP '/roms/nds/[^ ]+' | head -n1)
    if [ -z "$rom" ]; then
        echo "Unknown NDS Game"
    else
        echo "$(basename "$rom" .zip)"
    fi
}

get_current_game() {
    # ---------- RetroArch ----------
    local ra_pid=$(pgrep -x "retroarch")
    if [ -n "$ra_pid" ]; then
        local game_path=$(ps -o args= -p $ra_pid | grep -oP '/roms/.*?(\.zip|\.7z|\.gba|\.gbc|\.gb|\.nes|\.sfc|\.smc|\.gen|\.md|\.n64|\.z64|\.v64|\.nds|\.iso|\.cso|\.bin|\.cue)' | head -n1)
        if [ -n "$game_path" ]; then
            local game_name=$(basename "$game_path" | sed 's/\.[^.]*$//')
            local platform=$(detect_platform "$game_path")
            local core=$(detect_core)
            echo "$game_name|$platform|$core"
            return
        fi
    fi

    # ---------- PSP (PPSSPP) ----------
    local psp_pid=$(pgrep -x "PPSSPPSDL" || pgrep -x "PPSSPPSDL64")
    if [ -n "$psp_pid" ]; then
        local game_path=$(tr '\0' '\n' < /proc/$psp_pid/cmdline | grep -iE '\.(iso|cso)$')
        local game_name="Unknown PSP Game"
        [ -n "$game_path" ] && game_name=$(basename "$game_path" | sed 's/\.[^.]*$//')
        echo "$game_name|PSP|PPSSPP"
        return
    fi

    # ---------- N64 (Mupen64Plus) ----------
    local n64_pid=$(pgrep -x "mupen64plus")
    if [ -n "$n64_pid" ]; then
        local game_path=$(tr '\0' '\n' < /proc/$n64_pid/cmdline | grep -iE '\.(n64|z64|v64)$')
        local game_name="Unknown N64 Game"
        [ -n "$game_path" ] && game_name=$(basename "$game_path" | sed 's/\.[^.]*$//')
        echo "$game_name|Nintendo 64|Mupen64Plus"
        return
    fi

    # ---------- NDS (DraStic) ----------
    local nds_pid=$(pgrep -x "drastic")
    if [ -n "$nds_pid" ]; then
        # Get ROM path from DraStic process command line
        local rom=$(tr '\0' '\n' < /proc/$nds_pid/cmdline | grep -iE '\.nds|\.zip' | head -n1)
        local game_name="Unknown NDS Game"
        if [ -n "$rom" ]; then
            game_name=$(basename "$rom" | sed 's/\.[^.]*$//')
        fi
        echo "$game_name|Nintendo DS|DraStic"
        return
    fi


}



detect_platform() {
    local file="$1"
    local ext="${file##*.}"
    case "$ext" in
        gb|gbc) echo "Game Boy" ;;
        gba) echo "GBA" ;;
        nes) echo "NES" ;;
        snes|sfc) echo "SNES" ;;
        smd|gen|md) echo "Genesis/Mega Drive" ;;
        n64|z64|v64) echo "Nintendo 64" ;;
        nds) echo "Nintendo DS" ;;
        psp|iso|cso) echo "PSP" ;;
        psx|bin|cue) echo "PlayStation" ;;
        zip|7z) echo "Arcade" ;;
        *) echo "Unknown" ;;
    esac
}

detect_core() {
    local ra_pid=$(pgrep -x "retroarch")
    if [ -n "$ra_pid" ]; then
        local core_info=$(ps -o args= -p $ra_pid | grep -oP '\-L [^ ]+' | awk '{print $2}' | head -n1)
        if [ -n "$core_info" ]; then
            echo $(basename "$core_info" | sed 's/_libretro\.so//' | sed 's/\.so//')
            return
        fi
    fi
    echo "unknown"
}

# ==================== MONITOR LOOP ====================
monitor_gameplay() {
    log "Starting gameplay monitor..."
    register_device || { log "Failed to register device"; exit 1; }

    local current_game=""
    local last_ping=0

    while true; do
        local game_info=$(get_current_game)
        if [ -n "$game_info" ]; then
            local game_name=$(echo "$game_info" | cut -d'|' -f1)
            local platform=$(echo "$game_info" | cut -d'|' -f2)
            local core=$(echo "$game_info" | cut -d'|' -f3)

            if [ "$game_name" != "$current_game" ]; then
                if [ -n "$current_game" ]; then end_session; fi
                start_session "$game_name" "$platform" "$core"
                current_game="$game_name"
            else
                local now=$(date +%s)
                if [ $((now - last_ping)) -ge $PING_INTERVAL ]; then
                    send_ping
                    last_ping=$now
                fi
            fi
        else
            if [ -n "$current_game" ]; then
                end_session
                current_game=""
            fi
        fi

        if should_backup; then backup_saves; fi
        sleep 5
    done
}

# ==================== CLI ====================
show_usage() {
    echo "R36S Gameplay Tracker & Backup Script"
    echo ""
    echo "Usage: $0 [command]"
    echo ""
    echo "Commands:"
    echo "  monitor    - Start monitoring gameplay (default)"
    echo "  backup     - Create and upload a backup now"
    echo "  test       - Test configuration and connection"
    echo "  help       - Show this help message"
}

test_config() {
    echo "Testing configuration..."
    register_device
    echo "Checking save directories..."
    for d in "$RETROARCH_SAVES" "$PPSSPP_SAVES" "$N64_SAVES"; do
        if [ -d "$d" ]; then echo "✓ Found: $d"; else echo "✗ Not found: $d"; fi
    done
}

# ==================== MAIN ====================
case "$1" in
    monitor|"") monitor_gameplay ;;
    backup) manual_backup ;;
    test) test_config ;;
    help) show_usage ;;
    *) echo "Unknown command: $1"; show_usage ;;
esac
