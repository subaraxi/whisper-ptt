#!/usr/bin/env bash
# Installs whisper-ptt for the current user. No root needed. Safe to run again.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
TOOLS="$HOME/tools"
UNITS="$HOME/.config/systemd/user"
W="$TOOLS/whisper.cpp"
NVIDIA=/usr/share/vulkan/icd.d/nvidia_icd.x86_64.json

bad=0
for t in pw-record pw-play wl-copy wl-paste notify-send ydotool ydotoold curl python3 flock; do
    command -v "$t" >/dev/null || { echo "missing program: $t"; bad=1; }
done
/usr/bin/python3 -c 'from gi.repository import Gio' 2>/dev/null || { echo "missing: PyGObject for /usr/bin/python3"; bad=1; }
[ -w /dev/uinput ] || { echo "you may not write to /dev/uinput (ydotoold needs it)"; bad=1; }
for f in "$W/build-vulkan/bin/whisper-server" "$W/models/ggml-large-v3-turbo-q5_0.bin"; do
    [ -e "$f" ] || { echo "missing file: $f (see README.md)"; bad=1; }
done
[ $bad = 0 ] || { echo "Nothing was installed."; exit 1; }
[ -x "$W/build/bin/whisper-cli" ] && [ -e "$W/models/ggml-base.bin" ] || echo "note: no CPU fallback (optional, see README.md)"

mkdir -p "$TOOLS" "$UNITS"
install -b -S .old -m 755 whisper-ptt.sh whisper-ptt-text.py whisper-ptt-keys.py "$TOOLS/"
install -b -S .old -m 644 systemd/*.service "$UNITS/"
if [ -e "$NVIDIA" ]; then
    # Laptops often have a second, much slower Vulkan chip, and whisper.cpp takes the first one it finds.
    mkdir -p "$UNITS/whisper-server.service.d"
    printf '[Service]\nEnvironment=VK_DRIVER_FILES=%s\n' "$NVIDIA" > "$UNITS/whisper-server.service.d/nvidia.conf"
fi
systemctl --user daemon-reload
systemctl --user enable ydotoold.service whisper-server.service whisper-ptt-keys.service
systemctl --user restart ydotoold.service whisper-server.service whisper-ptt-keys.service
sleep 1
systemctl --user is-active ydotoold.service whisper-server.service whisper-ptt-keys.service \
    || { echo "Something did not start. Look at: journalctl --user -u whisper-ptt-keys -u whisper-server -u ydotoold"; exit 1; }
echo "Installed. Hold PgUp, talk, let go."
