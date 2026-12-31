#!/usr/bin/env bash
# Play test: boots the built game under Xvfb with the software Vulkan driver (lavapipe),
# drives it from power-on through the menus into a race with the control pipe, saves
# screenshots along the way, and writes the fps/frame-time report.
# The runtime recreates its control pipe itself (unlink + mkfifo), so the writer connects
# only after the game has made it — a pipe opened before that writes into a dead inode.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$HERE"
ID=$(python3 -c 'import json; print(json.load(open("game.json"))["id"])')
[ -x "$HERE/play/wii-recomp" ] || { echo "Build play/ first (scripts/setup-linux.sh)"; exit 1; }

mkdir -p smoke
rm -f smoke/*.ppm smoke/*.png smoke/run.log smoke/control smoke/race.txt

export DISPLAY=:99
Xvfb :99 -screen 0 1280x720x24 >/dev/null 2>&1 &
XVFB_PID=$!
trap 'kill "${GAME_PID:-}" "$XVFB_PID" "${WRITER_PID:-}" 2>/dev/null || true' EXIT

ICD=$(ls /usr/share/vulkan/icd.d/lvp_icd*.json 2>/dev/null | head -1 || true)
[ -n "$ICD" ] && export VK_ICD_FILENAMES="$ICD"

export WII_RECOMP_MUTE=1
export WII_RECOMP_SCALE=1
# Per-second frame counts (FPS_LOG), every frame's time in ms (FRAME_LOG), and the
# per-second draw counts (ACTIVITY) the race check below reads.
export WII_RECOMP_FPS_LOG=1
export WII_RECOMP_FRAME_LOG=1
export WII_RECOMP_ACTIVITY=1
PIPE_PATH="$HERE/smoke/control"
export WII_RECOMP_CONTROL="$PIPE_PATH"

# A placeholder with a valid Dolphin-style pack name: the HD loader counts it when the
# first texture is decoded (the check below looks for that log line), proving the hook is
# in the built runtime and reading the pack folder. Made before the game starts so it
# exists by the first texture.
mkdir -p play/mods/textures
: > "play/mods/textures/tex1_128x128_0123456789abcdef_14.png"

# The game gets a hard 1500 s ceiling (SIGKILL 10 s later if it ignores SIGTERM); the
# script normally ends it earlier with the console's power button. Software Vulkan on a
# slow runner may run the game slower than real time.
timeout -k 10 1500s bash -c 'cd play && exec ./wii-recomp "games/'"$ID"'.wrd"' > smoke/run.log 2>&1 &
GAME_PID=$!

# Taps A through the boot screens, the license and the menus (every screen's default
# button takes A), taking a picture every other tap. The runtime logs each second as
# "second N: D draws, C copies, S to screen": the menus redraw up to ~3,400 draws a
# frame, a race 13,000 to 15,000, so two seconds running at 8,000+ draws per displayed
# frame means the race has started. Then it holds A (accelerate) and takes race shots.
RACE_DRAWS_PER_FRAME=8000
(
  for i in $(seq 1 180); do [ -p "$PIPE_PATH" ] && break; sleep 1; done
  exec 9>"$PIPE_PATH"
  sleep 22
  echo "shot $HERE/smoke/shot-1.ppm" >&9

  # The FRAME_LOG prints several lines a second, so pick the activity lines out
  # first and only then take the last few.
  racing() {
    grep -aE '^second [0-9]+: [0-9]+ draws, [0-9]+ copies, [0-9]+ to screen' smoke/run.log 2>/dev/null | tail -n 4 |
      awk -v lim="$RACE_DRAWS_PER_FRAME" '{ d=$3; s=$7; if (s > 0 && d / s >= lim) hit++; else hit=0 } END { exit !(hit >= 2) }'
  }

  n=1
  tap=0
  while [ "$tap" -lt 50 ] && ! racing; do
    sleep 6
    echo "press a" >&9
    tap=$((tap + 1))
    if [ $((tap % 2)) -eq 0 ]; then
      n=$((n + 1))
      echo "shot $HERE/smoke/shot-$n.ppm" >&9
    fi
  done

  if racing; then
    n=$((n + 1))
    echo "shot $HERE/smoke/race-1.ppm" >&9
    sleep 2
    echo "hold a" >&9
    for r in 2 3 4; do
      sleep 12
      echo "shot $HERE/smoke/race-$r.ppm" >&9
    done
    sleep 2
    echo "release a" >&9
    echo "race: reached the track (race-*.png written)" > smoke/race.txt
  else
    n=$((n + 1))
    echo "shot $HERE/smoke/last-$n.ppm" >&9
    echo "race: NOT reached within $tap A taps" > smoke/race.txt
  fi
  sleep 3
  # Done: the console's power button saves and closes the run cleanly.
  echo "power" >&9
) &
WRITER_PID=$!

# The script ends its input with the console's power button; once the writer is done,
# give the game 15 s to close, then stop it so the job never sits out the whole timeout.
wait "$WRITER_PID" 2>/dev/null || true
for i in $(seq 1 15); do kill -0 "$GAME_PID" 2>/dev/null || break; sleep 1; done
kill "$GAME_PID" 2>/dev/null || true
wait "$GAME_PID" || true

echo "--- run log highlights:"
grep -E "drive:|title |running from|vi:|panic|fatal|crash|stop:" smoke/run.log | head -20 || true
echo "--- last lines:"
tail -n 8 smoke/run.log || true
for ppm in smoke/*.ppm; do
  [ -f "$ppm" ] && python3 scripts/ppm2png.py "$ppm"
done
# Frame rate and frame times from the runtime's own logs: WII_RECOMP_FPS_LOG prints "fps N"
# once a second and WII_RECOMP_FRAME_LOG prints each frame's time in ms ("frame X.XX").
# These numbers are for the software Vulkan driver this headless test runs on, not a GPU.
{
  grep -a '^fps ' smoke/run.log | awk '{ v=$2+0; s+=v; n++; if (n==1 || v<min) min=v; if (v>max) max=v } END { if (n) printf "frames per second (FPS_LOG, %d s): avg %.1f, min %.1f, max %.1f\n", n, s/n, min, max; else print "fps: no FPS_LOG lines in the log" }'
  grep -a '^frame ' smoke/run.log | awk '{ print $2+0 }' | sort -n > smoke/frame-times.txt
  awk 'NR==1 { min=$1 } { a[NR]=$1; s+=$1 } END { if (NR) { p95=a[int(NR*0.95)]; if (p95=="") p95=a[NR]; printf "frame time (FRAME_LOG, %d frames): avg %.2f ms, p95 %.2f ms, max %.2f ms\n", NR, s/NR, p95, a[NR] } else print "frame time: no FRAME_LOG lines in the log" }' smoke/frame-times.txt
  printf 'slow frames over 20 ms: %s\n' "$(grep -ac '^slow frame ' smoke/run.log || true)"
  grep -a '^second ' smoke/run.log | awk -v lim=8000 '{ d=$3; s=$7; if (s > 0) r=d/s; else r=0; n++; sum+=r; if (n==1 || r>peak) peak=r; if (s>0 && r>=lim) inrace++ } END { if (n) printf "draws per displayed frame (ACTIVITY): avg %.0f, peak %.0f; seconds at race level (>=%d): %d\n", sum/n, peak, lim, inrace+0 }'
} | tee smoke/fps.txt
echo "--- frame rate:"
cat smoke/fps.txt
if [ -f smoke/race.txt ]; then echo "--- race:"; cat smoke/race.txt; fi
if grep -aqE "game panic|game fatal error" smoke/run.log; then
  echo "FAIL: the game reported an error (see smoke/run.log)"
  exit 1
fi
grep -q '^frames per second' smoke/fps.txt || { echo "FAIL: no fps report was written"; exit 1; }
grep -q 'textures: 1 replacement(s) in mods/textures' smoke/run.log || { echo "FAIL: the HD texture loader was not called"; exit 1; }
SHOTS=$(ls smoke/shot-*.png smoke/race-*.png 2>/dev/null | wc -l)
echo "Screenshots written: $SHOTS"
[ "$SHOTS" -gt 0 ] || exit 1
if [ -f smoke/race.txt ] && grep -q 'NOT reached' smoke/race.txt; then
  echo "FAIL: the play test never reached a race (see smoke/last-*.png)"
  exit 1
fi
