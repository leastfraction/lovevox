#!/bin/bash
# Headless test suite for sunvox.lua. Needs LOVE 11.5 and xvfb (or a display); no audio device (SunVox runs offline).
#   usage: tools/run_tests.sh            env: LOVE=/path/to/love (default: love on PATH, else the box's AppImage tree)
#   needs: bash, python3 (to build the .love zip), xvfb-run
# Runs: (1) the suite from the game folder   (2) the same suite from a zipped .love (exercises the copy-DLL-to-save-dir path)
#       (3) a real-time sv_init smoke test (skipped if there is no audio device)
#       The strict-globals check is part of (1)/(2): the selftest loads sunvox.lua in an environment that records every global access.
# Output: test_output/results_folder.txt, results_zip.txt, test_log_*.txt ; exit status 0 only if every check passed.
set -u
cd "$(dirname "$0")/.."
ROOT=$PWD
LOVE=${LOVE:-$(command -v love || echo /home/box/tools/love/squashfs-root/AppRun)}
OUT=$ROOT/test_output; mkdir -p "$OUT"
filter() { grep -v "^ALSA\|^AL lib\|^SOUND\|^Max memory\|^Desired\|^Not freed\|^MEMORY CLEANUP" || true; }
run() { timeout 300 xvfb-run -a -s "-screen 0 1024x768x24" "$@"; }
fail=0

echo "== (1) game folder"
SUNVOX_TEST_OUT=$OUT run "$LOVE" "$ROOT" --test 2>&1 | filter | tee "$OUT/test_log_folder.txt" | grep -E "FAIL|checks,|Error|error:" ; s=${PIPESTATUS[0]}
cp "$OUT/results.txt" "$OUT/results_folder.txt" 2>/dev/null; [ "$s" -eq 0 ] || fail=1

echo; echo "== (2) zipped .love: the binary must be copied into the save directory first"
SAVE=${XDG_DATA_HOME:-$HOME/.local/share}/love/love_sunvox
rm -rf "$SAVE/sunvox_lib"
T=$(mktemp -d); (cd "$ROOT" && python3 -m zipfile -c "$T/game.love" main.lua conf.lua sunvox.lua assets libs tests examples)
SUNVOX_EXPECT_COPY=1 SUNVOX_TEST_OUT=$OUT run "$LOVE" "$T/game.love" --test 2>&1 | filter | tee "$OUT/test_log_zip.txt" | grep -E "FAIL|checks,|Error|error:|zipped" ; s=${PIPESTATUS[0]}
cp "$OUT/results.txt" "$OUT/results_zip.txt" 2>/dev/null; [ "$s" -eq 0 ] || fail=1
echo "copied binary: $(ls -la "$SAVE"/sunvox_lib/*/ 2>/dev/null | grep sunvox.so)"
rm -rf "$T"; rm -f "$OUT/results.txt"

echo; echo "== (3) real-time smoke test (audio device needed)"
RT=$(mktemp -d); cp "$ROOT/sunvox.lua" "$RT/"; cp -r "$ROOT/libs" "$ROOT/assets" "$RT/"
cat > "$RT/conf.lua" <<'LUA'
function love.conf(t) t.window = nil t.modules.window = false t.modules.graphics = false t.modules.audio = false t.modules.sound = false t.identity = "love_sunvox_rt" end
LUA
cat > "$RT/main.lua" <<'LUA'
local sunvox = require("sunvox")
local ok, err = sunvox.init{}
if not ok then print("SKIP real-time: sv_init failed (" .. tostring(err):sub(1, 80) .. ")"); love.event.quit(0); return end
local p = assert(sunvox.load("assets/demo.sunvox"))
p:ctl("FILTER", "Freq", 12345)
local t0 = love.timer.getTime()
local v
local function applied() return math.abs(v - 12345) <= 6 end   -- the real range has 14000 steps: scaled values quantise
repeat love.timer.sleep(0.01); v = p:getCtl("FILTER", "Freq", 1) until applied() or love.timer.getTime() - t0 > 2
print(("real-time: controller applied by the audio thread after %.0f ms (value %d)"):format((love.timer.getTime() - t0) * 1000, v))
p:note("LEAD", "C5", 1, nil, 0.1); love.timer.sleep(0.2)
print("real-time: " .. (applied() and "PASS" or "FAIL"))
sunvox.deinit(); love.event.quit(applied() and 0 or 1)
LUA
run "$LOVE" "$RT" 2>&1 | filter | tee "$OUT/test_log_realtime.txt" | grep -E "real-time|SKIP|FAIL|Error"; s=${PIPESTATUS[0]}; [ "$s" -eq 0 ] || fail=1
rm -rf "$RT"

echo
if [ $fail -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "SOME TESTS FAILED (see $OUT)"; fi
exit $fail
