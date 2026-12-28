package com.artifact.powerplan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test as Check

class StatusTest {
    private val status = Status.parse(Demo.SAMPLE)

    @Check fun readsPlainValues() {
        assertTrue(status.running)
        assertTrue(status.saving)
        assertTrue(status.startsAtBoot)
        assertEquals(68, status.percent)
        assertEquals(1900, status.capacity)
        assertTrue(status.on("WIFI_OFF_IN_GAMES"))
        assertFalse(status.cutOut)
    }

    @Check fun readsBatteryTests() {
        val test = status.tests.single()
        assertEquals("core:mgba", test.game)
        assertEquals("light", test.best)
        assertEquals("on", test.wifi)
        assertEquals(listOf("heavy", "mid", "light2", "light"), test.readings.map { it.profile })
        assertEquals(Reading("light", 275, 6.9f, 60.1f, 74), test.readings.last())
        assertNull(test.warning)
    }

    @Check fun ignoresResultsFromOlderVersions() {
        val old = "[test]\n2026-12-26 22:34  core:mgba\nbacklight 25\nAll clocks pinned at max     413 mA   about 4.6 h\n[end]\n"
        assertTrue(Status.parse(old).tests.isEmpty())
    }

    @Check fun readsSleepsNewestFirst() {
        val latest = status.sleeps.first()
        assertEquals("10 h 18 min", latest.duration)
        assertEquals(618, latest.minutes)
        assertEquals(39, latest.milliampHours)
        assertEquals(3.8f, latest.milliamps, 0.001f)
        assertEquals(65, latest.wakes)
        assertEquals(Sleep.Grade.GOOD, latest.grade)
        assertEquals(Sleep.Grade.FAIR, status.sleeps.last().grade)
    }

    @Check fun readsRulesAndSeenGames() {
        assertEquals("light2", status.chosen["core:swanstation"])
        assertEquals("light", status.measured["core:mgba"])
        assertEquals("heavy", status.seen["pkg:org.ppsspp.ppsspp"])
    }

    @Check fun estimatesHoursLeft() {
        // 1900 mAh x 68% / 275 mA
        assertEquals(4.698f, status.hoursLeft()!!.first, 0.01f)
    }

    @Check fun survivesNonsense() {
        val empty = Status.parse("")
        assertFalse(empty.running)
        assertNull(empty.hoursLeft())
        Status.parse("[sleep]\nx | y\n[test]\nlight\n[rules]\nbad\n[seen]\n->\n")
    }

    @Check fun namesGames() {
        assertEquals("mGBA", Names.game("core:mgba"))
        assertEquals("PPSSPP", Names.game("pkg:org.ppsspp.ppsspp"))
        assertEquals("some core", Names.game("core:some_core"))
        assertEquals("Light+", Names.profile("light2"))
    }

    @Check
    fun tellsMagiskFromOtherSu() {
        assertEquals(true, Magisk.isMagisk("30.6:MAGISKSU\n"))
        assertEquals(false, Magisk.isMagisk("su: invalid uid/gid '-v'"))
        assertEquals(false, Magisk.isMagisk(""))
        assertEquals(Magisk.State.ACTIVE, Magisk.state(runs = true, app = true))
        assertEquals(Magisk.State.NO_APP, Magisk.state(runs = true, app = false))
    }

    @Check fun tellsWhatHappened() {
        assertEquals(
            listOf(
                "Wi-Fi back on", "Battery test finished", "Wi-Fi off while playing", "mGBA: Light setting",
                "Awake: Wi-Fi, Bluetooth, scanning back on", "Asleep: Wi-Fi, Bluetooth, scanning off",
            ), status.events.map { it.text }
        )
        assertEquals(Event("12-27", "10:07", "Wi-Fi back on"), status.events.first())
        val scans = "[events]\n12-27 10:02:36 core:mgba: Wi-Fi and scanning off while playing\n" +
            "12-27 10:07:20 Wi-Fi and scanning back on\n12-27 10:09:00 core:mgba: Wi-Fi scanning off while playing\n[end]"
        assertEquals(
            listOf("Wi-Fi scanning off while playing", "Wi-Fi and scanning back on", "Wi-Fi and scanning off while playing"),
            Status.parse(scans).events.map { it.text }
        )
        val box = "[events]\n12-27 13:40:00 pkg:com.android.permissioncontroller -> heavy (A55 2002, A75 2002, GPU 850 MHz)\n[end]"
        assertTrue(Status.parse(box).events.isEmpty())
    }

    @Check fun knowsWhenATestIsMeasuring() {
        assertTrue(Status.parse("test=measuring core:mgba\n").measuring)
        assertFalse(Status.parse("test=waiting for a game (on screen: pkg:com.cocoon.fe)\n").measuring)
        assertFalse(Status.parse("test=\n").measuring)
    }

    @Check fun warnsAboutAStrongCharger() {
        assertNull(status.chargerWarning)
        val plugged = Demo.SAMPLE.replace("charging=0", "charging=1\n" + Demo.STRONG_CHARGER)
        val strong = Status.parse(plugged)
        assertEquals(10.6f, strong.inputWatts, 0.001f)
        assertEquals("Charger is over 10 W", strong.chargerWarning!!.first)
        assertTrue(strong.chargerWarning!!.second.startsWith("Reached about 11.2 W"))
        assertTrue(Charger.warning("voltage", 9000)!!.second.startsWith("It supplies 9.0 V"))
        // Unplugged again, or an engine from before this existed
        assertNull(Status.parse(plugged.replace("charging=1", "charging=0")).chargerWarning)
        val events = Status.parse("[events]\n12-27 13:40:00 charger: about 10600 mW, above 10000\n12-27 13:41:00 charger: 9000 mV, above 5500\n").events
        assertEquals(listOf("Charger voltage was too high", "Charger went over 10 W"), events.map { it.text })
    }

    @Check fun knowsWhatIsPlaying() {
        assertNull(status.playing)
        val inGame = Status.parse(Demo.SAMPLE.replace("active=ui pkg:com.artifact.powerplan", "active=light core:mgba"))
        assertEquals("core:mgba" to "light", inGame.playing)
    }
}
