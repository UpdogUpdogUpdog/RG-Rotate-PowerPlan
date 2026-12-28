#!/system/bin/sh
# PowerPlan engine: per-game power management for the Anbernic RG Rotate (Unisoc T618).
# Installed and started by the PowerPlan app; runs as root. Reads and writes sysfs directly.
# Runs under Android's mksh, whose arithmetic is 32-bit signed: keep every product below 2^31.
# PP_ROOT / PP_HOME redirect all paths, so the logic can be tested off-device.

VERSION=1.0.3
APP=com.artifact.powerplan
R=${PP_ROOT:-}
H=${PP_HOME:-/data/adb/powerplan}
OUT=${PP_OUT:-}   # /data/media/0 is internal storage, without depending on the /sdcard mount
if [ -z "$OUT" ]; then
  if [ -d /data/media/0 ]; then OUT=/data/media/0/Download/PowerPlan
  else OUT=/sdcard/Download/PowerPlan; fi
fi
# busybox has its own unrelated "svc"; make sure Android's tools come first.
[ -z "$R" ] && PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
case $0 in */*) MODDIR=${0%/*} ;; *) MODDIR=. ;; esac

CPU=$R/sys/devices/system/cpu
P0=$CPU/cpufreq/policy0   # 6x Cortex-A55
P6=$CPU/cpufreq/policy6   # 2x Cortex-A75

# ---- defaults, overridable in $H/config ------------------------------------
INTERVAL=3             # seconds between checks while the screen is on
BIG_CORES_OFF=1        # let the light profile switch the two A75 cores off
AUTO_BUMP=1            # step up one profile when a game is held back
WIFI_OFF_IN_SLEEP=1
WIFI_OFF_IN_GAMES=0    # only for emulators listed in the profiles, never for other apps
BT_OFF_IN_SLEEP=1
SCAN_OFF_IN_SLEEP=1    # background Wi-Fi/Bluetooth scanning, which runs even with both switched off
LOW_CLOCKS_IN_SLEEP=1  # for the short awake spells; a suspended chip has no clocks to lower
FORCE_DOZE=1
SLEEP_GRACE=10         # seconds of screen-off before the sleep steps run
BATTERY_MAH=1900       # capacity in the stock device tree (advertised as 2000)
INPUT_MAX_MW=10000     # the Rotate is rated for a 5 V, 2 A charger
INPUT_MAX_MV=5500      # the most a 5 V USB charger may supply

# CPU kHz, GPU Hz, RAM MHz. Voltages are the stock T618 table:
#   A55 0.756 V to 1144 MHz, 0.891 V at 1536, 0.991 V at 1820, 1.050 V at 2002
#   A75 0.750 V at 1228 (its floor), 0.870 V at 1536, 1.050 V at 2002
#   GPU 0.70 V at 384, 0.75 V to 614, 0.80 V above
ui_little=1820000;    ui_big=1228800;    ui_gpu=614400000;    ui_ram=512
light_little=1536000; light_big=0;       light_gpu=614400000; light_ram=512
light2_little=2002000; light2_big=0;     light2_gpu=768000000; light2_ram=512
mid_little=1820000;   mid_big=1536000;   mid_gpu=768000000;   mid_ram=1000
heavy_little=2002000; heavy_big=2002000; heavy_gpu=850000000; heavy_ram=9999

sleep_little=1144000; sleep_big=0;       sleep_gpu=384000000; sleep_ram=512

# shellcheck disable=SC1091
[ -r "$H/config" ] && . "$H/config"

# Where the app and the engine leave each other messages: the app's own private folder, which no
# other app can write. After the first install the app needs no root for anything.
DATA=${PP_DATA:-/data/user/0/$APP}
# Present for as long as the app is installed, even at the lock screen, when DATA is still encrypted.
INSTALLED=${PP_INSTALLED:-/data/user_de/0/$APP}
BOOTD=${PP_BOOTD:-/data/adb/service.d}
OLD=${PP_OLD:-/data/adb}

# ---- small helpers (builtins only, so the loop does not fork) ---------------
isnum() { case $1 in ''|*[!0-9]*) return 1 ;; esac; return 0; }
rd()    { _V=; { read -r _V < "$1"; } 2>/dev/null; [ -n "$_V" ]; }
wr()    { { echo "$1" > "$2"; } 2>/dev/null; }
now()   { NOW=0; rd "$R/proc/uptime" && NOW=${_V%%.*}; }   # includes time suspended
log()   { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$H/powerplan.log"; }

trim_log() {
  for _f in "$H/powerplan.log" "$H/sleep.log"; do
    [ -f "$_f" ] && [ "$(wc -l < "$_f")" -gt 600 ] &&
      tail -n 300 "$_f" > "$_f.n" && mv "$_f.n" "$_f"
  done
  return 0
}

find_nodes() {
  GPU=; DDR=; BL=; BATT=; CHG=; VBUS=; ICHG=; _any=
  for _d in "$R"/sys/class/devfreq/*; do
    case ${_d##*/} in
      *gpu*|*mali*) GPU=$_d ;;
      *scene-frequency*) DDR=$_d ;;
    esac
  done
  for _d in "$R"/sys/class/backlight/*; do [ -r "$_d/brightness" ] && { BL=$_d; break; }; done
  for _d in "$R"/sys/class/power_supply/*; do
    [ -z "$BATT" ] && rd "$_d/current_now" && [ "$_V" != 0 ] && BATT=$_d
    [ -z "$_any" ] && [ -r "$_d/current_now" ] && _any=$_d
    # The gauge chip reports the charger's voltage under this name. Elsewhere it is a setting.
    case ${_d##*/} in *fgu*) [ -r "$_d/constant_charge_voltage" ] && VBUS=$_d/constant_charge_voltage ;; esac
    [ -z "$ICHG" ] && [ -r "$_d/constant_charge_current" ] && ICHG=$_d/constant_charge_current
    for _n in charge_counter charge_now; do
      [ -z "$CHG" ] && rd "$_d/$_n" && isnum "$_V" && [ "$_V" -gt 10000 ] && CHG=$_d/$_n
    done
  done
  [ -n "$BATT" ] || BATT=$_any   # a gauge that happened to read zero just now
}

screen_on() {
  if [ -n "$BL" ]; then rd "$BL/brightness"; [ "${_V:-0}" != 0 ]; return; fi
  dumpsys power 2>/dev/null | grep -q 'mWakefulness=Awake'
}

