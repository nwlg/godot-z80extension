#!/usr/bin/env bash
set -e
GODOT="$HOME/usr/apps/godot/Godot_v4.6.1-stable_linux.x86_64"
cmake --build build --parallel
strip bin/libz80_plugin.so
cp bin/libz80_plugin.so "$HOME/Downloads/STEPUP_Godot/"
# Fijar include_filter y proteger el cfg para que Godot no lo sobreescriba
sed -i 's/^include_filter=.*/include_filter="*.bin"/' export_presets.cfg
chmod 444 export_presets.cfg
"$GODOT" --headless --export-release "Linux"
chmod 644 export_presets.cfg
echo "OK: $HOME/Downloads/STEPUP_Godot/"
