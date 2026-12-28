#!/bin/bash
# Runs powerplan.sh against a fake T618 file tree, under mksh (the shell Android uses).
SH=${1:-mksh}; HERE=$(cd "$(dirname "$0")" && pwd); S0=$HERE/../app/src/main/assets/engine
T=$(mktemp -d); R=$T/root; export PP_ROOT=$R PP_HOME=$T/home PP_OUT=$T/out; B=$T/bin
mkdir -p $B $PP_HOME $PP_OUT; pass=0; fail=0
f() { mkdir -p "$(dirname "$R$1")"; echo "$2" > "$R$1"; }
C=/sys/devices/system/cpu; Q=$C/cpufreq
for p in "0 614400" "6 1228800"; do set -- $p
  f $Q/policy$1/cpuinfo_min_freq $2; f $Q/policy$1/cpuinfo_max_freq 2002000
  f $Q/policy$1/scaling_min_freq 2002000; f $Q/policy$1/scaling_max_freq 2002000
  f $Q/policy$1/scaling_governor userspace; f $Q/policy$1/scaling_cur_freq 2002000
  f $Q/policy$1/scaling_fix_freq 2002000; done
f $C/cpu6/online 1; f $C/cpu7/online 1
printf '614400 100\n1536000 0\n2002000 5000\n' > $R$Q/policy0/stats.tmp; mkdir -p $R$Q/policy{0,6}/stats
mv $R$Q/policy0/stats.tmp $R$Q/policy0/stats/time_in_state; printf '1228800 100\n1536000 0\n2002000 900\n' > $R$Q/policy6/stats/time_in_state
G=/sys/class/devfreq/60000000.gpu; f $G/governor performance; f $G/min_freq 850000000; f $G/max_freq 850000000; f $G/cur_freq 384000000
f $G/available_frequencies "384000000 512000000 614400000 768000000 850000000"
D=/sys/class/devfreq/scene-frequency; f $D/governor userspace; f $D/userspace/set_freq 1866
f $D/sprd-governor/ddrinfo_freq_table "256 384 512 768 1024 1333 1536 1866 "; f $D/sprd-governor/ddrinfo_cur_freq 1866
f /sys/class/backlight/sprd_backlight/brightness 100; f /sys/class/backlight/sprd_backlight/max_brightness 255
W=/sys/class/power_supply; f $W/sc27xx-fgu/type Unknown; f $W/sc27xx-fgu/current_now -480000
f $W/sc27xx-fgu/capacity 80; f $W/sc27xx-fgu/charge_now 1500000; f $W/usb/type USB; f $W/usb/online 0
f $W/sc27xx-fgu/voltage_now 4000000; f $W/sc27xx-fgu/constant_charge_voltage 0
# laid out as on a real Rotate: "battery" repeats the gauge, but only the gauge has the charger's voltage
f $W/battery/type Battery; f $W/battery/online 1; for x in current_now voltage_now; do ln -s ../sc27xx-fgu/$x $R$W/battery/$x; done
f $W/aw32257-charger/type USB; f $W/aw32257-charger/online 0; f $W/aw32257-charger/constant_charge_current 1860000
f /sys/class/wakeup/w0/name wlan; f /sys/class/wakeup/w0/total_time_ms 1000; f /sys/class/wakeup/w1/name alarmtimer; f /sys/class/wakeup/w1/total_time_ms 500
f /sys/class/net/wlan0/statistics/rx_packets 1000; f /proc/asound/card0/pcm0p/sub0/status closed
f /sys/class/thermal/thermal_zone0/type soc-thmzone; f /sys/class/thermal/thermal_zone0/temp 90300
f /sys/class/thermal/thermal_zone1/type board-thmzone; f /sys/class/thermal/thermal_zone1/temp 46000
f /sys/power/suspend_stats/success 12; f /sys/power/suspend_stats/fail 1
for g in top-app foreground background system-background restricted; do f /dev/cpuset/$g/cpus 0-7; done
f /dev/cpuset/background/cpus 0-3
f /data/media/0/Android/data/com.retroarch.aarch64/files/retroarch.cfg 'run_ahead_enabled = "true"'
f /proc/uptime "1000.00 1.0"
# mocks
echo com.android.launcher3 > $T/fg; : > $T/calls
cat > $B/dumpsys <<X
#!/bin/sh
if [ "\$1" = SurfaceFlinger ]; then
  case "\$*" in *clear*) cat $T/fr > $T/fr0 ;; *dump*)
    [ ! -e $T/glitched ] && [ "\$(cat $R$C/cpu6/online)" = 0 ] && [ "\$(cat $R$Q/policy0/scaling_max_freq)" = 1536000 ] && { : > $T/glitched; echo 0 > $T/fr0; echo 90000 > $T/fr2; printf 'layerName = SurfaceView[com.retroarch.aarch64/x](BLAST)#9\\ntotalFrames = 90000\\n'; exit 0; }; printf 'layerName = StatusBar#1\ntotalFrames = 9999\nlayerName = SurfaceView[com.retroarch.aarch64/x](BLAST)#9\ntotalFrames = %s\n' \$((\$(cat $T/fr) - \$(cat $T/fr0))) ;; esac; exit 0; fi