plugged() {
  for _d in "$R"/sys/class/power_supply/*; do
    rd "$_d/type" && [ "$_V" = Battery ] && continue
    rd "$_d/online" && [ "$_V" = 1 ] && return 0
  done
  return 1
}

# Battery draw in mA, sign dropped. Vendor nodes report either uA or mA.
draw_ma() {
  MA=0
  [ -n "$BATT" ] && rd "$BATT/current_now" || return 1
  MA=${_V#-}; isnum "$MA" || { MA=0; return 1; }
  [ "$MA" -ge 10000 ] && MA=$((MA / 1000))
  return 0
}

capacity() { PCT=0; for _d in "$R"/sys/class/power_supply/*; do
  rd "$_d/capacity" && isnum "$_V" && { PCT=$_V; return 0; }; done; return 1; }

# ---- the charger ------------------------------------------------------------
# Nothing in the Rotate measures the current coming in: its charging chip (AW32257) has no meter. So input
# power is worked out from what goes into the battery, plus what the Rotate used before it was plugged in,
# plus what the charging chip loses as heat. The chip holds battery and Rotate together to the current it is
# set to, so that caps the sum: what the Rotate used earlier may be more than it uses now. The voltage coming in is measured, by the battery gauge.
reset_input() { IN_MW=0; IN_MV=0; IN_OVER=0; IN_HIGH=; IN_PEAK=0; }

milli() { # node -> MILLI; the kernel reports millionths, some vendor nodes thousandths
  MILLI=0; rd "$1" && isnum "$_V" || return 1
  MILLI=$_V; [ "$MILLI" -ge 100000 ] && MILLI=$((MILLI / 1000))
  return 0
}

read_input() { # sets IN_MW and IN_MV; only makes sense while plugged in
  IN_MW=0; IN_MV=0
  [ -n "$VBUS" ] && milli "$VBUS" && IN_MV=$MILLI
  _cap=0; [ -n "$ICHG" ] && milli "$ICHG" && _cap=$MILLI
  draw_ma && milli "$BATT/voltage_now" || return 1
  rd "$BATT/current_now"; _s=+; case $_V in -*) _s=- ;; esac
  [ "$_s" = "$DRAIN" ] && MA=$((-MA))                     # the battery is still being used up
  _ma=$((MA + LOAD))
  if [ "$_cap" -gt 0 ] && [ "$_ma" -gt "$_cap" ]; then _ma=$_cap; [ "$MA" -gt "$_cap" ] && _ma=$MA; fi   # measured beats set
  [ "$_ma" -gt 0 ] && [ "$_ma" -lt 20000 ] && [ "$MILLI" -lt 6000 ] || return 1
  IN_MW=$((_ma * MILLI / 900))                            # about 90% of what comes in gets through
}

watch_input() { # on every pass; unplugged it only looks now and then
  if [ "$in_plugged" = 0 ]; then in_tick=$((in_tick + 1)); [ $((in_tick % 4)) = 1 ] || return 0; fi
  if ! plugged; then
    [ "$in_plugged" = 1 ] && { in_plugged=0; reset_input; return 0; }   # the gauge may lag behind the plug
    if draw_ma && [ "$MA" -gt 0 ]; then
      rd "$BATT/current_now"; DRAIN=+; case $_V in -*) DRAIN=- ;; esac
      if [ "$LOAD" = 0 ]; then LOAD=$MA; else LOAD=$(((LOAD * 3 + MA) / 4)); fi
    fi
    return 0
  fi
  in_plugged=1; read_input
  _hi=
  [ "$IN_MW" -gt "$INPUT_MAX_MW" ] && _hi=power
  [ "$IN_MV" -gt "$INPUT_MAX_MV" ] && _hi=voltage
  # Three in a row, so that a spike does not raise an alarm.
  if [ -n "$_hi" ]; then IN_OVER=$((IN_OVER + 1)); else IN_OVER=0; fi
  [ -n "$IN_HIGH" ] && [ "$IN_HIGH" = power ] && [ "$IN_MW" -gt "$IN_PEAK" ] && IN_PEAK=$IN_MW
  [ "$IN_OVER" -ge 3 ] && [ -z "$IN_HIGH" ] || return 0
  # Said once per plug-in, and kept until the charger is unplugged.
  IN_HIGH=$_hi
  if [ "$_hi" = voltage ]; then IN_PEAK=$IN_MV; log "charger: $IN_MV mV, above $INPUT_MAX_MV"
  else IN_PEAK=$IN_MW; log "charger: about $IN_MW mW, above $INPUT_MAX_MW"; fi
  tell_app CHARGER_HIGH --es kind "$IN_HIGH" --ei peak "$IN_PEAK"
}

# ---- applying a profile -----------------------------------------------------
set_policy() { # dir max_khz
  [ -d "$1" ] || return 0
  [ -e "$1/scaling_fix_freq" ] && wr 0 "$1/scaling_fix_freq"
  rd "$1/scaling_governor"; [ "$_V" = schedutil ] || wr schedutil "$1/scaling_governor"
  rd "$1/cpuinfo_min_freq" && wr "$_V" "$1/scaling_min_freq"
  wr "$2" "$1/scaling_max_freq"
}

big_cores() { # 0|1
  for _c in 6 7; do
    rd "$CPU/cpu$_c/online" && [ "$_V" != "$1" ] && wr "$1" "$CPU/cpu$_c/online"
  done
}

save_cpusets() {
  : > "$H/run/cpusets"
  for _g in top-app foreground background system-background restricted; do
    rd "$R/dev/cpuset/$_g/cpus" && echo "$_g $_V" >> "$H/run/cpusets"
  done
}

# The kernel restores these itself; this covers one that does not.
check_cpusets() {
  [ -r "$H/run/cpusets" ] || return 0
  while read -r _g _c; do
    rd "$R/dev/cpuset/$_g/cpus" && [ "$_V" != "$_c" ] && wr "$_c" "$R/dev/cpuset/$_g/cpus"
  done < "$H/run/cpusets"
}

# RAM: the vendor governor (sprd-governor) already scales, so leave it alone. Under
# "userspace" the clock is forced to one value, and the vendor driver cannot be switched
# back without a reboot, so choose the forced value per profile instead.
set_ram() { # lowest acceptable MHz
  [ -n "$DDR" ] && rd "$DDR/governor" && [ "$_V" = userspace ] || return 0
  _t=
  rd "$DDR/sprd-governor/ddrinfo_freq_table" && _t=$_V
  [ -z "$_t" ] && rd "$DDR/available_frequencies" && _t=$_V
  _pick=; _top=0
  for _f in $_t; do
    isnum "$_f" || continue
    [ "$_f" -gt "$_top" ] && _top=$_f
    [ "$_f" -ge "$1" ] && { [ -z "$_pick" ] || [ "$_f" -lt "$_pick" ]; } && _pick=$_f
  done
  [ -z "$_pick" ] && _pick=$_top
  [ "$_pick" -gt 0 ] || return 0
  rd "$DDR/userspace/set_freq"; [ "$_V" = "$_pick" ] || wr "$_pick" "$DDR/userspace/set_freq"
}

set_gpu() { # max_hz
  [ -n "$GPU" ] || return 0
  rd "$GPU/governor"; [ "$_V" = simple_ondemand ] || wr simple_ondemand "$GPU/governor"
  _lo=
  if rd "$GPU/available_frequencies"; then
    for _f in $_V; do
      isnum "$_f" && { [ -z "$_lo" ] || [ "$_f" -lt "$_lo" ]; } && _lo=$_f
    done
  fi
  wr "${_lo:-384000000}" "$GPU/min_freq"
  wr "$1" "$GPU/max_freq"
}

limits() { # profile -> L_MAX B_MAX G_MAX D_MIN
  case $1 in
    sleep) L_MAX=$sleep_little B_MAX=$sleep_big G_MAX=$sleep_gpu D_MIN=$sleep_ram ;;
    ui)    L_MAX=$ui_little    B_MAX=$ui_big    G_MAX=$ui_gpu    D_MIN=$ui_ram ;;
    light) L_MAX=$light_little B_MAX=$light_big G_MAX=$light_gpu D_MIN=$light_ram ;;
    light2) L_MAX=$light2_little B_MAX=$light2_big G_MAX=$light2_gpu D_MIN=$light2_ram ;;
    mid)   L_MAX=$mid_little   B_MAX=$mid_big   G_MAX=$mid_gpu   D_MIN=$mid_ram ;;
    *)     L_MAX=$heavy_little B_MAX=$heavy_big G_MAX=$heavy_gpu D_MIN=$heavy_ram ;;
  esac
  [ "$BIG_CORES_OFF" = 0 ] && [ "$B_MAX" = 0 ] && B_MAX=1228800
  return 0
}

apply() { # profile
  limits "$1"
  if [ "$B_MAX" != 0 ]; then
    big_cores 1; check_cpusets; set_policy "$P6" "$B_MAX"
  fi
  set_policy "$P0" "$L_MAX"
  # Drop the big cluster to its lowest voltage before switching it off.
  if [ "$B_MAX" = 0 ]; then
    rd "$CPU/cpu6/online" && [ "$_V" = 1 ] && set_policy "$P6" 1228800
    big_cores 0
  fi
  set_gpu "$G_MAX"; set_ram "$D_MIN"
}

snapshot() { # what GammaOS had set, so "off" can put it back
  : > "$H/run/orig"
  for _f in "$P0/scaling_governor" "$P0/scaling_min_freq" "$P0/scaling_max_freq" \
            "$P6/scaling_governor" "$P6/scaling_min_freq" "$P6/scaling_max_freq" \
            "$GPU/governor" "$GPU/min_freq" "$GPU/max_freq" "$DDR/userspace/set_freq"; do
    rd "$_f" && echo "$_f $_V" >> "$H/run/orig"
  done
}

restore() {
  big_cores 1; check_cpusets
  [ -r "$H/run/orig" ] || return 0
  # Two passes: a new minimum is refused while it is above the old maximum.
  for _pass in 1 2; do
    while read -r _f _v; do rd "$_f" && [ "$_V" != "$_v" ] && wr "$_v" "$_f"; done < "$H/run/orig"
  done
}

# ---- working out what is running --------------------------------------------
top_pids() { PIDS=; { while read -r _l; do PIDS="$PIDS $_l"; done \
  < "$R/dev/cpuset/top-app/cgroup.procs"; } 2>/dev/null; }

foreground() {
  FG=$(dumpsys activity activities 2>/dev/null |
    grep -m1 -E 'topResumedActivity=|mResumedActivity[:=]|ResumedActivity:' |
    sed -n 's/.* \([A-Za-z0-9_.]*\)\/.*/\1/p')
}

app_pid() { FGPID=$(pidof "$FG" 2>/dev/null); FGPID=${FGPID%% *}; }

ra_core() {
  app_pid; _pid=$FGPID; CORE=
  [ -n "$_pid" ] && CORE=$(grep -m1 -o '[A-Za-z0-9_+-]*_libretro' "$R/proc/$_pid/maps" 2>/dev/null)
  CORE=${CORE%_libretro}
}

lookup() { # key -> PROFILE; your rules are read before the built-in ones
  PROFILE=
  for _file in "$H/profiles" "$H/learned" "$MODDIR/profiles.default"; do
    [ -r "$_file" ] || continue
    while read -r _pat _prof _; do
      case $_pat in ''|'#'*) continue ;; esac
      # shellcheck disable=SC2254
      case $1 in $_pat) PROFILE=$_prof; return 0 ;; esac
    done < "$_file"
  done
  return 1
}

