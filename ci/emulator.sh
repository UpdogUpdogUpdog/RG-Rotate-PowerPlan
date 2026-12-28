#!/bin/bash
# Runs on an Android 14 emulator shaped like the RG Rotate. Takes a screenshot of every page, then
# installs the engine as root and checks that the app and the engine really talk to each other.
PKG=com.artifact.powerplan
mkdir -p out
fail=0
ok()  { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fail=1; }

adb wait-for-device
adb shell wm size 720x720
adb shell wm density 320
adb shell settings put system accelerometer_rotation 0
adb install -r -g app-debug.apk || exit 1
sleep 5

shot() { adb exec-out screencap -p > "out/$1.png"; }
page() { adb shell am start -W -S -n $PKG/.MainActivity --es demo "$1" >/dev/null; sleep 2; shot "$2"; }

page now 01-now; page test 02-test; page sleep 03-sleep; page games 04-games; page settings 05-settings
page empty 06-test-empty; page choose 07-choose; page detail 08-sleep-detail; page activity 09-activity
page charger 09b-charger
n=10
for s in welcome looking magisk no_root install wifi developer wireless start allow connecting not_enough question working; do
  page $s "$n-setup-$s"; n=$((n + 1))
done
page done "$n-setup-done"; page replaced "$((n + 1))-setup-replaced"

# The controller: R1 to the next tab, D-pad to a row, and the highlight must be visible.
page now 30-pad-start
adb shell input keyevent KEYCODE_DPAD_DOWN; sleep 1; shot 31-pad-focus
adb shell input keyevent KEYCODE_BUTTON_R1; sleep 1; shot 32-pad-next-tab
adb shell input keyevent KEYCODE_BUTTON_L1; adb shell input keyevent KEYCODE_BUTTON_L1; sleep 1
adb shell input keyevent KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN KEYCODE_DPAD_DOWN; sleep 1; shot 33-pad-scrolled

# A real first run, without sample data
adb shell pm clear $PKG >/dev/null; adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 2; shot 40-first-run
adb shell input keyevent KEYCODE_BUTTON_A; sleep 6; shot 41-first-run-looking

