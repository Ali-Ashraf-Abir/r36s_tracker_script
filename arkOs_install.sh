#!/bin/bash
# Quick installer for R36S Tracker on ArkOS/RG351MP

echo "=========================================="
echo "R36S Gameplay Tracker - ArkOS Installer"
echo "=========================================="
echo ""

# Check if running as ark user
if [ "$(whoami)" != "ark" ]; then
    echo "⚠️  This script should be run as the 'ark' user"
    echo "Please run: su - ark"
    exit 1
fi

# Download or copy the tracker script
TRACKER_SCRIPT="/home/ark/r36s_tracker.sh"

if [ ! -f "$TRACKER_SCRIPT" ]; then
    echo "❌ Tracker script not found at $TRACKER_SCRIPT"
    echo ""
    echo "Please do one of the following:"
    echo "1. Copy r36s_tracker.sh to /home/ark/ using SCP:"
    echo "   scp r36s_tracker.sh ark@YOUR_DEVICE_IP:/home/ark/"
    echo ""
    echo "2. Or mount SD card and copy manually to /home/ark/"
    exit 1
fi

echo "✅ Found tracker script"

# Make it executable
chmod +x "$TRACKER_SCRIPT"
echo "✅ Made script executable"

# Configuration
echo ""
echo "=========================================="
echo "Configuration"
echo "=========================================="
echo ""
read -p "Enter your backend API URL (e.g., http://192.168.1.100:3000/api): " api_url
read -p "Enter your API Key: " api_key
read -p "Enter device name [My RG351MP]: " device_name
device_name=${device_name:-"My RG351MP"}

# Update the script with configuration
sed -i "s|API_URL=\".*\"|API_URL=\"$api_url\"|" "$TRACKER_SCRIPT"
sed -i "s|API_KEY=\".*\"|API_KEY=\"$api_key\"|" "$TRACKER_SCRIPT"
sed -i "s|DEVICE_NAME=\".*\"|DEVICE_NAME=\"$device_name\"|" "$TRACKER_SCRIPT"

echo "✅ Configuration saved"

# Test connection
echo ""
echo "=========================================="
echo "Testing Connection"
echo "=========================================="
echo ""
"$TRACKER_SCRIPT" test

if [ $? -eq 0 ]; then
    echo ""
    echo "✅ Configuration test passed!"
else
    echo ""
    echo "⚠️  Configuration test failed. Please check your settings."
    exit 1
fi

# Create systemd service (if systemd is available)
echo ""
echo "=========================================="
echo "Setting up Auto-Start"
echo "=========================================="
echo ""

if command -v systemctl >/dev/null 2>&1; then
    echo "Creating systemd service..."
    
    sudo tee /etc/systemd/system/r36s-tracker.service > /dev/null <<EOF
[Unit]
Description=R36S Gameplay Tracker
After=network.target

[Service]
Type=simple
User=ark
WorkingDirectory=/home/ark
ExecStart=/home/ark/r36s_tracker.sh monitor
Restart=always
RestartSec=10
StandardOutput=append:/home/ark/r36s_tracker.log
StandardError=append:/home/ark/r36s_tracker.log

[Install]
WantedBy=multi-user.target
EOF

    sudo systemctl daemon-reload
    sudo systemctl enable r36s-tracker.service
    
    echo "✅ Systemd service created and enabled"
    echo ""
    read -p "Start the tracker now? (y/n): " start_now
    if [ "$start_now" = "y" ] || [ "$start_now" = "Y" ]; then
        sudo systemctl start r36s-tracker.service
        echo "✅ Tracker started!"
        echo ""
        echo "Check status with: sudo systemctl status r36s-tracker"
        echo "View logs with: tail -f /home/ark/r36s_tracker.log"
    fi
else
    # Fallback to manual startup
    echo "Systemd not available. Creating manual startup script..."
    
    # Add to bashrc for auto-start on login
    if ! grep -q "r36s_tracker.sh" /home/ark/.bashrc; then
        cat >> /home/ark/.bashrc <<EOF

# Auto-start R36S Tracker
if [ -z "\$(pgrep -f r36s_tracker.sh)" ]; then
    nohup /home/ark/r36s_tracker.sh monitor > /home/ark/r36s_tracker.log 2>&1 &
fi
EOF
        echo "✅ Added to .bashrc for auto-start"
    fi
    
    echo ""
    read -p "Start the tracker now? (y/n): " start_now
    if [ "$start_now" = "y" ] || [ "$start_now" = "Y" ]; then
        nohup /home/ark/r36s_tracker.sh monitor > /home/ark/r36s_tracker.log 2>&1 &
        echo "✅ Tracker started in background!"
        echo ""
        echo "View logs with: tail -f /home/ark/r36s_tracker.log"
    fi
fi

echo ""
echo "=========================================="
echo "Installation Complete!"
echo "=========================================="
echo ""
echo "Commands:"
echo "  Start:   /home/ark/r36s_tracker.sh monitor &"
echo "  Backup:  /home/ark/r36s_tracker.sh backup"
echo "  Test:    /home/ark/r36s_tracker.sh test"
echo "  Logs:    tail -f /home/ark/r36s_tracker.log"
echo ""
echo "The tracker will:"
echo "  • Auto-detect games you play"
echo "  • Track gameplay sessions"
echo "  • Backup saves every hour"
echo "  • Start automatically on boot"
echo ""