classify() { # sets KEY, PROFILE and GAME; "same" skips the app lookup and only re-reads the RetroArch core
  [ "$1" = same ] || foreground
  GAME=1
  case $FG in
    '') KEY=unknown; PROFILE=ui; GAME=0; return ;;
    com.retroarch*)
      ra_core
      if [ -z "$CORE" ]; then KEY="$FG (no core loaded)"; PROFILE=mid; GAME=0; return; fi
      KEY=core:$CORE; lookup "$KEY" || PROFILE=mid ;;
    "$HOMEAPP") KEY=pkg:$FG; lookup "$KEY" || PROFILE=ui; GAME=0 ;;
    *) app_pid; KEY=pkg:$FG; lookup "$KEY" || { PROFILE=heavy; GAME=0; } ;;   # unknown app: full range, nothing pinned
  esac
  [ "$PROFILE" = ui ] && GAME=0     # launchers have rules too, but are not games
  return 0
}

# Wi-Fi off while a known emulator is on screen, and always the background scanning that Android
# otherwise keeps up with Wi-Fi off. The markers are outside run/ because Android remembers both
# across a reboot. Turning either back on by hand mid-game is respected.
wifi_game_off() {
  [ "$GAME" = 1 ] || return 0
  _cut=
  # Scanning first, or Android would go into its scan-only mode in between.
  if [ ! -e "$H/scan_game" ] && setting_on wifi_scan_always_enabled; then
    : > "$H/scan_game"; settings put global wifi_scan_always_enabled 0 >/dev/null 2>&1; _cut="Wi-Fi scanning"
  fi
  if [ "$WIFI_OFF_IN_GAMES" = 1 ] && [ ! -e "$H/wifi_game" ] && setting_on wifi_on && ! plugged; then
    : > "$H/wifi_game"; svc wifi disable >/dev/null 2>&1; _cut="Wi-Fi${_cut:+ and scanning}"
  fi
  [ -n "$_cut" ] && log "$KEY: $_cut off while playing"
  return 0
}
wifi_game_on() {
  _back=
  [ -e "$H/wifi_game" ] && { svc wifi enable >/dev/null 2>&1; rm -f "${H:?}/wifi_game"; _back=Wi-Fi; }
  if [ -e "$H/scan_game" ]; then
    settings put global wifi_scan_always_enabled 1 >/dev/null 2>&1; rm -f "${H:?}/scan_game"
    _back="Wi-Fi${_back:+ and} scanning"
  fi
  [ -n "$_back" ] && log "$_back back on"
  return 0
}

home_app() {
  HOMEAPP=$(cmd package resolve-activity --brief -a android.intent.action.MAIN \
    -c android.intent.category.HOME 2>/dev/null | tail -n 1)
  HOMEAPP=${HOMEAPP%%/*}; [ -n "$HOMEAPP" ] || HOMEAPP=none
}

# ---- stepping up when a game is held back -----------------------------------
residency() { # policy dir, cap -> TOT CAP (10 ms units)
  TOT=0; CAP=0
  { while read -r _f _t; do
      isnum "$_f" && isnum "$_t" || continue
      TOT=$((TOT + _t)); [ "$_f" -ge "$2" ] && CAP=$((CAP + _t))
    done < "$1/stats/time_in_state"; } 2>/dev/null
}

centis() { CS=0; rd "$R/proc/uptime" || return 0; _i=${_V%% *}; _d=${_i#*.}; _i=${_i%%.*}; CS=$((_i * 100 + 1$_d - 100)); }

threads() { # -> THR " tid=ticks tid=ticks ", CPU time of each thread in 10 ms ticks
  THR=" "
  [ -n "$FGPID" ] || return 0
  for _f in "$R/proc/$FGPID"/task/*/stat; do
    rd "$_f" || continue
    _tid=${_V%% *}
    # shellcheck disable=SC2086
    set -- ${_V##*) }
    isnum "${12}" && isnum "${13}" && THR="$THR$_tid=$((${12} + ${13})) "
  done
}

busy_start() { threads; THR0=$THR; centis; CS0=$CS; }
# BUSY: share of the time the hardest-working thread was running. Near 100 means the game is
# short of CPU; a clock sitting at its limit alone only means the thread is over about 77%.
busy_end() {
  BUSY=-1; threads; centis; _el=$((CS - CS0))
  [ "$_el" -gt 50 ] || return 0
  for _x in $THR; do
    case $THR0 in *" ${_x%%=*}="*) ;; *) continue ;; esac
    _o=${THR0#*" ${_x%%=*}="}; _o=${_o%% *}
    _p=$(((${_x#*=} - _o) * 100 / _el)); [ "$_p" -gt "$BUSY" ] && BUSY=$_p
  done
  [ "$BUSY" -gt 100 ] && BUSY=100
  return 0
}

reset_watch() { cool=0; hot=0; gpuhot=0; ltot=0; lcap=0; SHARE=0; }

watch_load() { # sets BUMP_NOW=1 when the active limit has been hit for about 15 s
  BUMP_NOW=0; SHARE=0
  case $ACTIVE in light|light2) residency "$P0" "$L_MAX" ;; mid) residency "$P6" "$B_MAX" ;; *) return ;; esac
  _dt=$((TOT - ltot)); _dc=$((CAP - lcap))
  if [ "$ltot" -gt 0 ] && [ "$_dt" -gt 0 ]; then
    SHARE=$((_dc * 100 / _dt))
    if [ "$SHARE" -ge 80 ]; then hot=$((hot + 1)); else hot=0; fi
  fi
  ltot=$TOT; lcap=$CAP
  if [ -n "$GPU" ] && rd "$GPU/cur_freq" && isnum "$_V" && [ "$_V" -ge "$G_MAX" ]; then
    gpuhot=$((gpuhot + 1)); else gpuhot=0; fi
  [ "$cool" -gt 0 ] && { cool=$((cool - 1)); hot=0; }
  if [ "$hot" -ge 5 ]; then
    busy_start; sleep 2; busy_end
    if [ "$BUSY" -ge 0 ] && [ "$BUSY" -lt 90 ]; then
      hot=0; cool=20
      [ "$kept" = "$KEY$ACTIVE" ] || log "$KEY: clock at its limit but keeping up (busiest thread ${BUSY}%), staying in $ACTIVE"
      kept=$KEY$ACTIVE
    elif [ "$BUSY" -lt 0 ]; then BUMP_NOW=1; WHY="clock at its limit"
    else BUMP_NOW=1; WHY="short of CPU (busiest thread ${BUSY}%)"; fi
  fi
  if [ "$gpuhot" -ge 10 ]; then BUMP_NOW=1; WHY="GPU at its limit"; fi
}

# Fast small cores before big ones: a small core at 2.0 GHz still does the same work on
# less energy than a big core at its slowest step.
step_up() { case $1 in light) NEXT=light2 ;; light2) NEXT=mid ;; *) NEXT=heavy ;; esac; }

# ---- sleep ------------------------------------------------------------------
charge() { # -> UAH, or -1 when the gauge has no counter
  UAH=-1; [ -n "$CHG" ] && rd "$CHG" && isnum "$_V" && UAH=$_V; return 0
}

audio_running() {
  for _f in "$R"/proc/asound/card*/pcm*p/sub*/status; do
    rd "$_f" && [ "$_V" = "state: RUNNING" ] && return 0
  done
  return 1
}

rx_packets() { RX=0; rd "$R/sys/class/net/wlan0/statistics/rx_packets" && isnum "$_V" && RX=$_V; }

