package com.artifact.powerplan

import android.content.Context
import android.text.format.DateFormat
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import java.time.LocalTime
import java.time.MonthDay
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

private const val FIT = ViewGroup.LayoutParams.WRAP_CONTENT

/** Changes a text only when it differs, so the screen is not redrawn every second for nothing. */
private fun TextView.say(value: String, color: Int? = null) {
    if (text.toString() != value) text = value
    if (color != null && currentTextColor != color) setTextColor(color)
}

class NowPage(app: MainActivity) : Page(app) {
    private val dial = Dial(kit)
    private val state = kit.text("", 14, bold = true)
    private val big = kit.text("", 38, bold = true)
    private val unit = kit.text("", 15)
    private val draw = kit.text("", 13, Palette.MUTED)
    private val toggle = Toggle(kit)
    private val advice = kit.column()
    private var saving = true
    private var shown = ""

    override fun build(): View {
        val page = kit.column(8)
        val words = kit.column().apply { gravity = Gravity.CENTER_VERTICAL }
        words.addView(state)
        words.addView(big, kit.place(top = 8))
        words.addView(unit, kit.place(top = 2))
        words.addView(draw, kit.place(top = 8))
        val top = kit.line()
        top.addView(dial, kit.place(width = kit.px(164), height = kit.px(164)))
        top.addView(words, kit.place(width = 0, weight = 1f, left = 12))
        page.addView(top, kit.place(height = 0, weight = 1f))
        page.addView(kit.row("Power saving", "Matches your Rotate to each game", toggle) {
            saving = !saving
            toggle.on = saving
            app.send("set " + if (saving) "auto" else "off")
        })
        page.addView(advice, kit.place(top = 6))
        return page
    }

    override fun refresh(status: Status?) {
        val checking = app.stillChecking()
        val alive = app.engineAlive() && status != null || checking
        if (status != null && status.saving != saving && toggle.on == saving) saving = status.saving
        toggle.on = saving
        dial.show(
            status?.percent ?: 0, if (status?.charging == true) "Charging" else "Charge left", alive && saving
        )
        when {
            checking -> state.say("Checking…", Palette.MUTED)
            !alive -> state.say("Not running", Palette.BAD)
            saving -> state.say("Saving power", Palette.GOOD)
            else -> state.say("Saving is off", Palette.MUTED)
        }
        val left = status?.hoursLeft()
        if (checking) {
            big.say("…")
            unit.say("Reading the battery")
            draw.say("")
        } else if (left != null) {
            big.say("%.1f h".format(left.first))
            unit.say("of ${Names.game(left.second.game)} left")
            draw.say(if (status.charging) pluggedIn(status) else "This screen: ${status.milliamps} mA")
        } else if (status?.charging == true) {
            big.say("Charging")
            unit.say("Unplug to see what it uses")
            draw.say(if (status.inputWatts > 0f) pluggedIn(status) else "Test a game to see hours")
        } else {
            big.say("${status?.milliamps ?: 0} mA")
            unit.say("being used right now")
            draw.say("Test a game to see hours")
        }
        val latest = status?.events?.firstOrNull()
        val warning = if (alive) status?.chargerWarning else null
        if (warning != null) app.askToNotifyOnce() // so that the next one is not missed with the screen off
        val next = if (!alive) "fix" else if (warning != null) "charger:$warning" else "event:$latest"
        if (next != shown) {
            shown = next
            val hadFocus = advice.hasFocus()
            advice.removeAllViews()
            advice.addView(lastRow(alive, warning, latest))
            if (hadFocus) advice.getChildAt(0).requestFocus()
        }
    }

    private fun pluggedIn(status: Status) =
        if (status.inputWatts > 0f) "Plugged in, about %.1f W".format(status.inputWatts) else "Plugged in"

    private fun lastRow(alive: Boolean, warning: Pair<String, String>?, latest: Event?): View = when {
        !alive -> kit.row("Start PowerPlan again", "The part that saves power has stopped") { app.openOverlay(SetupPage(app)) }
        warning != null -> kit.row(
            warning.first, warning.second, kit.text("!", 24, Palette.BAD, bold = true)
        ) { app.openOverlay(ActivityPage(app)) }
        latest == null -> kit.row("What it's doing", "Play something and it shows up here") { app.openOverlay(ActivityPage(app)) }
        else -> kit.row(latest.text, "${latest.moment(app)}  ·  See everything it did") { app.openOverlay(ActivityPage(app)) }
    }
}

