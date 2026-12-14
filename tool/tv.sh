# Drive an Android TV (emulator or Shield) from Git Bash: source tool/tv.sh
#   E=emulator-5554 (default) or E=192.168.1.128:5555
#   k DPAD_DOWN DPAD_CENTER   remote keys (BACK, DPAD_LEFT/RIGHT/UP/DOWN…)
#   shot name                 screenshot to build/emu/name.png (960 px wide)
#   perf                      frame timings of a --dart-define=PERF=true build
E=${E:-emulator-5554}
D=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build/emu
mkdir -p "$D"
k() { for x in "$@"; do adb -s "$E" shell input keyevent "$x"; done; }
shot() { adb -s "$E" exec-out screencap -p > "$D/raw.png" && ffmpeg -loglevel error -y -i "$D/raw.png" -vf scale=960:-1 "$D/$1.png"; }
perf() { adb -s "$E" logcat -d -s flutter | grep PERF | tail -${1:-5}; }

# Real remote presses, held keys included (repeats like the physical remote),
# through a virtual keyboard (tool/remotekey, pushed to /data/local/tmp):
#   rk tap:RIGHT:3 hold:RIGHT:2.5 sleep:1 tap:OK tap:BACK
rk() { MSYS_NO_PATHCONV=1 adb -s "$E" shell /data/local/tmp/remotekey "$@"; }