wake_sources() { # file
  : > "$1"
  for _d in "$R"/sys/class/wakeup/*; do
    rd "$_d/total_time_ms" && [ "$_V" != 0 ] || continue
    _t=$_V; rd "$_d/name" && echo "$_t $_V" >> "$1"
  done
}

blockers() { # before after -> TOP: the three longest-held wakeup sources in between
  TOP=$(while read -r _t _n; do
      _b=0; while read -r _bt _bn; do [ "$_bn" = "$_n" ] && { _b=$_bt; break; }; done < "$1"
      _x=$(((_t - _b) / 1000)); [ "$_x" -gt 0 ] && echo "$_x $_n"
    done < "$2" | sort -rn | head -n 3 | while read -r _x _n; do printf '%s %ss, ' "$_n" "$_x"; done)
  TOP=${TOP%, }
}

setting_on() { case $(settings get global "$1" 2>/dev/null) in 1|2) return 0 ;; esac; return 1; }

# Marker files say what was changed. They live outside run/ because Android remembers these
# settings across a reboot; only what was on before is switched back on.
wake_restore() {
  [ -e "$H/run/doze" ] && { cmd deviceidle unforce >/dev/null 2>&1; rm -f "${H:?}/run/doze"; }
  _back=
  [ -e "$H/wifi_off" ] && { svc wifi enable >/dev/null 2>&1; rm -f "${H:?}/wifi_off"; _back=", Wi-Fi"; }
  [ -e "$H/bt_off" ] && { svc bluetooth enable >/dev/null 2>&1; rm -f "${H:?}/bt_off"; _back="$_back, Bluetooth"; }
  _scan=
  for _k in wifi_scan_always_enabled ble_scan_always_enabled; do
    [ -e "$H/$_k" ] && { settings put global $_k 1 >/dev/null 2>&1; rm -f "${H:?}/${_k:?}"; _scan=", scanning"; }
  done
  _back=$_back$_scan; [ -n "$_back" ] && log "sleep: on: ${_back#, }"
  return 0
}

force_doze() {
  # Some ROMs ship with Doze disabled, and then force-idle is refused. Enabling it lasts until reboot.
  if [ "$(cmd deviceidle enabled deep 2>/dev/null)" = 0 ]; then
    cmd deviceidle enable all >/dev/null 2>&1; log "sleep: Android's Doze was disabled in this ROM, enabled it"
  fi
  : > "$H/run/doze"
  _e=$(cmd deviceidle force-idle deep 2>&1)
  case $_e in *Unable*) [ "$_e" = "$_lastdoze" ] || log "sleep: $_e"; _lastdoze=$_e ;; esac
}

quiet_down() {
  MODE=auto; rd "$H/mode" && MODE=$_V
  [ "$MODE" = off ] && return 0   # off means off, in sleep too
  _cut=; _scan=
  if [ "$WIFI_OFF_IN_SLEEP" = 1 ] && setting_on wifi_on; then : > "$H/wifi_off"; svc wifi disable >/dev/null 2>&1; _cut=", Wi-Fi"; fi
  if [ "$BT_OFF_IN_SLEEP" = 1 ] && setting_on bluetooth_on; then : > "$H/bt_off"; svc bluetooth disable >/dev/null 2>&1; _cut="$_cut, Bluetooth"; fi
  if [ "$SCAN_OFF_IN_SLEEP" = 1 ]; then
    for _k in wifi_scan_always_enabled ble_scan_always_enabled; do
      setting_on $_k && { : > "$H/$_k"; settings put global $_k 0 >/dev/null 2>&1; _scan=", scanning"; }
    done
  fi
  _cut=$_cut$_scan; [ -n "$_cut" ] && log "sleep: off: ${_cut#, }"
  [ "$FORCE_DOZE" = 1 ] && force_doze
  if [ "$LOW_CLOCKS_IN_SLEEP" = 1 ] && [ "$MODE" != off ] && [ "$yield" = 0 ] && [ "$snapped" = 1 ]; then
    apply sleep; : > "$H/run/retake"
  fi
  return 0
}

woke_by() { # tally of what ended each suspension
  WOKE=
  [ -s "$H/run/wakes" ] || return 0
  WOKE=$(sort "$H/run/wakes" | uniq -c | sort -rn | head -n 3 | while read -r _c _n; do printf '%sx %s, ' "$_c" "$_n"; done)
  WOKE=${WOKE%, }
}

sleep_cycle() {
  now; s_at=$NOW; charge; s_uah=$UAH; capacity; s_pct=$PCT; rx_packets; s_rx=$RX
  wake_sources "$H/run/ws0"; : > "$H/run/wakes"
  quiet=0; awake=0; was_plugged=0; held=; first=; naps=0; prev=$NOW
  while ! screen_on; do
    plugged && { was_plugged=1; watch_input; }
    if [ "$quiet" = 0 ] && [ "$awake" -ge "$SLEEP_GRACE" ]; then
      rx_packets
      if plugged; then held=charging
      elif audio_running; then held=audio
      elif [ $((RX - s_rx)) -gt 400 ]; then held=download; s_rx=$RX
      else quiet_down; quiet=1; held=; fi
      # Busy: look again after another grace period.
      [ "$quiet" = 0 ] && awake=0
    fi
    # Once settled, look twice as often so waking up feels immediate.
    if [ "$quiet" = 1 ]; then sleep 1; else sleep 2; fi
    awake=$((awake + 2)); now; _dt=$((NOW - prev)); prev=$NOW
    # A long gap means the device was suspended in between.
    if [ "$_dt" -ge 10 ]; then naps=$((naps + 1)); [ -z "$first" ] && first=$total_awake; _dt=2
      rd "$R/sys/kernel/wakeup_reasons/last_resume_reason" && echo "$_V" | cut -c1-40 >> "$H/run/wakes"
    fi
    total_awake=$((total_awake + _dt))
  done
  wake_restore
  now; secs=$((NOW - s_at)); charge; capacity
  if [ "$secs" -ge 600 ] && [ "$was_plugged" = 0 ]; then
    wake_sources "$H/run/ws1"; blockers "$H/run/ws0" "$H/run/ws1"; woke_by
    if [ "$s_uah" -ge 0 ] && [ "$UAH" -ge 0 ] && [ "$s_uah" -ge "$UAH" ]; then
      used=$(((s_uah - UAH) / 1000)); ma10=$(((s_uah - UAH) * 36 / secs)); src=gauge
    else
      used=$(((s_pct - PCT) * BATTERY_MAH / 100)); ma10=$((used * 36000 / secs)); src=percent
    fi
    asleep=$((100 - total_awake * 100 / secs)); [ "$asleep" -lt 0 ] && asleep=0
    if [ "$src" = percent ] && [ $((s_pct - PCT)) -lt 2 ]; then
      if [ "$secs" -ge 14400 ]; then verdict="good, under 2% used"; else verdict="too short to judge"; fi
    elif [ "$ma10" -le 80 ]; then verdict=good
    elif [ "$ma10" -lt 200 ] && [ "$secs" -lt 3600 ]; then verdict="fine for a short sleep, check a longer one"
    elif [ "$ma10" -lt 200 ]; then verdict="higher than it should be"
    elif [ "$asleep" -lt 80 ]; then verdict="kept awake by software"
    else verdict="NOT reaching deep sleep"; fi
    echo "$(date '+%m-%d %H:%M') | $((secs / 3600))h$((secs % 3600 / 60))m | ${used} mAh ($src) | $((ma10 / 10)).$((ma10 % 10)) mA | suspended ${asleep}% | awake ${total_awake}s, first slept after ${first:-?}s, woke ${naps}x${WOKE:+ ($WOKE)} | $verdict${held:+ | held: $held}${TOP:+ | $TOP}" >> "$H/sleep.log"
  fi
  total_awake=0
}

# ---- daemon -----------------------------------------------------------------
# The command line is checked too: after a reboot the old pid can belong to anything.
running() { rd "$H/run/pid" && grep -q powerplan "/proc/$_V/cmdline" 2>/dev/null; }

take() { # profile
  apply "$1"; ACTIVE=$1; reset_watch
  echo "$ACTIVE $KEY" > "$H/run/active"
  log "$KEY -> $ACTIVE (A55 $((L_MAX / 1000)), A75 $((B_MAX / 1000)), GPU $((G_MAX / 1000000)) MHz)"
}

quit() { wifi_game_on; [ -n "$TESTPID" ] && kill "$TESTPID" 2>/dev/null; rm -f "${H:?}/run/paused" "${H:?}/run/compare" "${H:?}/run/arm"; wake_restore; restore; echo 0 > "$H/strikes"; rm -f "${H:?}/run/pid" "${H:?}/run/active"; log stopped; exit 0; }

daemon() {
  mkdir -p "$H/run"; TESTPID=
  running && { echo "already running (pid $_V)"; exit 0; }
  # Three starts in a row that never reached two minutes: stay out of the way.
  strikes=0; rd "$H/strikes" && isnum "$_V" && strikes=$_V
  if [ "$strikes" -ge 3 ]; then log "disabled after 3 short boots; waiting for a reset from the app"; exit 0; fi
  echo $((strikes + 1)) > "$H/strikes"; sync
  echo $$ > "$H/run/pid"; rm -f "${H:?}/run/paused"
  if [ -z "$R" ]; then
    wr -900 /proc/$$/oom_score_adj; wr $$ /dev/cpuset/system-background/cgroup.procs
    # Leave the cgroup of whatever started us, so Android does not end us along with it.
    for _c in /acct/cgroup.procs /sys/fs/cgroup/cgroup.procs; do [ -e "$_c" ] && wr $$ "$_c"; done
  fi
  trap quit TERM INT

  find_nodes; wake_restore; wifi_game_on; save_cpusets; home_app; trim_log; snapped=0
  log "start $VERSION gpu=${GPU##*/} ram=${DDR##*/} gauge=${BATT##*/} home=$HOMEAPP"
  now; began=$NOW; ACTIVE=; LASTKEY=; LASTPIDS=x; tick=0; kept=; yield=0; total_awake=0; MODE=auto; _lastdoze=
  up=0; bump_until=0; hold=180; ingame=0; outgame=0; was_off=; reset_watch
  LOAD=0; DRAIN=-; in_tick=0; in_plugged=0; reset_input

  while :; do
    now
    [ "$strikes" != -1 ] && [ $((NOW - began)) -ge 120 ] && { echo 0 > "$H/strikes"; strikes=-1; }
    if ! screen_on; then sleep_cycle; LASTPIDS=x; reset_watch; continue; fi
    watch_input     # before the off switch: a charger that is too strong matters either way
    if [ "$snapped" = 0 ]; then
      # GammaOS lowers its clocks while the screen is off, so record them only once it is on and
      # settled. The launcher is also not known until the first unlock.
      sleep "${SNAP_WAIT:-5}"; screen_on || continue
      snapshot; home_app; snapped=1
    fi
    if [ -e "$H/run/arm" ]; then
      rm -f "${H:?}/run/arm" "${H:?}/run/cancel"; ( compare_run ) 2>> "$H/powerplan.log" & TESTPID=$!
    fi
    if [ -e "$H/run/paused" ] && ! kill -0 "${TESTPID:-0}" 2>/dev/null; then
      rm -f "${H:?}/run/paused" "${H:?}/run/compare"; : > "$H/run/retake"; log "test: ended unexpectedly"
    fi
    if [ -e "$H/run/retake" ] && [ ! -e "$H/run/paused" ]; then rm -f "${H:?}/run/retake"; ACTIVE=; LASTPIDS=x; LASTKEY=; fi
    if [ -e "$H/run/paused" ]; then
      # A battery test holds the clocks. Still answer, or the tile and the app take silence for "Not running".
      ACTIVE=; LASTPIDS=x; LASTKEY=; MAILED=0; read_mail; [ "$MAILED" = 1 ] && write_status
      sleep "$INTERVAL"; continue
    fi
    MODE=auto; rd "$H/mode" && MODE=$_V
    if [ "$MODE" = off ]; then
      [ -n "$ACTIVE" ] && { restore; ACTIVE=; echo "off" > "$H/run/active"; log "off: clocks handed back"; }
      # Saving is off, but the app still gets answers.
      wifi_game_on; LASTKEY=; was_off=1
      MAILED=0; read_mail; top_pids; [ "$PIDS" = "$LASTPIDS" ] || { foreground; LASTPIDS=$PIDS; }
      if [ "$MAILED" = 1 ] || [ "$FG" = "$APP" ]; then write_status; fi
      sleep "$INTERVAL"; continue
    fi
    [ -n "$was_off" ] && { was_off=; log "on: setting clocks again"; }
    [ -z "$ACTIVE" ] && LASTPIDS=x

    tick=$((tick + 1)); top_pids
    if [ -e "$H/run/reload" ]; then
      # shellcheck disable=SC1091
      rm -f "${H:?}/run/reload"; . "$H/config"; log "settings changed"
    fi
    if [ $((tick % 20)) = 0 ] && [ ! -d "$INSTALLED" ]; then
      restore; wake_restore; wifi_game_on; remove_files; exit 0     # the app was uninstalled
    fi
    # Messages from the app, and fresh numbers for as long as its screen is open.
    MAILED=0; read_mail
    if [ "$MAILED" = 1 ] || [ "$FG" = "$APP" ]; then write_status; fi
    if [ "$PIDS" != "$LASTPIDS" ] || [ $((tick % 5)) = 0 ]; then
      # Every fifth pass also catches a core change inside RetroArch.
      if [ "$PIDS" != "$LASTPIDS" ]; then classify; LASTPIDS=$PIDS
      else case $FG in com.retroarch*) classify same ;; esac; fi
      if [ "$KEY" != "$LASTKEY" ]; then
        LASTKEY=$KEY; yield=0; up=0; hold=180; want=$PROFILE
        [ "$MODE" != auto ] && want=$MODE
        take "$want"
      fi
    fi
    if [ "$MODE" != auto ] && [ "$ACTIVE" != "$MODE" ]; then up=0; take "$MODE"; fi
    if [ "$MODE" = auto ] && [ "$up" = 0 ] && [ "$ACTIVE" != "$PROFILE" ]; then take "$PROFILE"; fi

    # Short waits both ways, so a quick look at the launcher does not cycle the radio.
    if [ "$GAME" = 1 ]; then ingame=$((ingame + 1)); outgame=0; [ $((ingame % 20)) = 7 ] && wifi_game_off   # again now and then, for when it was charging before
    else outgame=$((outgame + 1)); ingame=0; [ "$outgame" = 4 ] && wifi_game_on; fi

    if [ "$yield" = 0 ] && [ $((tick % 3)) = 0 ]; then
      rd "$P0/scaling_governor"
      if [ "$_V" != schedutil ]; then
        # A GammaOS performance tile was used mid-game: that is the player's call.
        yield=1; _g=$_V; big_cores 1
        log "$KEY: clocks changed by GammaOS ($_g), leaving them alone until the next game"
      elif rd "$P0/scaling_max_freq" && [ "$_V" -gt "$L_MAX" ]; then
        apply "$ACTIVE"   # a lower value is thermal control and stays
      elif [ "$B_MAX" = 0 ] && rd "$CPU/cpu6/online" && [ "$_V" = 1 ]; then apply "$ACTIVE"; fi
    fi

    if [ "$yield" = 0 ] && [ "$AUTO_BUMP" = 1 ] && [ "$MODE" = auto ]; then
      watch_load
      if [ "$BUMP_NOW" = 1 ]; then
        step_up "$ACTIVE"; log "$KEY: $WHY, stepping up"
        up=1; now; bump_until=$((NOW + hold)); [ "$hold" -lt 1440 ] && hold=$((hold * 2)); take "$NEXT"
      elif [ "$up" = 1 ] && [ "$NOW" -ge "$bump_until" ]; then
        up=0; log "$KEY: trying the lower profile again"; take "$PROFILE"
      fi
    fi
    sleep "$INTERVAL"
  done
}