private fun Event.moment(context: Context): String {
    val clock = runCatching {
        LocalTime.parse(time).format(DateTimeFormatter.ofPattern(if (DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a"))
    }.getOrDefault(time)
    val date = runCatching { MonthDay.parse("--$day") }.getOrNull()
    return if (date == null || date == MonthDay.now()) clock else "${date.format(DateTimeFormatter.ofPattern("MMM d"))}, $clock"
}

/** The engine's own diary, so that nobody has to take it on trust. */
class ActivityPage(app: MainActivity) : ListPage(app) {
    override fun build(): View {
        val page = super.build() as LinearLayout
        page.addView(kit.button("Back", primary = false) { app.closeOverlay() }, kit.place(top = 6))
        return page
    }

    override fun refresh(status: Status?) {
        val events = status?.events.orEmpty()
        heading.say(if (events.isEmpty()) "Nothing yet" else "What PowerPlan did")
        note.say("Wi-Fi and Bluetooth are left alone while charging.")
        fill(events) { events.map { event -> kit.row(event.text, end = kit.text(event.moment(app), 14, Palette.MUTED)) { } } }
    }
}

class TestPage(app: MainActivity) : Page(app) {
    private val title = kit.text("", 18, bold = true)
    private val detail = kit.text("", 14, Palette.MUTED)
    private val chart = kit.column()
    private val button = kit.button("Start a test") { press() }
    private var stage = ""
    private var pressed = 0L
    private var shown = "-"

    override fun build(): View {
        val page = kit.column(10)
        page.addView(title)
        page.addView(detail, kit.place(top = 4))
        page.addView(chart, kit.place(height = 0, weight = 1f, top = 8))
        page.addView(button, kit.place(top = 6))
        return page
    }

    private fun press() {
        pressed = System.currentTimeMillis()
        if (stage.isEmpty()) {
            stage = "waiting"
            app.send("compare")
            app.askToNotify()
        } else {
            stage = ""
            app.send("cancel")
        }
        paint(app.status)
    }

    override fun refresh(status: Status?) {
        // Give the engine a few seconds to act on a press before believing an older answer.
        if (System.currentTimeMillis() - pressed > 6000) stage = status?.testStage.orEmpty()
        paint(status)
    }

    private fun paint(status: Status?) {
        val test = status?.tests?.firstOrNull()
        when {
            stage.isNotEmpty() -> {
                title.say("Now open a game")
                detail.say("Unplug first, then play for 5 minutes with the screen on. You'll get a notification when it's done.")
                button.say("Cancel the test")
            }
            test == null -> {
                title.say("How long could you play?")
                detail.say("PowerPlan tries four settings while you play, then keeps the longest-lasting one that stays smooth.")
                button.say("Start a test")
            }
            else -> {
                title.say("${Names.game(test.game)}: hours on a full charge")
                detail.say(
                    listOfNotNull(
                        test.date.drop(5), test.wifi?.let { "Wi-Fi $it" }, test.warning?.let { "Test again: $it" }
                    ).joinToString("  ·  ")
                )
                button.say("Test another game")
            }
        }
        val key = if (stage.isNotEmpty() || test == null) "" else test.toString()
        if (key == shown) return
        shown = key
        chart.removeAllViews()
        if (key.isEmpty() || test == null) return
        val readings = test.readings.sortedBy { Status.PROFILES.indexOf(it.profile) }
        val longest = readings.maxOf { it.hours }
        val fastest = readings.mapNotNull { it.fps }.maxOrNull()
        for (reading in readings) chart.addView(ResultBar(kit).apply {
            val smooth = fastest == null || reading.fps == null || reading.fps >= fastest - 1f
            show(reading, longest, reading.profile == test.best, smooth)
        }, kit.place(top = 3))
    }
}

/** A heading above a scrolling list whose rows survive a refresh, focus included. */
abstract class ListPage(app: MainActivity) : Page(app) {
    protected val heading = kit.text("", 18, bold = true)
    protected val note = kit.text("", 14, Palette.MUTED)
    private val list = kit.column()
    private var shown: Any? = null

    override fun build(): View {
        val page = kit.column(10)
        page.addView(heading)
        page.addView(note, kit.place(top = 4))
        page.addView(kit.scroll(list), kit.place(height = 0, weight = 1f, top = 8))
        return page
    }

    protected fun fill(version: Any, rows: () -> List<View>) {
        if (version == shown) return
        shown = version
        val focused = (0 until list.childCount).firstOrNull { list.getChildAt(it).hasFocus() }
        list.removeAllViews()
        rows().forEach { list.addView(it, kit.place(bottom = 6)) }
        if (focused != null && list.childCount > 0) list.getChildAt(minOf(focused, list.childCount - 1)).requestFocus()
    }
}

class SleepPage(app: MainActivity) : ListPage(app) {
    override fun refresh(status: Status?) {
        val sleeps = status?.sleeps.orEmpty()
        val typical = sleeps.filter { it.minutes >= 60 }.maxByOrNull { it.minutes } ?: sleeps.firstOrNull()
        if (typical == null || typical.milliamps <= 0f) {
            heading.say("No sleeps recorded yet")
            note.say("Press the power button and leave it unplugged for 10 minutes or more. It'll show up here.")
        } else {
            val days = (status!!.capacity / typical.milliamps / 24f).roundToInt()
            heading.say(if (days >= 2) "Asleep, a full charge lasts $days days" else "Sleep is using a lot of battery")
            note.say("Going by your longest sleep. Pick one for details.")
        }
        fill(sleeps) { sleeps.map(::row) }
    }

    private fun row(sleep: Sleep): View {
        val capacity = app.status?.capacity ?: 1900
        val percent = sleep.milliampHours?.let { it * 100f / capacity }
        val used = when {
            percent == null -> ""
            percent < 1f -> "under 1% used"
            else -> "${percent.roundToInt()}% used"
        }
        val (word, color) = when (sleep.grade) {
            Sleep.Grade.GOOD -> "Good" to Palette.GOOD
            Sleep.Grade.FAIR -> "Fair" to Palette.AMBER
            Sleep.Grade.POOR -> "Poor" to Palette.BAD
            Sleep.Grade.SHORT -> "Too short" to Palette.MUTED
        }
        return kit.row(
            sleep.duration, listOf("Woke ${sleep.woke}", used).filter { it.isNotEmpty() }.joinToString("  ·  "),
            kit.text(word, 15, color, bold = true),
        ) { app.openOverlay(SleepDetail(app, sleep)) }
    }
}

class SleepDetail(app: MainActivity, private val sleep: Sleep) : Page(app) {
    override fun build(): View {
        val page = kit.column(12)
        page.addView(kit.text("${sleep.duration} asleep", 20, bold = true))
        page.addView(kit.text(explanation(), 15), kit.place(top = 8))
        val facts = listOfNotNull(
            sleep.milliampHours?.let { "Battery used: $it mAh" }, sleep.wakes?.let { "Woke up: $it times" }
        ).joinToString("\n")
        val lines = kit.column()
        if (facts.isNotEmpty()) lines.addView(kit.text(facts, 15))
        lines.addView(kit.text("Technical details", 13, Palette.AMBER, bold = true), kit.place(top = 12))
        lines.addView(kit.text(sleep.detail, 13, Palette.MUTED), kit.place(top = 4))
        page.addView(kit.scroll(lines), kit.place(height = 0, weight = 1f, top = 10))
        page.addView(kit.button("Back", primary = false) { app.closeOverlay() }, kit.place(top = 8))
        return page
    }

    private fun explanation() = "It used ${sleep.milliamps} mA on average. " + when (sleep.grade) {
        Sleep.Grade.GOOD -> "That's healthy: nothing to fix."
        Sleep.Grade.FAIR -> "That's a little high. Something woke it more often than it should."
        Sleep.Grade.POOR -> "That's too much. The details below show what kept it awake."
        Sleep.Grade.SHORT -> "It was too short to judge. Leave it for an hour or more."
    }
}

class GamesPage(app: MainActivity) : ListPage(app) {
    override fun refresh(status: Status?) {
        heading.say("Your games")
        val keys = LinkedHashSet<String>()
        status?.let { keys += it.measured.keys; keys += it.chosen.keys; keys += it.seen.keys }
        note.say(
            if (keys.isEmpty()) "Play something and it'll show up here."
            else "Pick one to change its setting."
        )
        if (status == null) return
        fill(listOf(keys, status.chosen, status.measured, status.seen)) {
            keys.sortedBy { Names.game(it).lowercase() }.map { key ->
                val profile = status.chosen[key] ?: status.measured[key] ?: status.seen[key]
                val reason = when {
                    key in status.chosen -> "You chose this"
                    key in status.measured -> "Picked by your battery test"
                    else -> "Automatic"
                }
                kit.row(Names.game(key), reason, kit.text(Names.profile(profile), 15, Palette.AMBER, bold = true)) {
                    app.openOverlay(ChooseProfile(app, key, status.chosen[key]))
                }
            }
        }
    }
}

class ChooseProfile(app: MainActivity, private val key: String, private val current: String?) : Page(app) {
    override fun build(): View {
        val page = kit.column(8)
        val top = kit.line()
        top.addView(kit.text(Names.game(key), 18, bold = true), kit.place(width = 0, weight = 1f, left = 4))
        top.addView(kit.backLink { app.goBack() }, kit.place(width = FIT))
        page.addView(top)
        for ((id, title, detail) in OPTIONS) page.addView(
            kit.row(title, detail, if (id == (current ?: "auto")) kit.text("In use", 14, Palette.AMBER, true) else null) {
                app.send("rule $key $id")
                app.closeOverlay()
            }, kit.place(top = 5)
        )
        return page
    }

    private companion object {
        val OPTIONS = listOf(
            Triple("auto", "Automatic", "PowerPlan decides, and tests can change it"),
            Triple("light", "Light", "Longest play. Game Boy, GBA, SNES, arcade"),
            Triple("light2", "Light+", "Faster, still without the big cores"),
            Triple("mid", "Medium", "Adds the big cores. N64, DS"),
            Triple("heavy", "Full", "No limits. PSP, Dreamcast, PS2"),
        )
    }
}

class SettingsPage(app: MainActivity) : ListPage(app) {
    private val toggles = HashMap<String, Toggle>()
    private val changed = HashMap<String, Long>()

    override fun refresh(status: Status?) {
        heading.say("Settings")
        note.say("The defaults suit most people.")
        fill("rows") {
            SWITCHES.map { (name, title, detail) -> switch(name, title, detail) } + listOf(
                kit.row("Quick Settings tile", "Shows that it's saving, wherever you are") { SaverTile.offer(app) },
                kit.row("Check everything works", "Tests each control PowerPlan uses") { app.openOverlay(CheckPage(app)) },
                kit.row("Share a report", "For asking someone for help") { app.openOverlay(ReportPage(app)) },
                kit.row("Run setup again", "Version ${BuildConfig.VERSION_NAME}") { app.openOverlay(SetupPage(app)) },
            )
        }
        if (status != null) for ((name, toggle) in toggles) {
            if (System.currentTimeMillis() - (changed[name] ?: 0) > 6000) toggle.on = status.on(name)
        }
    }

    private fun switch(name: String, title: String, detail: String): View {
        val toggle = Toggle(kit)
        toggles[name] = toggle
        return kit.row(title, detail, toggle) {
            toggle.on = !toggle.on
            changed[name] = System.currentTimeMillis()
            app.send("cfg $name ${if (toggle.on) 1 else 0}")
        }
    }

    private companion object {
        val SWITCHES = listOf(
            Triple("WIFI_OFF_IN_GAMES", "Wi-Fi off while playing", "Back on when you leave the game"),
            Triple("AUTO_BUMP", "Help games that struggle", "Gives more power if one can't keep up"),
            Triple("BIG_CORES_OFF", "Big cores off in light games", "The biggest saving for 2D systems"),
            Triple("WIFI_OFF_IN_SLEEP", "Wi-Fi off in sleep", "Back on when you wake it"),
            Triple("BT_OFF_IN_SLEEP", "Bluetooth off in sleep", "Back on when you wake it"),
            Triple("SCAN_OFF_IN_SLEEP", "No scanning in sleep", "Stops background Wi-Fi searches"),
            Triple("FORCE_DOZE", "Deep sleep right away", "Alarms and messages may arrive late"),
        )
    }
}

/** The engine's own check: it changes each control, reads it back and restores it. */
class CheckPage(app: MainActivity) : Page(app) {
    private val list = kit.column()
    private val title = kit.text("Checking…", 18, bold = true)
    private var done = false

    override fun build(): View {
        Mailbox.discard(app, "selftest")
        app.send("selftest")
        val page = kit.column(12)
        page.addView(title)
        page.addView(kit.scroll(list), kit.place(height = 0, weight = 1f, top = 8))
        page.addView(kit.button("Back", primary = false) { app.closeOverlay() }, kit.place(top = 8))
        return page
    }

    override fun refresh(status: Status?) {
        if (done) return
        val text = Mailbox.read(app, "selftest")
        if (text == null) {
            if (!app.engineAlive() && !app.stillChecking()) title.say("PowerPlan isn't running")
            return
        }
        done = true
        val results = Root.results(text) + mapOf("boot" to if (status?.startsAtBoot == true) "ok" else "none", "engine" to "ok")
        title.say(if (Checks.problems(results).isEmpty()) "Everything works" else "Some things need attention")
        Checks.fill(kit, list, results)
    }
}

class ReportPage(app: MainActivity) : Page(app) {
    private val title = kit.text("Writing the report…", 18, bold = true)
    private var done = false

    override fun build(): View {
        Mailbox.discard(app, "report")
        app.send("report")
        val page = kit.column(12)
        page.addView(title)
        page.addView(kit.text(
            "It lists clocks, battery use, sleep history and which emulators you've used. It has no account details, " +
                "file names or save data. You choose who gets it.", 15, Palette.MUTED
        ), kit.place(height = 0, weight = 1f, top = 8))
        page.addView(kit.button("Back", primary = false) { app.closeOverlay() }, kit.place(top = 8))
        return page
    }

    override fun refresh(status: Status?) {
        if (done) return
        val text = Mailbox.read(app, "report") ?: run {
            if (app.engineAlive() || app.stillChecking()) return
            // Nobody is there to write one, so send what it last said.
            "PowerPlan ${BuildConfig.VERSION_NAME}: the engine did not answer.\n\nLast status:\n${Mailbox.read(app, "status")}"
        }
        done = true
        title.say("The report is ready")
        app.share(text)
    }
}

/** Turns the engine's check results into lines anyone can read. */
object Checks {
    private val LINES = listOf(
        Triple("chip", "Right chip", "This isn't the chip PowerPlan is made for"),
        Triple("cpu", "Processor", "Can't change the processor speed"),
        Triple("gpu", "Graphics", "Can't change the graphics speed"),
        Triple("cores", "Big cores", "Can't turn the big cores off"),
        Triple("ram", "Memory", "Can't reach the memory speed"),
        Triple("gauge", "Battery meter", "No battery reading, so tests won't work"),
        Triple("doze", "Deep sleep", "Can't start deep sleep"),
        Triple("radio", "Wireless", "Can't switch Wi-Fi or Bluetooth"),
        Triple("engine", "Running", "PowerPlan didn't start"),
        Triple("boot", "Starts itself", "Needs Shizuku started after each restart"),
    )

    private fun fine(value: String?) = value == "ok" || value == "auto"

    fun problems(results: Map<String, String>) = LINES.map { it.first }.filter { !fine(results[it]) }

    /** Problems first and in full, then what works, two to a line so that everything fits the screen. */
    fun fill(kit: Kit, list: LinearLayout, results: Map<String, String>) {
        list.removeAllViews()
        val (good, bad) = LINES.partition { fine(results[it.first]) }
        for (line in bad) list.addView(item(kit, "!", Palette.BAD, line.third), kit.place(top = 5))
        for (pair in good.chunked(2)) {
            val line = kit.line()
            for (index in 0..1) line.addView(
                pair.getOrNull(index)?.let { item(kit, "✓", Palette.GOOD, it.second) } ?: View(kit.context),
                kit.place(width = 0, height = FIT, weight = 1f),
            )
            list.addView(line, kit.place(top = 7))
        }
    }

    private fun item(kit: Kit, mark: String, color: Int, words: String): View {
        val line = kit.line()
        line.addView(kit.text(mark, 16, color, bold = true).apply { gravity = Gravity.CENTER }, kit.place(width = kit.px(22)))
        line.addView(kit.text(words, 15), kit.place(width = 0, weight = 1f, left = 4))
        return line
    }
}
