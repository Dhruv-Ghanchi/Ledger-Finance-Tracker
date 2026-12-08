# helpers: ui (list elements), tapt "<text or desc substring>" [nth], shot name
export MSYS_NO_PATHCONV=1
ADB="${ADB:-adb}"
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && (pwd -W 2>/dev/null || pwd))"; S="${SBX_OUT:-$H/../out}"; mkdir -p "$S/mshots"
ui() { $ADB shell uiautomator dump /sdcard/u.xml >/dev/null; $ADB exec-out cat /sdcard/u.xml > "$S/u.xml"; PYTHONIOENCODING=utf-8 python "$H/uiparse.py" "$S/u.xml" "$@"; }
tapt() { local xy; xy=$(ui --find "$1" "${2:-0}"); [ -z "$xy" ] && { echo "NOT FOUND: $1"; return 1; }; $ADB shell input tap $xy; }
shot() { $ADB exec-out screencap -p > "$S/mshots/$1.png"; }
typ() { $ADB shell input text "$1"; }