# ---- compare: measure profiles on this device -------------------------------
measure() { # seconds -> adds to SUM, N
  _s=0
  while [ "$_s" -lt "$1" ]; do
    draw_ma && [ "$MA" -gt 0 ] && { SUM=$((SUM + MA)); N=$((N + 1)); }
    sleep 1; _s=$((_s + 1))
  done
}

# Frames the game really put on screen, from SurfaceFlinger's own statistics.
frames_start() { FPS10=0; dumpsys SurfaceFlinger --timestats -clear -enable >/dev/null 2>&1; centis; FCS=$CS; }
frames_end() {
  FPS10=0; centis; _el=$((CS - FCS)); [ "$_el" -gt 50 ] || return 0
  _fr=$(dumpsys SurfaceFlinger --timestats -dump 2>/dev/null | grep -E '^ *(layerName|totalFrames) = ' |
    { _on=; _max=0
      while read -r _k _ _v; do
        case $_k in
          layerName) case $_v in *"$FG"*) _on=1 ;; *) _on= ;; esac ;;
          totalFrames) [ -n "$_on" ] && isnum "$_v" && [ "$_v" -gt "$_max" ] && _max=$_v ;;
        esac
      done; echo "$_max"; })
  dumpsys SurfaceFlinger --timestats -disable >/dev/null 2>&1
  isnum "$_fr" && FPS10=$((_fr * 1000 / _el))
  return 0
}

stage() { echo "$*" > "$H/run/compare"; [ "$*" = "$_stage" ] || log "test: $*"; _stage=$*; }

# A game is on screen. RetroArch counts after 20 s even if its core cannot be identified.
game_ready() {
  classify
  case $KEY in
    com.retroarch*) _ra=$((_ra + 5)); [ "$_ra" -ge "${PP_NOCORE:-20}" ] ;;
    *) _ra=0; [ "$PROFILE" != ui ] ;;
  esac
}