# The whole Shizuku setup, as a newcomer meets it: download, signature check, permission, install.
tap() { # text on screen
  for i in $(seq 1 ${2:-15}); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml out/ui.xml >/dev/null 2>&1
    at=$(python3 - "$1" <<'P'
import re,sys,xml.etree.ElementTree as E
try: r=E.parse('out/ui.xml').getroot()
except Exception: sys.exit()
for n in r.iter('node'):
    if n.get('text','').strip().lower()==sys.argv[1].lower():
        a=list(map(int,re.findall(r'\d+',n.get('bounds')))); print((a[0]+a[2])//2,(a[1]+a[3])//2); break
P
)
    [ -n "$at" ] && { adb shell input tap $at; return 0; }
    sleep 1
  done
  echo "      not on screen: $1"; return 1
}
adb shell appops set $PKG REQUEST_INSTALL_PACKAGES allow
adb shell setprop debug.powerplan.anychip 1   # the emulator is not a T618; judge the plumbing all the same
tap "Set up Shizuku"; sleep 2; shot 42-shizuku-install
tap "Download and install"; sleep 12; shot 43-shizuku-confirm; tap "Install" 30; sleep 12; shot 44-shizuku-next
adb shell pm path moe.shizuku.privileged.api | grep -q package: && ok "Shizuku downloaded, verified and installed" || bad "Shizuku install"
# Start it the way wireless debugging does: as shell, not root. This is the harder case.
adb shell 'd=$(dirname $(pm path moe.shizuku.privileged.api | sed s/package://)); $d/lib/x86_64/libshizuku.so' > out/shizuku.txt 2>&1; tail -3 out/shizuku.txt
sleep 5; shot 45-shizuku-allow; tap "Ask Shizuku"; sleep 3; shot 46-shizuku-dialog
tap "Allow all the time"; sleep 12; shot 47-shizuku-connected
tap "No, turn it off while I play" 20; sleep 3; shot 48-working; sleep 30; shot 49-shizuku-done
adb logcat -d -s AndroidRuntime:E ShizukuUserService:V > out/shizuku-log.txt
adb root >/dev/null; sleep 3; adb wait-for-device
adb shell "cat /data/adb/powerplan/powerplan.log; cat /data/adb/powerplan/config" | tee out/via-shizuku.txt | tail -5
grep -q "start 1" out/via-shizuku.txt && ok "engine installed through Shizuku" || bad "engine not installed through Shizuku"
grep -q "WIFI_OFF_IN_GAMES=1" out/via-shizuku.txt && ok "the Wi-Fi answer reached the engine" || bad "Wi-Fi answer"
adb shell "sh /data/adb/powerplan/bin/powerplan.sh cleanup"; adb shell pm clear $PKG >/dev/null

# The engine on real Android, as root. The emulator has no T618 controls, so only the plumbing is judged.
adb root; sleep 3; adb wait-for-device
E=/data/adb/powerplan
adb shell "mkdir -p $E/bin"
adb push app/src/main/assets/engine/powerplan.sh app/src/main/assets/engine/profiles.default $E/bin/ >/dev/null
# A stand-in for the older Magisk module, running and with settings changed, that setup has to clear away.
cat > out/rbat.sh <<'X'
H=/data/adb/rotate-battery; echo $$ > $H/run/pid
trap 'echo stopped > /data/local/tmp/old-stopped; rm -f $H/run/pid; exit 0' TERM
while :; do sleep 1; done
X
OLD=/data/adb/modules/rotate-battery
adb shell "mkdir -p $OLD /data/adb/rotate-battery/run; echo 'core:mgba light' > /data/adb/rotate-battery/learned; : > /data/adb/rotate-battery/wifi_scan_always_enabled; settings put global wifi_scan_always_enabled 0; echo 'exit 1' > $OLD/uninstall.sh; : > $OLD/service.sh"
adb push out/rbat.sh $OLD/rbat.sh >/dev/null; rm out/rbat.sh
adb shell "nohup sh $OLD/rbat.sh daemon >/dev/null 2>&1 &"; sleep 2
adb shell "pgrep -f $OLD/rbat.sh" | grep -q . && ok "stand-in for the old module runs" || bad "stand-in did not start"
adb shell "sh $E/bin/powerplan.sh install" | tee out/install.txt
grep -q '^old=removed' out/install.txt && ok "old module reported as removed" || bad "old module not reported"
adb shell "pgrep -f $OLD/rbat.sh" | grep -q . && bad "old module still running" || ok "old module stopped"
adb shell cat /data/local/tmp/old-stopped | grep -q stopped && ok "it was asked to stop, not killed" || bad "old module was killed"
adb shell "ls /data/adb/rotate-battery" 2>&1 | grep -q "No such file" && ok "its data is gone" || bad "old data left"
adb shell "ls $OLD" | sort | tr -d '\r' | tr '\n' ' ' | grep -q '^disable remove $' && ok "Magisk will drop it, with no uninstall script" || bad "module folder: $(adb shell ls $OLD | tr '\n' ' ')"
adb shell settings get global wifi_scan_always_enabled | grep -q 1 && ok "its settings are undone" || bad "scan setting not restored"
adb shell cat $E/learned | grep -q "core:mgba light" && ok "what it learned is kept" || bad "learned settings lost"
grep -q '^engine=ok' out/install.txt && ok "engine starts" || bad "engine did not start"
grep -q '^uid=0' out/install.txt && ok "runs as root" || bad "not root"
grep -q '^doze=ok' out/install.txt && ok "doze reachable" || bad "doze"
grep -q '^radio=ok' out/install.txt && ok "radio settings reachable" || bad "radio"
adb shell "mkdir -p /data/data/$PKG/shared_prefs; echo '<map><boolean name=\"setup\" value=\"true\" /><boolean name=\"tile\" value=\"true\" /></map>' > /data/data/$PKG/shared_prefs/powerplan.xml; chown -R \$(stat -c %u:%g /data/data/$PKG) /data/data/$PKG/shared_prefs; restorecon -R /data/data/$PKG"
adb shell am start -W -S -n $PKG/.MainActivity >/dev/null; sleep 14; shot 50-live-now
adb shell "cat /data/data/$PKG/files/status" > out/status.txt
grep -q '^running=1' out/status.txt && ok "engine answers the app" || bad "no status"
grep -q "pkg:$PKG\|ui " out/status.txt && ok "engine sees the app on screen" || bad "foreground app not detected"
# Flip the main switch from the app and see it arrive
adb shell input keyevent KEYCODE_DPAD_UP KEYCODE_DPAD_UP; sleep 1; adb shell input keyevent KEYCODE_BUTTON_A; sleep 9; shot 51-live-off
adb shell cat $E/mode | tee out/mode.txt; grep -q off out/mode.txt && ok "the switch reaches the engine" || bad "switch"
adb shell input keyevent KEYCODE_BUTTON_A; sleep 8; adb shell cat $E/mode | grep -q auto && ok "and back" || bad "switch back"
# The report and the self-test, through the mailbox
adb shell "echo report > /data/data/$PKG/files/inbox/9.req; echo selftest > /data/data/$PKG/files/inbox/99.req"; sleep 12
adb shell "ls -laZ /data/data/$PKG/files" | tee out/files.txt
adb shell cat /data/data/$PKG/files/report > out/report.txt; grep -q "PowerPlan engine" out/report.txt && ok "report" || bad "report"
adb shell "run-as $PKG cat files/status" | grep -q '^running=1' && ok "the app may read the engine's file" || bad "app cannot read status"
adb shell cat $E/powerplan.log > out/engine.log
# An app update must bring the running engine along, as it will when Obtainium installs one
adb install -r app-debug.apk >/dev/null; sleep 20
adb shell cat $E/powerplan.log | grep -q "updating the engine" && ok "an app update updates the engine" || bad "engine not updated with the app"
adb shell cat $E/powerplan.log | tail -3
# The Quick Settings tile, with the app fully closed as GammaOS leaves it
tiles=$(adb shell settings get secure sysui_qs_tiles | tr -d '\r'); adb shell "settings put secure sysui_qs_tiles 'custom($PKG/.SaverTile),internet,bt'"; sleep 3; adb shell am force-stop $PKG; adb shell input keyevent KEYCODE_HOME; sleep 2
adb shell cmd statusbar expand-settings; sleep 9; shot 54-tile-on
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "PowerPlan. Saving power" && ok "the tile shows that it is saving" || bad "tile: $(adb shell cat /sdcard/ui.xml | grep -o 'PowerPlan[^\"]*' | head -3 | tr '\n' ' ')"
adb shell cmd statusbar click-tile $PKG/.SaverTile; sleep 7; shot 55-tile-off; adb shell cat $E/mode | grep -q off && ok "the tile turns it off" || bad "tile off"
adb shell cmd statusbar click-tile $PKG/.SaverTile; sleep 7; adb shell cat $E/mode | grep -q auto && ok "the tile turns it on" || bad "tile on"
adb shell "sh $E/bin/powerplan.sh dump" | sed -n '/^.events/,$p' | tail -3 | grep -q "on: setting" && ok "and the activity list says so" || bad "activity after switching on"
adb shell cmd statusbar collapse; adb shell "settings put secure sysui_qs_tiles '$tiles'"
adb shell am force-stop $PKG; adb shell "sed -i 's/name=\"tile\" value=\"true\"/name=\"tile\" value=\"false\"/' /data/data/$PKG/shared_prefs/powerplan.xml"
adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 5; shot 56-tile-offer; tap "Add tile" 5 && ok "offers its tile once" || bad "tile not offered"; sleep 2
adb shell am force-stop $PKG; adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 5; tap "Add tile" 1 >/dev/null && bad "offers its tile again" || ok "and only once"
# The same when the app was fully closed first, as GammaOS does. Android then tells the app nothing about its update.
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS
adb shell am force-stop $PKG; sleep 1; adb shell "sh $E/bin/powerplan.sh notify"; sleep 9
adb shell dumpsys notification --noredact | grep -A30 "pkg=$PKG" | grep -q "Battery test finished" && ok "a closed app still announces a finished test" || bad "no notification from a closed app"
adb shell am force-stop $PKG; adb shell "sh $E/bin/powerplan.sh notify CHARGER_HIGH --es kind power --ei peak 11240"; sleep 4
adb shell dumpsys notification --noredact | grep -A30 "pkg=$PKG" | grep -q "Charger is over 10 W" && ok "and warns about a strong charger" || bad "no charger warning from a closed app"
adb shell cmd statusbar expand-notifications; sleep 2; shot 52-notification; adb shell cmd statusbar collapse
adb shell "sed -i 's/^VERSION=.*/VERSION=0.0.1/' $E/bin/powerplan.sh; sh $E/bin/powerplan.sh stop; sleep 8; sh $E/bin/powerplan.sh start"; adb shell am force-stop $PKG; sleep 3
adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 25
adb shell am force-stop $PKG; sleep 25; adb shell am start -W -n $PKG/.MainActivity >/dev/null; shot 53-just-opened
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Not running" && bad "says Not running right after opening" || ok "no false alarm right after opening"
sleep 14; adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Saving power" && ok "then shows that it is saving power" || bad "status did not arrive"
adb shell "grep ^VERSION= $E/bin/powerplan.sh" | grep -q 0.0.1 && bad "an old engine stayed after opening the app" || ok "opening the app updates an old engine"
# Sleep and wake
adb shell input keyevent KEYCODE_SLEEP; sleep 25; adb shell input keyevent KEYCODE_WAKEUP; sleep 6
adb shell cat $E/powerplan.log > out/engine.log; adb shell dumpsys deviceidle | grep -E 'mForceIdle|mState=' | tee out/doze.txt
grep -q 'mForceIdle=true' out/doze.txt && bad "still forced idle after waking" || ok "doze released on wake"
# Uninstalling must remove everything
adb uninstall $PKG; sleep 100; adb shell "ls $E" 2>&1 | tee out/left.txt   # the engine notices by itself
grep -q "No such file" out/left.txt && ok "nothing left behind" || bad "files left behind"

# Real Magisk, set up on the running emulator with its own developer script: the prompt times out, setup
# says so, opens the Superuser list, and carries on by itself once PowerPlan is switched on there.
adb logcat -d -s AndroidRuntime:E > out/crashes-before.txt
M=https://github.com/topjohnwu/Magisk/releases/download/v30.6/Magisk-v30.6.apk
curl -sfL -o magisk.apk $M; curl -sfL -o live_setup.sh https://raw.githubusercontent.com/topjohnwu/Magisk/v30.6/scripts/live_setup.sh
sha256sum -c <<'X' || exit 1
f1ffc3c9a5614c251ba6bada308163acc3c3d844cf01d33f55a8bc151adc34ce  magisk.apk
b3dc430c96718cd4a08e30282c6c57f3da026bc4e75de09e0a426eaed64a1e49  live_setup.sh
X
unzip -ojq magisk.apk lib/x86_64/libbusybox.so && mv libbusybox.so busybox
adb push busybox live_setup.sh magisk.apk /data/local/tmp/ >/dev/null
adb shell sh /data/local/tmp/live_setup.sh > out/magisk-setup.txt 2>&1; tail -3 out/magisk-setup.txt
for i in $(seq 60); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break; sleep 2; done; sleep 15
adb shell su -v; adb shell "ls $OLD" 2>&1 | grep -q "No such file" && ok "Magisk dropped the old module" || bad "old module still listed: $(adb shell ls $OLD | tr '\n' ' ')"
adb shell input keyevent KEYCODE_WAKEUP; adb shell wm dismiss-keyguard
adb install -r -g app-debug.apk >/dev/null; adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 5; shot 60-magisk-welcome
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Magisk asks about superuser" && ok "warned before Magisk asks" || bad "no warning about Magisk"
# Magisk running without its app, as a newcomer may have it: straight to Shizuku, with no talk of opening Magisk
adb shell pm disable-user --user 0 com.topjohnwu.magisk >/dev/null; adb shell am start -W -S -n $PKG/.MainActivity >/dev/null; sleep 5
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Magisk" && bad "Magisk mentioned to a newcomer" || ok "a newcomer sees nothing about Magisk"
tap "Set up"; sleep 10; shot 60b-magisk-without-app; adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Set up Shizuku" && ok "and is led to Shizuku" || bad "not led to Shizuku"
adb shell pm enable com.topjohnwu.magisk >/dev/null; adb shell am start -W -S -n $PKG/.MainActivity >/dev/null; sleep 5
tap "Set up"; sleep 5; shot 61-magisk-prompt; sleep 14; shot 62-magisk-blocked
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb shell cat /sdcard/ui.xml | grep -q "Magisk is blocking PowerPlan" && ok "a missed prompt is explained" || bad "blocked page not shown"
tap "Open Magisk"; sleep 6; tap "Allow" 4; sleep 3; shot 63-magisk-superuser   # "Allow" is Magisk asking about its own notifications
adb shell uiautomator dump /sdcard/ui.xml >/dev/null; adb pull /sdcard/ui.xml out/magisk.xml >/dev/null
at=$(python3 - <<'P'
import re,xml.etree.ElementTree as E
r=E.parse('out/magisk.xml').getroot()
if any(n.get('text')=='PowerPlan' for n in r.iter('node')):
    for n in r.iter('node'):
        if n.get('checkable')=='true':
            a=list(map(int,re.findall(r'\d+',n.get('bounds')))); print((a[0]+a[2])//2,(a[1]+a[3])//2); break
P
)
[ -n "$at" ] && ok "Magisk opened on its Superuser list" || bad "Superuser list not shown"
[ -n "$at" ] && adb shell input tap $at; sleep 3; shot 64-magisk-allowed
adb shell am start -W -n $PKG/.MainActivity >/dev/null; sleep 8; shot 65-magisk-back
tap "No, turn it off while I play" 10 && ok "carries on by itself after coming back" || bad "did not carry on"
sleep 30; shot 66-magisk-done
adb shell cat $E/powerplan.log | tee out/via-magisk.txt | tail -3; grep -q "start 1" out/via-magisk.txt && ok "engine installed through Magisk" || bad "engine not installed through Magisk"
adb shell "ls /data/adb/service.d/powerplan.sh" 2>&1 | grep -q "No such" && bad "no boot script" || ok "Magisk will start it at boot"
adb logcat -d -s AndroidRuntime:E > out/crashes.txt; cat out/crashes-before.txt >> out/crashes.txt; grep -q "$PKG" out/crashes.txt && bad "the app crashed" || ok "no crashes"
exit $fail