echo "  topResumedActivity=ActivityRecord{12ab u0 \$(cat $T/fg)/.Main t12}"
X
printf '#!/bin/sh\n[ "$1" = com.retroarch.aarch64 ] && echo 4242\n' > $B/pidof
printf '#!/bin/sh\necho "cmd $*" >> %s\n[ "$1" = package ] && printf "priority=0\\ncom.cocoon.fe/.Home\\n"\n[ "$2" = enabled ] && echo 0\nexit 0\n' $T/calls > $B/cmd
printf '#!/bin/sh\necho "svc $*" >> %s\n' $T/calls > $B/svc
printf '#!/bin/sh\necho "settings $*" >> %s\n[ "$1" = get ] && echo 1\n' $T/calls > $B/settings
f /sys/kernel/wakeup_reasons/last_resume_reason "57 sc27xx-rtc"
printf '#!/bin/sh\n[ -z "$1" ] && echo "[persist.gammaos.performance_mode]: [max]"\n' > $B/getprop
printf '#!/bin/sh\necho "am $*" >> %s\n' $T/calls > $B/am
chmod +x $B/*; export PATH=$B:$PATH
sed "s#/system/bin/sh#$SH#g" $S0/powerplan.sh > $T/powerplan.sh; cp $S0/profiles.default $T/; S=$T/powerplan.sh   # no Android shell here
export PP_INSTALLED=$T/de PP_DATA=$T/data PP_BOOTD=$T/service.d PP_OLD=$T/adb; mkdir -p $PP_INSTALLED $PP_DATA/files/inbox $PP_OLD/magisk
printf 'INTERVAL=1\nSLEEP_GRACE=2\nPP_SETTLE=1\nPP_SEG=3\nPP_NOCORE=10\nSNAP_WAIT=1\n' > $PP_HOME/config
app() { echo "$1" > $T/fg; f /dev/cpuset/top-app/cgroup.procs "$RANDOM"; }
core() { mkdir -p $R/proc/4242; echo "7f00-7f01 r-xp 00000000 fd:00 1 /data/user/0/com.retroarch.aarch64/cores/$1_libretro_android.so" > $R/proc/4242/maps; }
is() { local v; v=$(cat "$R$1" 2>/dev/null); if [ "$v" = "$2" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $3: $1 = '$v', wanted '$2'"; fi; }
has() { if grep -q -- "$2" "$1" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $3: '$2' not in $1"; fi; }
hasnt() { if grep -q -- "$2" "$1" 2>/dev/null; then fail=$((fail+1)); echo "FAIL $3: '$2' in $1"; else pass=$((pass+1)); fi; }

$SH $S doctor > $T/doc
has $T/doc "A55 is pinned" doctor; has $T/doc "GPU is pinned" doctor; has $T/doc "RAM clock is locked at 1866" doctor
has $T/doc "Chip reads far hotter" doctor; has $T/doc "Run-Ahead" doctor; has $T/doc "performance_mode" doctor; has $T/doc "drawing 480 mA" doctor; has $T/doc "battery: type=Battery online=1 voltage_now=4000000 current_now=-480000" doctor

# booted with the screen off, when GammaOS holds everything low
app com.cocoon.fe; f $Q/policy0/scaling_governor powersave; f $D/userspace/set_freq 512; f /sys/class/backlight/sprd_backlight/brightness 0
$SH $S daemon & DP=$!; sleep 5; is $Q/policy0/scaling_max_freq 2002000 boot-dark
f $Q/policy0/scaling_governor userspace; f $D/userspace/set_freq 1866; f /sys/class/backlight/sprd_backlight/brightness 100; sleep 5
is $Q/policy0/scaling_governor schedutil launcher; is $Q/policy0/scaling_max_freq 1820000 launcher; is $Q/policy0/scaling_min_freq 614400 launcher
is $C/cpu6/online 1 launcher; is $Q/policy6/scaling_max_freq 1228800 launcher; is $Q/policy0/scaling_fix_freq 0 launcher

core mgba; app com.retroarch.aarch64; sleep 2.5
is $Q/policy0/scaling_max_freq 1536000 gba; is $C/cpu6/online 0 gba; is $C/cpu7/online 0 gba
is $G/max_freq 614400000 gba; is $G/min_freq 384000000 gba; is $G/governor simple_ondemand gba; is $D/userspace/set_freq 512 gba
# kernel that forgets cpusets on hotplug
f /dev/cpuset/top-app/cpus 0-5
core swanstation; sleep 7      # core swap without a new process
is $C/cpu6/online 1 psx; is $Q/policy6/scaling_max_freq 1536000 psx; is $D/userspace/set_freq 1024 psx; is /dev/cpuset/top-app/cpus 0-7 cpuset
echo "12-27 13:40:00 pkg:com.android.permissioncontroller -> heavy (A55 2002, A75 2002, GPU 850 MHz)" >> $PP_HOME/powerplan.log   # as 1.0.0 logged it
app com.android.permissioncontroller; sleep 2.5; has $PP_HOME/run/active "^ui pkg:com.android.permissioncontroller" "permission box"; is $Q/policy0/scaling_max_freq 1820000 "permission box"
$SH $S dump > $T/seen; sed -n '/^.seen/,/^.events/p' $T/seen > $T/seen1; hasnt $T/seen1 "permissioncontroller ->" "games list"; has $T/seen1 "^core:mgba -> light" "games list"
sed -n '/^.events/,$p' $T/seen > $T/seen2; has $T/seen2 " start 1" events; has $T/seen2 " core:mgba -> light " events; hasnt $T/seen2 "> ui" events
app com.unknown.game; sleep 2.5
is $Q/policy6/scaling_max_freq 2002000 unknown; is $Q/policy0/scaling_min_freq 614400 unknown; is $D/userspace/set_freq 1866 unknown

# held back at the limit -> steps up, later retries
core snes9x; app com.retroarch.aarch64; sleep 2.5; is $C/cpu6/online 0 snes
t=0; for i in 1 2 3 4 5 6 7 8; do t=$((t+100)); printf '614400 100\n1536000 %s\n2002000 5000\n' $t > $R$Q/policy0/stats/time_in_state; sleep 1; done
is $C/cpu6/online 0 bump; is $Q/policy0/scaling_max_freq 2002000 bump; has $PP_HOME/powerplan.log "stepping up" bump
f /proc/uptime "1400.00 1.0"; sleep 2.5; is $Q/policy0/scaling_max_freq 1536000 bump-decay
# clock at its limit, but the busiest thread is only 60% busy: must stay in light
th() { f /proc/4242/task/4242/stat "4242 (Thread) (x) S 1 1 1 0 -1 0 0 0 0 0 $1 $2 0 0 20 0 1 0 0"; f /proc/4242/task/4250/stat "4250 (audio) S 1 1 1 0 -1 0 0 0 0 0 5 5 0 0 20 0 1 0 0"; }
core nestopia; app com.retroarch.aarch64; th 1000 200; sleep 2.5
( u=140000; k=1000; t=1000; while [ ! -e $T/st ]; do u=$((u+20)); k=$((k+${BUSYPCT:-12})); t=$((t+20)); echo "$((u/100)).$(printf %02d $((u%100))) 1.0" > $T/u; mv $T/u $R/proc/uptime; th $k 200; printf '614400 100\n1536000 %s\n2002000 5000\n' $t > $T/tis; mv $T/tis $R$Q/policy0/stats/time_in_state; sleep 0.2; done ) & XP=$!
sleep 11; touch $T/st; wait $XP; has $PP_HOME/powerplan.log "nestopia: clock at its limit but keeping up (busiest thread [56][0-9]%)" keepup; hasnt $PP_HOME/powerplan.log "nestopia: short" keepup; is $Q/policy0/scaling_max_freq 1536000 keepup
rm -r $R/proc/4242/task

# player presses the GammaOS Max Performance tile
f $Q/policy0/scaling_governor performance; sleep 4.5
is $Q/policy0/scaling_governor performance yield; is $C/cpu6/online 1 yield; has $PP_HOME/powerplan.log "GammaOS (performance), leaving them alone" yield
core gambatte; app com.retroarch.aarch64; sleep 3; is $Q/policy0/scaling_governor schedutil retake; is $C/cpu6/online 0 retake

# 8 h sleep, 20.8 mAh used -> 2.6 mA
f /sys/class/backlight/sprd_backlight/brightness 0; sleep 6
has $T/calls "svc wifi disable" sleep; has $T/calls "force-idle deep" sleep; has $T/calls "deviceidle enable all" doze-enable; has $T/calls "svc bluetooth disable" sleep
has $T/calls "put global ble_scan_always_enabled 0" sleep; is $Q/policy0/scaling_max_freq 1144000 sleep-clocks; is $G/max_freq 384000000 sleep-clocks
f /proc/uptime "30200.00 1.0"; f $W/sc27xx-fgu/charge_now 1479200; f /sys/class/wakeup/w0/total_time_ms 61000
f /sys/class/backlight/sprd_backlight/brightness 100; sleep 4
has $T/calls "svc wifi enable" wake; has $T/calls "deviceidle unforce" wake; has $T/calls "svc bluetooth enable" wake; has $T/calls "put global wifi_scan_always_enabled 1" wake
is $Q/policy0/scaling_max_freq 1536000 wake-clocks; [ -e $PP_HOME/bt_off ] && { fail=$((fail+1)); echo "FAIL marker left"; }; has $PP_HOME/sleep.log "woke 1x (1x 57 sc27xx-rtc)" waker; has $PP_HOME/sleep.log "2.6 mA" sleeplog; has $PP_HOME/sleep.log "good" sleeplog; has $PP_HOME/sleep.log "wlan 60s" sleeplog
# 8 h sleep, 296 mAh used -> 37 mA; music playing at first must not be cut off
: > $T/calls; f /proc/asound/card0/pcm0p/sub0/status "state: RUNNING"
f /sys/class/backlight/sprd_backlight/brightness 0; sleep 6; hasnt $T/calls "svc wifi disable" music
f /proc/asound/card0/pcm0p/sub0/status closed; sleep 5; has $T/calls "svc wifi disable" music-ended
f /proc/uptime "59000.00 1.0"; f $W/sc27xx-fgu/charge_now 1183200; f /sys/class/backlight/sprd_backlight/brightness 100; sleep 3
has $PP_HOME/sleep.log "NOT reaching deep sleep" sleeplog2; has $PP_HOME/sleep.log "37.0 mA" sleeplog2

mail() { echo "$*" > $PP_DATA/files/inbox/t; mv $PP_DATA/files/inbox/t $PP_DATA/files/inbox/$(date +%s%N).req; }
# compare, while the daemon runs
( while [ ! -e $T/stop ]; do g=$(cat $R$Q/policy0/scaling_governor); o=$(cat $R$C/cpu6/online)
  x=$(cat $R$Q/policy0/scaling_max_freq); y=$(cat $R$Q/policy6/scaling_max_freq)
  if [ "$o" = 1 ]; then c=400000; [ "$y" = 1536000 ] && c=330000; k=8; elif [ "$x" = 1536000 ]; then c=260000; k=20; else c=290000; k=12; fi
  U=$((${U:-3000000}+20)); K=$((${K:-1000}+k)); echo "$((U/100)).$(printf %02d $((U%100))) 1.0" > $T/u2; mv $T/u2 $R/proc/uptime; th $K 200; FR=$((${FR:-0}+12-(k==20)*3)); echo $FR > $T/fr1; mv $T/fr1 $T/fr; echo -$c > $T/cn; mv $T/cn $R$W/sc27xx-fgu/current_now; sleep 0.2; done ) & SP=$!
rm $R/proc/4242/maps; echo com.cocoon.fe > $T/fg; $SH $T/powerplan.sh compare; sleep 3; has $PP_HOME/powerplan.log "waiting for a game (on screen: pkg:com.cocoon.fe)" arm
$SH $T/powerplan.sh compare | grep -q "Battery test: waiting" && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL second press"; }
core gambatte; app com.retroarch.aarch64
# the tile asks during the measurement: silence would make it say "Not running"
for i in $(seq 80); do grep -q "^measuring" $PP_HOME/run/compare 2>/dev/null && break; sleep 0.5; done; rm -f $PP_DATA/files/status; mail dump; sleep 3
has $PP_DATA/files/status "^running=1" "asked during a test"; has $PP_DATA/files/status "^test=measuring core:gambatte" "asked during a test"; [ -e $PP_HOME/run/paused ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL asked too late, the test was over"; }
for i in $(seq 60); do [ -s $PP_HOME/compare.txt ] && break; sleep 1; done
has $PP_HOME/compare.txt "light    260 mA   7.3 h" own-copy; has $PP_HOME/compare.txt "Best for this game: light2" best; has $PP_HOME/learned "core:gambatte light2" learned; has $PP_HOME/powerplan.log "test: finished" stage; has $T/calls "am broadcast --include-stopped-packages -n com.artifact.powerplan/.EngineReceiver" "app told"
has $PP_OUT/compare.txt "mid " compare; hasnt $PP_OUT/compare.txt WARNING compare
sleep 3; is $Q/policy0/scaling_governor schedutil after-compare; is $C/cpu6/online 0 after-compare; is $Q/policy0/scaling_max_freq 2002000 learned-applied
# RetroArch whose core cannot be read still gets tested; going to sleep cancels cleanly
rm $R/proc/4242/maps $PP_HOME/compare.txt; $SH $T/powerplan.sh compare >/dev/null; for i in $(seq 40); do [ -e $PP_HOME/run/paused ] && break; sleep 1; done
has $PP_HOME/run/compare "no core loaded" nocore
f /sys/class/backlight/sprd_backlight/brightness 0; sleep 7; f /sys/class/backlight/sprd_backlight/brightness 100; sleep 4
has $PP_HOME/powerplan.log "test: stopped, the screen went off" abort; hasnt $PP_HOME/powerplan.log "no core loaded): clocks changed" abort-clocks; is $Q/policy0/scaling_governor schedutil abort-clocks; [ -e $PP_HOME/run/paused ] && { fail=$((fail+1)); echo "FAIL left paused"; }
core gambatte; app com.retroarch.aarch64; sleep 3; is $C/cpu6/online 0 after-abort
touch $T/stop; wait $SP

bad() { fail=$((fail+1)); echo "FAIL $*"; }
# --- the app's mailbox, including requests that must be ignored
app com.artifact.powerplan; sleep 3; has $PP_DATA/files/status "^running=1" status; has $PP_DATA/files/status "^mode=auto" status; has $PP_DATA/files/status "^\[test\]" status; has $PP_DATA/files/status "learned core:gambatte light2" status
mail cfg WIFI_OFF_IN_GAMES 1; mail rule core:gambatte light; mail cfg "AUTO_BUMP;id" 1; mail cfg AUTO_BUMP '$(id)'; mail unknown now; sleep 4
has $PP_HOME/config "^WIFI_OFF_IN_GAMES=1" mail; has $PP_HOME/profiles "core:gambatte light" mail; hasnt $PP_HOME/learned gambatte mail; hasnt $PP_HOME/config "id" mail
[ -z "$(ls $PP_DATA/files/inbox)" ] && pass=$((pass+1)) || bad "inbox not emptied"
has $PP_DATA/files/status "^WIFI_OFF_IN_GAMES=1" mail
# --- Wi-Fi off in a known game, back on in the launcher, never for unknown apps
: > $T/calls; core gambatte; app com.retroarch.aarch64; sleep 3; hasnt $T/calls "svc wifi disable" wifi-too-soon; is $Q/policy0/scaling_max_freq 1536000 mail-rule
sleep 7; has $T/calls "svc wifi disable" wifi-game; [ -e $PP_HOME/wifi_game ] || bad "no wifi marker"
has $T/calls "put global wifi_scan_always_enabled 0" scan-game; hasnt $T/calls "put global ble_scan_always_enabled" scan-game; has $PP_HOME/powerplan.log "core:gambatte: Wi-Fi and scanning off while playing" scan-game
[ "$(grep -nm1 'wifi_scan_always_enabled 0' $T/calls | cut -d: -f1)" -lt "$(grep -nm1 'svc wifi disable' $T/calls | cut -d: -f1)" ] && pass=$((pass+1)) || bad "Wi-Fi off before scanning"
app com.cocoon.fe; sleep 7; has $T/calls "svc wifi enable" wifi-back; [ -e $PP_HOME/wifi_game ] && bad "wifi marker left"
has $T/calls "put global wifi_scan_always_enabled 1" scan-back; [ -e $PP_HOME/scan_game ] && bad "scan marker left"
$SH $S dump | sed -n '/^.events/,$p' > $T/ev0; has $T/ev0 "Wi-Fi and scanning off while playing" scan-diary; has $T/ev0 "Wi-Fi and scanning back on" scan-diary
: > $T/calls; app com.unknown.browser; sleep 10; hasnt $T/calls "svc wifi disable" wifi-browser; hasnt $T/calls "wifi_scan_always_enabled 0" scan-browser
# on the charger Wi-Fi itself is left alone, but scanning still stops
f $W/usb/online 1; : > $T/calls; app com.retroarch.aarch64; sleep 10; hasnt $T/calls "svc wifi disable" scan-charging; has $T/calls "put global wifi_scan_always_enabled 0" scan-charging
f $W/usb/online 0; app com.cocoon.fe; sleep 7; has $T/calls "put global wifi_scan_always_enabled 1" scan-charging; hasnt $T/calls "svc wifi enable" scan-charging
# --- report, self test, engine update through the mailbox
mail report; mail selftest; sleep 4; has $PP_DATA/files/report "PowerPlan engine" report; has $PP_DATA/files/selftest "^cpu=ok" selftest; has $PP_DATA/files/selftest "^gpu=ok" selftest; has $PP_DATA/files/selftest "^chip=ok" selftest; has $PP_DATA/files/selftest "^gauge=ok" selftest
mkdir -p $PP_DATA/files/engine $PP_HOME/bin; sed 's/^VERSION=.*/VERSION=9.9.9/' $S > $PP_DATA/files/engine/powerplan.sh; cp $S0/profiles.default $PP_DATA/files/engine/
app com.artifact.powerplan; mail update; sleep 6; has $PP_DATA/files/status "^version=9.9.9" update; has $PP_HOME/powerplan.log "start 9.9.9" update
core gambatte; app com.retroarch.aarch64; sleep 3
$SH $S set off; sleep 2.5; is $Q/policy0/scaling_governor userspace off; is $Q/policy0/scaling_min_freq 2002000 off; is $C/cpu6/online 1 off; is $D/userspace/set_freq 1866 off
$SH $S set heavy; sleep 2.5; is $Q/policy0/scaling_governor schedutil heavy; is $Q/policy6/scaling_max_freq 2002000 heavy
# off means off in sleep too, and the diary says when saving came back
$SH $S set off; sleep 2.5; : > $T/calls; f /sys/class/backlight/sprd_backlight/brightness 0; sleep 8; hasnt $T/calls "disable" "sleep while off"; f /sys/class/backlight/sprd_backlight/brightness 100; sleep 3
$SH $S set auto; sleep 2.5; is $C/cpu6/online 0 auto; $SH $S status
$SH $S dump | sed -n '/^.events/,$p' > $T/ev; has $T/ev "off: clocks handed back" diary; has $T/ev "on: setting clocks again" diary
# --- a charger above 10 W: worked out from the battery, warned about once, also with saving off or the screen off
app com.artifact.powerplan; f $W/sc27xx-fgu/current_now -200000; sleep 12; hasnt $T/calls "CHARGER_HIGH" "unplugged"
f $W/usb/online 1; f $W/sc27xx-fgu/constant_charge_voltage 5050000; f $W/sc27xx-fgu/current_now 1500000; sleep 9
has $PP_DATA/files/status "^input_mw=[67][0-9][0-9][0-9]$" "normal charger"; has $PP_DATA/files/status "^input_mv=5050$" "normal charger"; has $PP_DATA/files/status "^input_high=$" "normal charger"; hasnt $T/calls "CHARGER_HIGH" "normal charger"
# a real 5 V 2 A adapter: a busy moment before plugging in must not count on top of what the chip lets through
f $W/usb/online 0; f $W/sc27xx-fgu/current_now -900000; sleep 26
f $W/usb/online 1; f $W/sc27xx-fgu/constant_charge_voltage 4738000; f $W/sc27xx-fgu/voltage_now 4327000; f $W/sc27xx-fgu/current_now 1634000; sleep 9
has $PP_DATA/files/status "^input_mw=8942$" "5 V 2 A adapter"; has $PP_DATA/files/status "^input_mv=4738$" "5 V 2 A adapter"; hasnt $T/calls "CHARGER_HIGH" "5 V 2 A adapter"
f $W/sc27xx-fgu/voltage_now 4000000; f $W/aw32257-charger/constant_charge_current 2480000; f $W/sc27xx-fgu/current_now 2400000; sleep 9
has $PP_DATA/files/status "^input_high=power$" "strong charger"; has $T/calls "am broadcast .*CHARGER_HIGH --es kind power --ei peak 1[01][0-9][0-9][0-9]$" "strong charger"
f $W/sc27xx-fgu/current_now 500000; sleep 5; f $W/sc27xx-fgu/current_now 2400000; sleep 7; [ "$(grep -c CHARGER_HIGH $T/calls)" = 1 ] && pass=$((pass+1)) || bad "warned $(grep -c CHARGER_HIGH $T/calls) times in one go"
f $W/usb/online 0; f $W/sc27xx-fgu/current_now -200000; sleep 6; has $PP_DATA/files/status "^input_high=$" "unplugged again"
: > $T/calls; $SH $S set off; f /sys/class/backlight/sprd_backlight/brightness 0; f $W/usb/online 1; f $W/sc27xx-fgu/current_now 300000; f $W/sc27xx-fgu/constant_charge_voltage 9000000; sleep 11
has $T/calls "CHARGER_HIGH --es kind voltage --ei peak 9000$" "9 V, screen off, saving off"; $SH $S dump | grep -q " charger: 9000 mV" && pass=$((pass+1)) || bad "charger not in the activity list"
f $W/usb/online 0; f $W/sc27xx-fgu/current_now -200000; f /sys/class/backlight/sprd_backlight/brightness 100; $SH $S set auto; sleep 7
$SH $S stop; wait $DP 2>/dev/null; sleep 4; is $Q/policy0/scaling_governor userspace stop; is $C/cpu6/online 1 stop; is $G/max_freq 850000000 stop; is $G/min_freq 850000000 stop
# --- install: refuses another chip and leaves nothing behind
echo 1800000 > $R$Q/policy0/cpuinfo_max_freq; PP_HOME=$T/other $SH $S install > $T/inst0; has $T/inst0 "^chip=other" other-chip; hasnt $T/inst0 "^engine=ok" other-chip; [ -e $T/other ] && bad "other chip: files left"; echo 2002000 > $R$Q/policy0/cpuinfo_max_freq
# --- install: replaces the old module, starts, survives a reboot, cleans up after itself
OM=$PP_OLD/modules/rotate-battery; OD=$PP_OLD/rotate-battery; mkdir -p $OM $OD/run; echo "core:snes9x light2" > $OD/learned; : > $PP_HOME/learned
printf 'echo $$ > %s/run/pid\ntrap "echo bye > %s/bye; exit 0" TERM\nwhile :; do sleep 0.5; done\n' $OD $T > $OM/rbat.sh
for x in uninstall.sh service.sh action.sh module.prop; do echo : > $OM/$x; done; for x in wifi_off bt_off ble_scan_always_enabled config rbat.log run/doze run/orig; do : > $OD/$x; done
$SH $OM/rbat.sh daemon & sleep 1; : > $T/calls
$SH $S install > $T/inst; has $T/inst "^old=removed" install; has $T/inst "^module=none" install; has $T/inst "^boot=ok" install; has $T/inst "^cpu=ok" install; has $T/inst "^engine=ok" install; has $PP_HOME/learned "core:snes9x light2" install
has $T/bye bye "old module asked to stop"; pgrep -f $OM/rbat.sh >/dev/null && bad "old module still running"
[ -e $OD ] && bad "old module data left: $(ls $OD)"; [ "$(ls $OM | tr '\n' ' ')" = "disable module.prop remove " ] && pass=$((pass+1)) || bad "old module folder: $(ls $OM | tr '\n' ' ')"
for x in "svc wifi enable" "svc bluetooth enable" "settings put global ble_scan_always_enabled 1" "cmd deviceidle unforce"; do has $T/calls "$x" "old settings undone"; done
hasnt $T/calls "settings put global wifi_scan_always_enabled 1" "setting it never changed"
$SH $S takeover > $T/again; hasnt $T/again "old=" "second time"
# --- one that will not stop is ended, and its clocks are put back for it
rm -f $OM/remove $OM/disable; mkdir -p $OD/run; echo "$R$Q/policy0/scaling_governor performance" > $OD/run/orig; : > $OM/uninstall.sh
printf 'trap "" TERM\nwhile :; do sleep 0.5; done\n' > $OM/rbat.sh; $SH $OM/rbat.sh daemon & sleep 0.5
$SH $S stop >/dev/null; sleep 4; f $Q/policy0/scaling_governor schedutil; $SH $S start boot >/dev/null; is $Q/policy0/scaling_governor performance "stubborn old module"
pgrep -f $OM/rbat.sh >/dev/null && bad "stubborn old module still running"; [ -e $OD ] && bad "stubborn: data left"; [ -e $OM/uninstall.sh ] && bad "stubborn: uninstall script left"
f $Q/policy0/scaling_governor userspace; sleep 2
$SH -n $PP_BOOTD/powerplan.sh || bad "boot script"; has $PP_BOOTD/powerplan.sh "powerplan.sh start boot" bootscript
# locked storage (a PIN not entered yet) must not look like an uninstall
mv $PP_DATA $T/locked; sleep 24; [ -e $PP_HOME/powerplan.log ] && pass=$((pass+1)) || bad "engine removed itself while the device was locked"; mv $T/locked $PP_DATA
cp $PP_HOME/powerplan.log $T/keep.log; cp $PP_HOME/sleep.log $T/keep.sleep; cp $PP_HOME/config $T/keep.cfg
$SH $S cleanup; [ -e $PP_HOME ] && bad "cleanup left $(ls $PP_HOME)"; [ -e $PP_BOOTD/powerplan.sh ] && bad "cleanup left boot script"
is $Q/policy0/scaling_governor userspace cleanup; is $C/cpu6/online 1 cleanup
mkdir -p $PP_HOME; cp $T/keep.log $PP_HOME/powerplan.log; cp $T/keep.sleep $PP_HOME/sleep.log; cp $T/keep.cfg $PP_HOME/config
echo 3 > $PP_HOME/strikes; timeout 5 $SH $S daemon; has $PP_HOME/powerplan.log "disabled after 3 short boots" strikes; is $Q/policy0/scaling_governor userspace strikes
has $PP_HOME/powerplan.log "sleep: off: Wi-Fi, Bluetooth, scanning" diary; has $PP_HOME/powerplan.log "sleep: on: Wi-Fi, Bluetooth, scanning" diary
echo "--- log"; cat $PP_HOME/powerplan.log; echo "--- sleep"; cat $PP_HOME/sleep.log
echo "[$SH] passed $pass, failed $fail"; rm -rf "${T:?}"; [ $fail = 0 ]