compare_run() {
  mkdir -p "$H/run"; find_nodes; home_app; _stage=; _ra=0; res=$H/compare.txt
  running || snapshot
  [ -s "$H/run/cpusets" ] || save_cpusets
  settle=${PP_SETTLE:-6}; seg=${PP_SEG:-20}
  if [ -z "$BATT" ]; then log "test: no battery current reading on this build"; return 1; fi
  _w=0
  while :; do
    if [ -e "$H/run/cancel" ]; then rm -f "${H:?}/run/cancel" "${H:?}/run/compare"; log "test: cancelled"; return 0; fi
    if [ "$_w" -ge 1800 ]; then rm -f "${H:?}/run/compare"; log "test: gave up, no game within 30 minutes"; return 1; fi
    if plugged; then stage "waiting: charger is connected"
    elif ! screen_on; then stage "waiting: screen is off"
    elif game_ready; then break
    else stage "waiting for a game (on screen: $KEY)"; fi
    sleep 5; _w=$((_w + 5))
  done
  wifi_game_off; sleep "$settle"; sleep "$settle"          # let the game get past its loading screen
  classify; game=$KEY; : > "$H/run/paused"; sleep $((INTERVAL + 1)); stage "measuring $game"
  bad=; : > "$H/run/seg"
  # Forward then backward, so a slow drift hits every setting equally.
  for m in heavy light light2 mid mid light2 light heavy; do
    apply "$m"; sleep "$settle"
    SUM=0; N=0; frames_start; busy_start; measure "$seg"; busy_end; frames_end
    if ! screen_on; then
      apply ui; : > "$H/run/retake"      # do not leave test clocks behind
      rm -f "${H:?}/run/paused" "${H:?}/run/compare"; log "test: stopped, the screen went off"
      running || restore
      return 1
    fi
    plugged && bad="the charger was connected"
    [ "$N" -gt 0 ] && echo "$m $((SUM / N)) $BUSY $FPS10" >> "$H/run/seg"
  done
  classify; [ "$KEY" = "$game" ] || bad="you left the game ($KEY)"
  : > "$H/run/retake"
  rm -f "${H:?}/run/paused" "${H:?}/run/compare"
  running || restore
  best=; best_ma=0; topfps=0
  # Judge each setting by the lower of its two frame rates, so one bad reading cannot win.
  for m in heavy mid light2 light; do
    low=9999
    while read -r _m _a _b _f; do [ "$_m" = "$m" ] && [ "$_f" -lt "$low" ] && low=$_f; done < "$H/run/seg"
    [ "$low" -lt 9999 ] && [ "$low" -gt "$topfps" ] && topfps=$low
  done
  {
    echo "$(date '+%Y-%m-%d %H:%M')  $game"
    [ -n "$BL" ] && rd "$BL/brightness" && echo "backlight $_V"
    if setting_on wifi_on; then echo "wifi on"; else echo "wifi off"; fi
    for m in heavy mid light2 light; do
      _n=0; ta=0; tb=0; tf=0; low=9999
      while read -r _m _a _b _f; do
        [ "$_m" = "$m" ] || continue
        _n=$((_n + 1)); ta=$((ta + _a)); [ "$_b" -gt "$tb" ] && tb=$_b
        [ "$_f" -lt "$low" ] && low=$_f
      done < "$H/run/seg"
      [ "$_n" -gt 0 ] || continue
      ta=$((ta / _n)); [ "$ta" -gt 0 ] || continue
      tf=$low; _h=$((BATTERY_MAH * 10 / ta)); ok=
      # Smooth: within 1 fps of the best setting, and no thread out of time.
      if [ "$topfps" -gt 0 ]; then [ "$low" -ge $((topfps - 10)) ] && ok=1
      elif [ "$tb" -gt 0 ] && [ "$tb" -lt 90 ]; then ok=1; fi
      [ -n "$ok" ] && { [ -z "$best" ] || [ "$ta" -lt "$best_ma" ]; } && { best=$m; best_ma=$ta; }
      _fps='  ? fps'; [ "$tf" -gt 0 ] && _fps="$((tf / 10)).$((tf % 10)) fps"
      [ "$tb" -gt 0 ] && _bt="${tb}%" || _bt='?'
      printf '%-7s %4s mA  %2s.%s h  %s  busy %s\n' "$m" "$ta" $((_h / 10)) $((_h % 10)) "$_fps" "$_bt"
    done
    if [ -n "$bad" ]; then echo "WARNING: $bad during the test. Run it again."
    elif [ -n "$best" ]; then
      echo "Best for this game: $best"
      case $game in core:*|pkg:*)
        { [ -f "$H/learned" ] && grep -vF "$game " "$H/learned"; echo "$game $best"; } > "$H/learned.n"
        mv "$H/learned.n" "$H/learned"; echo "Saved. ${game#*:} will start in $best from now on." ;;
      esac
    else echo "Could not tell which setting stays smooth, so nothing was changed."; fi
    echo
  } > "$res.new"
  [ -f "$res" ] && head -n 60 "$res" >> "$res.new"
  mv "$res.new" "$res"; rm -f "${H:?}/compare.shown"; log "test: finished"
  # A copy where a file manager can reach it. The app shows the result either way.
  if _e=$( { mkdir -p "$OUT" && cp "$res" "$OUT/compare.txt"; } 2>&1 ); then chown -R media_rw:media_rw "$OUT" 2>/dev/null
  else log "test: could not copy to Download: $_e"; fi
  tell_app TEST_DONE
  return 0
}

# ---- reports ----------------------------------------------------------------
khz() { rd "$1" && echo $((_V / 1000)) || echo '?'; }

doctor() {
  find_nodes; _warn=0; warn() { echo "  !! $*"; _warn=$((_warn + 1)); }
  echo "PowerPlan engine $VERSION"
  _b=$(getprop ro.gammaos.version 2>/dev/null); echo "build: ${_b:-$(getprop ro.build.display.id 2>/dev/null)}"
  echo; echo "CLOCKS"
  for _p in "$P0" "$P6"; do
    _n=A55; [ "$_p" = "$P6" ] && _n=A75
    if [ ! -d "$_p" ] || ! rd "$_p/scaling_governor"; then
      rd "$CPU/cpu6/online"
      if [ "$_n" = A75 ] && [ "$_V" = 0 ]; then echo "  A75: switched off"
      else warn "$_n has no clock control. On early GammaOS builds this means a faulty bootloader (SPL)."; fi
      continue
    fi
    _g=$_V; _lo=$(khz "$_p/scaling_min_freq"); _hi=$(khz "$_p/scaling_max_freq")
    echo "  $_n: $_g, $_lo to $_hi MHz, now $(khz "$_p/scaling_cur_freq")"
    case $_g in schedutil|powersave|conservative) ;; *) [ "$_lo" = "$_hi" ] || [ "$_g" = performance ] || [ "$_g" = userspace ] &&
      warn "$_n is pinned, not scaling with load. This is the main in-game drain." ;; esac
  done
  if [ -n "$GPU" ] && rd "$GPU/governor"; then
    _g=$_V; rd "$GPU/min_freq"; _lo=$((${_V:-0} / 1000000)); rd "$GPU/max_freq"; _hi=$((${_V:-0} / 1000000))
    echo "  GPU: $_g, $_lo to $_hi MHz"
    [ "$_g" = performance ] || { [ "$_lo" = "$_hi" ] && [ "$_lo" -gt 600 ]; } && warn "GPU is pinned."
  fi
  if [ -n "$DDR" ] && rd "$DDR/governor"; then
    _g=$_V; rd "$DDR/sprd-governor/ddrinfo_cur_freq" || rd "$DDR/cur_freq"; echo "  RAM: $_g, now ${_V:-?} MHz"
    [ "$_g" = userspace ] && rd "$DDR/userspace/set_freq" && isnum "$_V" && [ "$_V" -ge 1500 ] &&
      warn "RAM clock is locked at $_V MHz."
  fi

  echo; echo "HEAT"
  _soc=; _brd=
  for _d in "$R"/sys/class/thermal/thermal_zone*; do
    rd "$_d/type" || continue; _n=$_V; rd "$_d/temp" || continue
    case $_n in soc-*) _soc=$((_V / 1000)) ;; board-*) _brd=$((_V / 1000)) ;; esac
  done
  echo "  chip ${_soc:-?} C, board ${_brd:-?} C"
  [ -n "$_soc" ] && [ -n "$_brd" ] && [ $((_soc - _brd)) -ge 35 ] &&
    warn "Chip reads far hotter than the board. If it stays so at idle, the bootloader's sensor data is wrong: update GammaOS."

  echo; echo "BATTERY"
  capacity; draw_ma; if plugged; then echo "  $PCT%, charging"; else echo "  $PCT%, drawing $MA mA now"; fi
  [ -z "$BATT" ] && warn "No current reading, so powerplan compare cannot run."
  [ -n "$BL" ] && rd "$BL/brightness" && { _n=$_V; rd "$BL/max_brightness" && echo "  backlight $_n of $_V"; }

  # Every reading each supply offers, to tell what a charger is really doing.
  for _d in "$R"/sys/class/power_supply/*; do
    _l=
    for _n in type online status voltage_now current_now input_current_now input_current_limit constant_charge_voltage constant_charge_current; do
      rd "$_d/$_n" && _l="$_l $_n=$_V"
    done
    [ -n "$_l" ] && echo "  ${_d##*/}:$_l"
  done
  [ "${IN_MW:-0}" -gt 0 ] && echo "  charger supplies about $IN_MW mW (worked out, not measured)"

  echo; echo "SLEEP"
  _e=$(cmd deviceidle enabled deep 2>/dev/null)
  case $_e in 0) echo "  Android's Doze is off in this ROM; powerplan turns it on when it sleeps" ;; 1) echo "  Android's Doze is available" ;; esac
  if [ -s "$H/sleep.log" ]; then tail -n 5 "$H/sleep.log" | sed 's/^/  /'
  else echo "  nothing recorded yet (needs 10+ minutes asleep, unplugged)"; fi
  rd "$R/sys/power/suspend_stats/success" && { _n=$_V; rd "$R/sys/power/suspend_stats/fail"; echo "  suspends since boot: $_n ok, ${_V:-?} failed"; }
  wake_sources "$H/run/wsd" 2>/dev/null; : > "$H/run/zero" 2>/dev/null
  [ -s "$H/run/wsd" ] && { blockers "$H/run/zero" "$H/run/wsd"; echo "  longest-held wake sources: ${TOP:-none}"; }

  _cfg=
  for _f in "$R"/data/media/0/Android/data/com.retroarch*/files/retroarch.cfg \
            "$R"/storage/emulated/0/Android/data/com.retroarch*/files/retroarch.cfg "$R"/storage/emulated/0/RetroArch/config/retroarch.cfg; do
    [ -r "$_f" ] && _cfg=$_f && break
  done
  if [ -n "$_cfg" ]; then
    echo; echo "RETROARCH"
    on() { grep -q "^$1 = \"true\"" "$_cfg"; }
    _any=0
    on run_ahead_enabled && { _any=1; warn "Run-Ahead is on: it emulates extra frames for every frame shown."; }
    on preemptive_frames_enable && { _any=1; warn "Preemptive Frames is on: it re-runs frames on input."; }
    on rewind_enable && { _any=1; warn "Rewind is on: it saves state continuously."; }
    [ $_any = 0 ] && echo "  nothing costly enabled globally (core overrides are not checked)"
  fi

  if [ -s "$H/run/orig" ]; then
    echo; echo "WHAT GAMMAOS HAD SET AT BOOT"
    while read -r _f _v; do echo "  ${_f#"$R"/sys/} = $_v"; done < "$H/run/orig" |
      sed 's#devices/system/cpu/cpufreq/##; s#class/devfreq/##'
  fi

  echo; echo "GAMMAOS SETTINGS"
  getprop 2>/dev/null | grep -i gammaos | grep -iE 'perf|sleep|power|clock|slide' | sed 's/^/  /' | head -n 25
  echo; echo "RECENT ACTIVITY"
  tail -n 30 "$H/powerplan.log" 2>/dev/null | sed 's/^/  /'

  echo; [ "$_warn" = 0 ] && echo "No problems found." || echo "$_warn thing(s) to look at, marked !!"
}

