package com.artifact.powerplan

/**
 * Sample data for screenshots, reachable only in debug builds:
 * adb shell am start -n com.artifact.powerplan/.MainActivity --es demo now
 */
object Demo {
    fun open(app: MainActivity, name: String) {
        val tab = listOf("now", "test", "sleep", "games", "settings").indexOf(name)
        when {
            tab >= 0 -> app.openTab(tab)
            name == "empty" -> app.openTab(1)
            name == "charger" -> app.openTab(0)
            name == "choose" -> app.openOverlay(ChooseProfile(app, "core:mgba", null))
            name == "activity" -> app.openOverlay(ActivityPage(app))
            name == "detail" -> app.openOverlay(SleepDetail(app, Status.parse(SAMPLE).sleeps[0]))
            name == "done" || name == "replaced" -> SetupPage(app, SetupPage.Stage.WORKING).let {
                app.openOverlay(it)
                it.previewResults(if (name == "done") CHECKS else CHECKS + ("old" to "removed"))
            }
            else -> app.openOverlay(SetupPage(app, SetupPage.Stage.valueOf(name.uppercase())))
        }
        app.useDemo(
            when (name) {
                "empty" -> SAMPLE.substringBefore("[test]")
                "charger" -> SAMPLE.replace("charging=0", "charging=1\n$STRONG_CHARGER")
                else -> SAMPLE
            }
        )
    }

    private val CHECKS = listOf("chip", "cpu", "gpu", "cores", "ram", "gauge", "doze", "radio", "engine", "boot")
        .associateWith { "ok" }

    const val STRONG_CHARGER = "input_mw=10600\ninput_mv=5080\ninput_high=power\ninput_peak=11240"

    /** Figures measured on a real RG Rotate on 26 and 27 December 2026. */
    const val SAMPLE = """version=1.0.3
running=1
mode=auto
active=ui pkg:com.artifact.powerplan
pct=68
charging=0
ma=179
test=
strikes=0
module=none
boot=ok
uptime=100
BIG_CORES_OFF=1
AUTO_BUMP=1
WIFI_OFF_IN_GAMES=1
WIFI_OFF_IN_SLEEP=1
BT_OFF_IN_SLEEP=1
SCAN_OFF_IN_SLEEP=1
LOW_CLOCKS_IN_SLEEP=1
FORCE_DOZE=1
BATTERY_MAH=1900
[sleep]
12-26 21:26 | 0h28m | 5 mAh (gauge) | 11.9 mA | suspended 94% | higher than it should be | [timerfd] 4s
12-26 22:14 | 0h28m | 3 mAh (gauge) | 7.9 mA | suspended 97% | good | [timerfd] 6s, [timerfd] 3s
12-26 23:31 | 0h51m | 5 mAh (gauge) | 6.6 mA | suspended 97% | awake 111s, first slept after 7s, woke 18x | good | alarmtimer 6s
12-27 10:01 | 10h18m | 39 mAh (gauge) | 3.8 mA | suspended 100% | awake 365s, first slept after 11s, woke 65x (61x 74 spi4.0) | good | [timerfd] 26s
[test]
2026-12-27 10:06  core:mgba
backlight 25
wifi on
heavy    361 mA   5.2 h  60.1 fps  busy 37%
mid      321 mA   5.9 h  60.1 fps  busy 38%
light2   313 mA   6.0 h  60.1 fps  busy 65%
light    275 mA   6.9 h  60.1 fps  busy 74%
Best for this game: light
Saved. mgba will start in light from now on.
[rules]
mine core:swanstation light2
learned core:mgba light
[seen]
core:gambatte -> light
core:mgba -> light
core:snes9x -> light
pkg:org.ppsspp.ppsspp -> heavy
[events]
12-26 23:31:02 sleep: off: Wi-Fi, Bluetooth, scanning
12-27 10:01:40 sleep: on: Wi-Fi, Bluetooth, scanning
12-27 10:02:15 core:mgba -> light (A55 1536, A75 1228, GPU 614 MHz)
12-27 10:02:36 core:mgba: Wi-Fi off while playing
12-27 10:06:58 test: finished
12-27 10:07:20 Wi-Fi back on
[end]
"""
}
