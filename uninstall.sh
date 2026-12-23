#!/usr/bin/env bash
# Stops the services and removes the files that install.sh copied. whisper.cpp and the models stay.
set -uo pipefail
TOOLS="${HOME:?}/tools"
UNITS="${HOME:?}/.config/systemd/user"
systemctl --user disable --now whisper-ptt-keys.service whisper-server.service ydotoold.service
gdbus call --session --dest org.kde.kglobalaccel --object-path /kglobalaccel \
    --method org.kde.KGlobalAccel.unregister whisper-ptt hold >/dev/null
for f in whisper-ptt.sh whisper-ptt-text.py whisper-ptt-keys.py; do rm -f "${TOOLS:?}/$f"; done
for f in whisper-ptt-keys whisper-server ydotoold; do rm -f "${UNITS:?}/$f.service"; done
rm -f "${UNITS:?}/whisper-server.service.d/nvidia.conf"
systemctl --user daemon-reload
echo "Removed."