status() {
  MODE=auto; rd "$H/mode" && MODE=$_V
  if running; then echo "running, mode: $MODE"; else echo "not running, mode: $MODE"; fi
  rd "$H/run/active" && echo "active: $_V"
  find_nodes; if plugged; then echo "charging"; elif draw_ma; then echo "drawing $MA mA"; fi
  rd "$H/run/compare" && echo "compare: $_V"
  return 0
}

# One key=value per line, then sections, for the app to read.
dump() {
  find_nodes; MODE=auto; rd "$H/mode" && MODE=$_V
  echo "version=$VERSION"
  if running; then echo "running=1"; else echo "running=0"; fi
  echo "mode=$MODE"
  rd "$H/run/active"; echo "active=$_V"
  capacity; echo "pct=$PCT"
  if plugged; then echo "charging=1"; else echo "charging=0"; fi
  draw_ma; echo "ma=$MA"
  echo "input_mw=${IN_MW:-0}"; echo "input_mv=${IN_MV:-0}"; echo "input_high=$IN_HIGH"; echo "input_peak=${IN_PEAK:-0}"
  rd "$H/run/compare"; echo "test=$_V"
  rd "$H/strikes"; echo "strikes=${_V:-0}"
  echo "module=$(old_module)"; if [ -x "$BOOTD/powerplan.sh" ]; then echo "boot=ok"; else echo "boot=none"; fi
  now; echo "uptime=$NOW"
  for _n in $SETTINGS; do eval "echo \"$_n=\$$_n\""; done
  echo "[sleep]"; tail -n 14 "$H/sleep.log" 2>/dev/null
  echo "[test]"; head -n 30 "$H/compare.txt" 2>/dev/null
  echo "[rules]"; grep -vE '^(#|$)' "$H/profiles" 2>/dev/null | sed 's/^/mine /'
  grep -vE '^(#|$)' "$H/learned" 2>/dev/null | sed 's/^/learned /'
  echo "[seen]"; grep -oE '(core|pkg):[A-Za-z0-9_.+-]+ -> (light2|light|mid|heavy)' "$H/powerplan.log" /dev/null 2>/dev/null |
    sed 's/^[^ ]*log://' | sort -u | while read -r _k _r; do   # a subshell, so PROFILE stays as it was
      case $_k in pkg:*) lookup "$_k" && [ "$PROFILE" = ui ] && continue ;; esac   # menus are not games
      echo "$_k $_r"
    done | head -n 40
  echo "[events]"; grep -hE ' (start [0-9]|off: clocks|on: setting|sleep: (off|on): |test: finished$|Wi-Fi( scanning| and scanning)? back on$)| -> (light2|light|mid|heavy) | charger: |: Wi-Fi( scanning| and scanning)? off while playing$|, stepping up$' "$H/powerplan.log" 2>/dev/null | tail -n 40
  echo "[end]"
}

# GammaOS force-stops an app on leaving it, and Android withholds messages from stopped apps unless told not to.
tell_app() { # what happened, then any details
  _what=$1; shift
  am broadcast --include-stopped-packages -n "$APP/.EngineReceiver" -a "$APP.$_what" "$@" >/dev/null 2>&1
  return 0
}

write_status() {
  [ -d "$DATA/files" ] || return 0
  dump > "$DATA/files/status.tmp" 2>/dev/null; chmod 644 "$DATA/files/status.tmp"
  mv -f "$DATA/files/status.tmp" "$DATA/files/status"
}

answer() { # name, then a command: its output becomes a file the app can read
  _ans=$DATA/files/$1; shift
  "$@" > "$_ans.tmp" 2>&1; chmod 644 "$_ans.tmp"; mv -f "$_ans.tmp" "$_ans"
}

# Requests from the app, one file each, oldest first. Only the verbs below do anything.
read_mail() {
  for _m in "$DATA"/files/inbox/*.req; do
    [ -f "$_m" ] || continue
    _verb=; _a=; _b=; { read -r _verb _a _b < "$_m"; } 2>/dev/null; rm -f "${_m:?}"
    case $_verb in
      set) case $_a in auto|light|light2|mid|heavy|off) echo "$_a" > "$H/mode" ;; esac ;;
      cfg) set_cfg "$_a" "$_b" >/dev/null ;;
      rule) set_rule "$_a" "$_b" >/dev/null ;;
      compare) [ -e "$H/run/compare" ] || : > "$H/run/arm" ;;
      cancel) rm -f "${H:?}/run/arm"; : > "$H/run/cancel" ;;
      report) answer report doctor ;;
      selftest) answer selftest selftest ;;
      update) update_engine ;;
    esac
    MAILED=1
  done
}

forget_session() { # what the last session left in run/, all of it plain files
  for _f in "${H:?}"/run/*; do [ -f "$_f" ] && rm -f "${_f:?}"; done
  return 0
}

# A newer engine arrives inside an app update. Put everything back first, then start the new one.
update_engine() {
  [ -s "$DATA/files/engine/powerplan.sh" ] && /system/bin/sh -n "$DATA/files/engine/powerplan.sh" || return 1
  log "updating the engine"
  [ -n "$TESTPID" ] && kill "$TESTPID" 2>/dev/null
  wifi_game_on; restore; mkdir -p "$H/bin"
  for _f in powerplan.sh profiles.default; do cp "$DATA/files/engine/$_f" "$H/bin/$_f.n" && mv -f "$H/bin/$_f.n" "$H/bin/$_f"; done
  echo 0 > "$H/strikes"; forget_session
  exec /system/bin/sh "$H/bin/powerplan.sh" daemon
}

# Magisk runs every script in service.d at boot, with or without its app installed.
has_magisk() { [ -d "$OLD/magisk" ] || command -v magisk >/dev/null 2>&1 || pidof magiskd >/dev/null 2>&1; }
install_boot() {
  has_magisk || { echo "boot=none"; return 0; }
  mkdir -p "$BOOTD" && cat > "$BOOTD/powerplan.sh" <<X
#!/system/bin/sh
# Starts the PowerPlan engine at boot. Installed by the PowerPlan app, removed when the app is gone.
until [ "\$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done
sleep 20
if [ ! -d $INSTALLED ]; then exec /system/bin/sh $H/bin/powerplan.sh cleanup; fi
/system/bin/sh $H/bin/powerplan.sh start boot
X
  chmod 755 "$BOOTD/powerplan.sh" && echo "boot=ok" || echo "boot=denied"
}

# Remove PowerPlan's own files by name. Never a recursive delete: this runs as root.
remove_files() {
  rm -f "${BOOTD:?}/powerplan.sh"; forget_session
  for _f in powerplan.sh profiles.default; do rm -f "${H:?}/bin/${_f:?}"; done
  for _f in config mode strikes profiles learned compare.txt sleep.log powerplan.log wifi_off wifi_game scan_game bt_off \
            wifi_scan_always_enabled ble_scan_always_enabled; do rm -f "${H:?}/${_f:?}"; done
  rmdir "${H:?}/run" "${H:?}/bin" "${H:?}" 2>/dev/null
  return 0
}
stop_running() { # seconds to wait
  running || return 0
  kill "$_V"; _i=0; while running && [ "$_i" -lt "$1" ]; do sleep 1; _i=$((_i + 1)); done
}
cleanup() { stop_running 10; mkdir -p "$H/run"; wake_restore; wifi_game_on; remove_files; }

SETTINGS="BIG_CORES_OFF AUTO_BUMP WIFI_OFF_IN_GAMES WIFI_OFF_IN_SLEEP BT_OFF_IN_SLEEP SCAN_OFF_IN_SLEEP LOW_CLOCKS_IN_SLEEP FORCE_DOZE BATTERY_MAH"

set_cfg() { # name number
  case " $SETTINGS " in *" $1 "*) ;; *) echo "unknown setting"; return 1 ;; esac
  isnum "$2" && [ "$2" -le 20000 ] || { echo "not a number"; return 1; }
  { [ -f "$H/config" ] && grep -v "^$1=" "$H/config"; echo "$1=$2"; } > "$H/config.n"
  mv "$H/config.n" "$H/config"; mkdir -p "$H/run"; : > "$H/run/reload"; echo ok
}

set_rule() { # key profile|auto
  case $1 in core:*|pkg:*) ;; *) echo "bad name"; return 1 ;; esac
  case $1 in *[!A-Za-z0-9_.:+-]*) echo "bad name"; return 1 ;; esac
  case $2 in auto|light|light2|mid|heavy) ;; *) echo "bad profile"; return 1 ;; esac
  for _f in profiles learned; do
    [ -f "$H/$_f" ] && { grep -vF "$1 " "$H/$_f" > "$H/$_f.n"; mv "$H/$_f.n" "$H/$_f"; }
  done
  [ "$2" = auto ] || echo "$1 $2" >> "$H/profiles"
  mkdir -p "$H/run"; : > "$H/run/retake"; echo ok
}

# The Rotate Battery module this app grew out of. Two engines would fight over the same clocks, so it
# is stopped, its settings are put back and its files are deleted. Magisk drops the empty module at the
# next restart. Its uninstall script goes first: that waits for a boot which Magisk is itself holding up.
old_module() {
  for _d in modules modules_update; do
    _m=$OLD/$_d/rotate-battery
    [ -d "$_m" ] && [ ! -e "$_m/disable" ] && [ ! -e "$_m/remove" ] && { echo active; return 0; }
  done
  echo none
}
old_pids() {
  PIDS=$(pgrep -f "$OLD/modules/rotate-battery/rbat.sh" 2>/dev/null)
  rd "$OLD/rotate-battery/run/pid" && grep -q rbat "/proc/$_V/cmdline" 2>/dev/null && PIDS="$PIDS $_V"
  [ -n "${PIDS# }" ]
}
stop_old() { # asks first, because the old engine then puts the clocks back by itself
  old_pids || return 0
  kill $PIDS 2>/dev/null; _i=0
  while old_pids; do
    _i=$((_i + 1)); [ "$_i" -gt 10 ] && break; sleep 1
  done
  old_pids || return 0
  kill -9 $PIDS 2>/dev/null; sleep 1; find_nodes; ( H=$OLD/rotate-battery; restore )
}
takeover() {
  _o=$OLD/rotate-battery; _found=
  [ -d "$_o" ] && _found=1
  for _d in modules modules_update; do
    _m=$OLD/$_d/rotate-battery
    [ -d "$_m" ] || continue
    [ -e "$_m/remove" ] && [ ! -e "$_m/uninstall.sh" ] && continue
    : > "$_m/disable"; : > "$_m/remove"; _found=1
    for _f in uninstall.sh service.sh; do rm -f "${_m:?}/${_f:?}"; done
  done
  [ -n "$_found" ] || return 0
  stop_old
  for _d in modules modules_update; do
    for _f in rbat.sh action.sh; do rm -f "${OLD:?}/${_d:?}/rotate-battery/${_f:?}"; done
  done
  mkdir -p "$H"
  if [ -d "$_o" ]; then
    for _f in profiles learned compare.txt sleep.log; do
      [ -s "$_o/$_f" ] && [ ! -s "$H/$_f" ] && cp "$_o/$_f" "$H/$_f"
    done
    ( H=$_o; log() { :; }; wake_restore; forget_session )   # Wi-Fi, Bluetooth, scanning and forced sleep, if it left any changed
    for _f in config mode strikes profiles learned learned.n compare.txt compare.shown sleep.log rbat.log; do
      rm -f "${_o:?}/${_f:?}"
    done
    rmdir "${_o:?}/run" "${_o:?}" 2>/dev/null
  fi
  log "removed the Rotate Battery module"
  echo "old=removed"
}

# Proves the access is good enough by changing each control and reading it back.
probe() { # file other-value
  rd "$1" || { echo missing; return; }
  _was=$_V; _try=$2; [ "$_was" = "$2" ] && _try=$3
  wr "$_try" "$1"; rd "$1"; _got=$_V; wr "$_was" "$1"
  if [ "$_got" = "$_try" ]; then echo ok; else echo denied; fi
}
right_chip() { rd "$P0/cpuinfo_max_freq" && [ "$_V" = 2002000 ] && [ -d "$CPU/cpu6" ]; }
selftest() {
  find_nodes; mkdir -p "$H/run"; _hold=
  running && [ ! -e "$H/run/paused" ] && { _hold=1; }
  echo "uid=$(id -u)"
  if right_chip; then echo "chip=ok"; else echo "chip=other"; fi
  echo "cpu=$(probe "$P0/scaling_max_freq" 1820000 1536000)"
  if [ -n "$GPU" ]; then echo "gpu=$(probe "$GPU/max_freq" 768000000 614400000)"; else echo "gpu=missing"; fi
  if [ -e "$CPU/cpu6/online" ]; then echo "cores=ok"; else echo "cores=missing"; fi
  if [ -n "$DDR" ] && rd "$DDR/governor"; then [ "$_V" = userspace ] && echo "ram=ok" || echo "ram=auto"; else echo "ram=missing"; fi
  if draw_ma && [ "$MA" -gt 0 ]; then echo "gauge=ok"; else echo "gauge=missing"; fi
  case $(cmd deviceidle enabled deep 2>/dev/null) in 0|1) echo "doze=ok" ;; *) echo "doze=denied" ;; esac
  case $(settings get global wifi_on 2>/dev/null) in [0-9]) echo "radio=ok" ;; *) echo "radio=denied" ;; esac
  echo "module=$(old_module)"
  [ -n "$_hold" ] && : > "$H/run/retake"
  return 0
}

usage() { cat <<'U'
status | dump | doctor | selftest | compare | log | sleeplog | start | stop | reset | takeover
set auto|light|light2|mid|heavy|off
cfg NAME NUMBER          rule core:NAME|pkg:NAME PROFILE|auto
U
}

[ -n "$PP_LIB" ] && return 0

case ${1:-status} in
  daemon) daemon ;;
  start)   # "boot" also forgets the last session, so an old process id is never trusted
    [ "$2" = boot ] && forget_session
    [ "$(old_module)" = active ] && takeover   # someone installed it again
    mkdir -p "$H/run"
    if running; then echo "already running"
    else nohup setsid /system/bin/sh "$0" daemon </dev/null >/dev/null 2>&1 & echo started; fi ;;
  install)   # run once with root by the app: take over, start, and arrange starting at boot
    # Limits meant for the T618 have no place on another chip. The property is for the emulator tests.
    if ! right_chip && [ "$(getprop debug.powerplan.anychip 2>/dev/null)" != 1 ]; then selftest; remove_files; exit 0; fi
    takeover; mkdir -p "$H/run"; echo 0 > "$H/strikes"
    stop_running 10; install_boot; selftest
    nohup setsid /system/bin/sh "$0" daemon </dev/null >/dev/null 2>&1 &
    _i=0; while ! running && [ "$_i" -lt 8 ]; do sleep 1; _i=$((_i + 1)); done
    if running; then echo "engine=ok"; else echo "engine=failed"; fi ;;
  cleanup) cleanup ;;
  stop) if running; then kill "$_V"; echo stopping; else echo "not running"; fi ;;
  set) case $2 in auto|light|light2|mid|heavy|off) mkdir -p "$H"; echo "$2" > "$H/mode"; echo "mode: $2" ;; *) usage; exit 1 ;; esac ;;
  status) status ;;
  doctor) mkdir -p "$H/run"; doctor ;;
  compare)
    if [ -e "$H/run/compare" ]; then rd "$H/run/compare"; echo "Battery test: $_V"; exit 0; fi
    if running; then : > "$H/run/arm"
    else nohup setsid /system/bin/sh "$0" compare-run >/dev/null 2>&1 & fi
    echo "Battery test armed. Unplug, start a game, and play for 5 minutes."
    echo "The app shows the result." ;;
  dump) dump ;;
  selftest) selftest ;;
  takeover) takeover ;;
  notify) shift; tell_app "${@:-TEST_DONE}" ;;
  cfg) set_cfg "$2" "$3" ;;
  rule) set_rule "$2" "$3" ;;
  cancel) rm -f "${H:?}/run/arm"; : > "$H/run/cancel"; echo ok ;;
  compare-run) compare_run ;;
  log) tail -n 40 "$H/powerplan.log" ;;
  sleeplog) tail -n 20 "$H/sleep.log" ;;
  reset) echo 0 > "$H/strikes"; echo "cleared" ;;
  *) usage ;;
esac
