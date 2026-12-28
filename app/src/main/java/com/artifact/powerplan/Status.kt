package com.artifact.powerplan

/** One measured setting from a battery test. */
data class Reading(val profile: String, val milliamps: Int, val hours: Float, val fps: Float?, val busy: Int?)

/** One finished battery test. */
data class Test(
    val date: String,
    val game: String,
    val readings: List<Reading>,
    val best: String?,
    val wifi: String?,
    val warning: String?,
)

/** One sleep long enough to be recorded. */
data class Sleep(
    val woke: String,
    val duration: String,
    val minutes: Int,
    val milliampHours: Int?,
    val milliamps: Float,
    val wakes: Int?,
    val verdict: String,
    val detail: String,
) {
    enum class Grade { GOOD, FAIR, POOR, SHORT }

    val grade: Grade
        get() = when {
            verdict.startsWith("too short") -> Grade.SHORT
            verdict.startsWith("good") || verdict.startsWith("fine") -> Grade.GOOD
            verdict.startsWith("higher") -> Grade.FAIR
            else -> Grade.POOR
        }
}

/** Something the engine did, in plain words. */
data class Event(val day: String, val time: String, val text: String)

/** What to say about a charger that is stronger than the 5 V, 2 A the Rotate is rated for. */
object Charger {
    /** A title and a line under it, or null when all is well. */
    fun warning(kind: String?, peak: Int): Pair<String, String>? = when (kind) {
        "power" -> "Charger is over 10 W" to "Reached about %.1f W. Use a 5 V, 2 A charger".format(peak / 1000f)
        "voltage" -> "Charger voltage is too high" to "It supplies %.1f V. Use a 5 V, 2 A charger".format(peak / 1000f)
        else -> null
    }
}

/** What the engine last wrote to its status file. Pure text parsing, so it is tested without a device. */
class Status(
    val values: Map<String, String>,
    val sleeps: List<Sleep>,
    val tests: List<Test>,
    /** Key such as "core:mgba" to profile, for rules the player set. */
    val chosen: Map<String, String>,
    /** The same, for profiles a battery test picked. */
    val measured: Map<String, String>,
    /** Every game the engine has met, with the profile it started in. */
    val seen: Map<String, String>,
    /** What it did lately, newest first. */
    val events: List<Event>,
) {
    val running get() = values["running"] == "1"
    val mode get() = values["mode"] ?: "auto"
    val saving get() = mode != "off"
    val charging get() = values["charging"] == "1"
    val percent get() = values["pct"]?.toIntOrNull() ?: 0
    val milliamps get() = values["ma"]?.toIntOrNull() ?: 0

    /** Roughly what the charger supplies, in watts. Worked out by the engine, because nothing in the Rotate measures it. */
    val inputWatts get() = number("input_mw") / 1000f

    /** Set once a charger went past what the Rotate is rated for, until it is unplugged. */
    val chargerWarning get() = Charger.warning(values["input_high"], number("input_peak"))?.takeIf { charging }
    val testStage get() = values["test"].orEmpty()
    /** A battery test is trying its settings right now, rather than waiting for a game. */
    val measuring get() = testStage.startsWith("measuring ")
    val version get() = values["version"].orEmpty()
    val startsAtBoot get() = values["boot"] == "ok"

    /** The game on screen and its profile, or null in menus. */
    val playing: Pair<String, String>?
        get() = values["active"]?.split(' ')?.takeIf { it.size == 2 && it[0] in PROFILES && it[1] in seen }?.let { it[1] to it[0] }
    val cutOut get() = (values["strikes"]?.toIntOrNull() ?: 0) >= 3
    val uptime get() = values["uptime"]?.toLongOrNull() ?: -1L
    val capacity get() = number("BATTERY_MAH", 1900)

    fun number(name: String, fallback: Int = 0) = values[name]?.toIntOrNull() ?: fallback
    fun on(name: String) = number(name) == 1

    /** Hours left at the current charge, judged by the last test's chosen setting. */
    fun hoursLeft(): Pair<Float, Test>? {
        val test = tests.firstOrNull { it.readings.isNotEmpty() } ?: return null
        val reading = test.readings.firstOrNull { it.profile == test.best }
            ?: test.readings.minByOrNull { it.milliamps } ?: return null
        if (reading.milliamps <= 0) return null
        return capacity * percent / 100f / reading.milliamps to test
    }

    companion object {
        val PROFILES = listOf("light", "light2", "mid", "heavy")

        fun parse(text: String): Status {
            val values = LinkedHashMap<String, String>()
            val sections = HashMap<String, MutableList<String>>()
            var section: MutableList<String>? = null
            for (line in text.lineSequence()) {
                val name = Regex("""^\[([a-z]+)]$""").find(line)?.groupValues?.get(1)
                when {
                    name != null -> section = sections.getOrPut(name) { mutableListOf() }
                    section != null -> section.add(line)
                    '=' in line -> values[line.substringBefore('=')] = line.substringAfter('=').trim()
                }
            }
            val chosen = LinkedHashMap<String, String>()
            val measured = LinkedHashMap<String, String>()
            for (line in sections["rules"].orEmpty()) {
                val part = line.trim().split(Regex("""\s+"""))
                if (part.size < 3) continue
                if (part[0] == "mine") chosen[part[1]] = part[2] else measured[part[1]] = part[2]
            }
            val seen = LinkedHashMap<String, String>()
            for (line in sections["seen"].orEmpty()) {
                val key = line.substringBefore(" -> ").trim()
                val profile = line.substringAfter(" -> ", "").trim()
                if (profile in PROFILES && key !in seen) seen[key] = profile
            }
            return Status(
                values, sections["sleep"].orEmpty().mapNotNull(::sleep).reversed(),
                tests(sections["test"].orEmpty()), chosen, measured, seen,
                sections["events"].orEmpty().mapNotNull { event(it, seen.keys) }.reversed(),
            )
        }

        private val STAMP = Regex("""^(\d\d-\d\d) (\d\d:\d\d):\d\d (.+)$""")

        private fun event(line: String, games: Set<String>): Event? {
            val (day, time, what) = STAMP.find(line)?.destructured ?: return null
            val key = what.substringBefore(' ').trimEnd(':')
            val text = when {
                " -> " in what && key !in games -> return null // a permission box or a menu
                " -> " in what -> "${Names.game(key)}: ${Names.profile(what.substringAfter(" -> ").substringBefore(' '))} setting"
                what.endsWith(" off while playing") -> what.substringAfterLast(": ")
                what.startsWith("Wi-Fi") && what.endsWith(" back on") -> what
                what.startsWith("sleep: off: ") -> "Asleep: ${what.substringAfter("off: ")} off"
                what.startsWith("sleep: on: ") -> "Awake: ${what.substringAfter("on: ")} back on"
                what.startsWith("start ") -> "PowerPlan started"
                what.startsWith("off: ") -> "Saving turned off"
                what.startsWith("on: ") -> "Saving turned on"
                what.endsWith("stepping up") -> "${Names.game(key)} got more power"
                what.startsWith("charger: about") -> "Charger went over 10 W"
                what.startsWith("charger: ") -> "Charger voltage was too high"
                what == "test: finished" -> "Battery test finished"
                else -> return null
            }
            return Event(day, time, text)
        }

        private fun sleep(line: String): Sleep? {
            val part = line.split('|').map { it.trim() }
            if (part.size < 6) return null
            val time = Regex("""^(\d+)h(\d+)m$""").find(part[1]) ?: return null
            val minutes = time.groupValues[1].toInt() * 60 + time.groupValues[2].toInt()
            val verdict = part.drop(4).firstOrNull { p ->
                listOf("good", "fine", "too short", "higher", "kept", "NOT").any { p.startsWith(it) }
            } ?: return null
            return Sleep(
                woke = part[0],
                duration = "${time.groupValues[1]} h ${time.groupValues[2]} min",
                minutes = minutes,
                milliampHours = part[2].substringBefore(' ').toIntOrNull(),
                milliamps = part[3].substringBefore(' ').toFloatOrNull() ?: return null,
                wakes = Regex("""woke (\d+)x""").find(line)?.groupValues?.get(1)?.toIntOrNull(),
                verdict = verdict,
                detail = part.drop(4).joinToString("\n"),
            )
        }

        private val HEADER = Regex("""^(\d{4}-\d\d-\d\d \d\d:\d\d)\s+(\S.*)$""")
        private val READING = Regex("""^(heavy|mid|light2|light)\s+(\d+) mA\s+([\d.]+) h\s+(\S+) fps\s+busy (\S+)$""")

        private fun tests(lines: List<String>): List<Test> {
            val result = mutableListOf<Test>()
            for (raw in lines) {
                val line = raw.trim()
                val header = HEADER.find(line)
                if (header != null) {
                    result += Test(header.groupValues[1], header.groupValues[2], emptyList(), null, null, null)
                    continue
                }
                val last = result.lastOrNull() ?: continue
                val reading = READING.find(line)
                result[result.lastIndex] = when {
                    reading != null -> {
                        val (profile, ma, hours, fps, busy) = reading.destructured
                        last.copy(readings = last.readings + Reading(
                            profile, ma.toInt(), hours.toFloatOrNull() ?: 0f, fps.toFloatOrNull(),
                            busy.trimEnd('%').toIntOrNull(),
                        ))
                    }
                    line.startsWith("Best for this game: ") -> last.copy(best = line.substringAfter(": "))
                    line.startsWith("wifi ") -> last.copy(wifi = line.substringAfter(' '))
                    line.startsWith("WARNING: ") -> last.copy(warning = line.substringAfter(": "))
                    else -> last
                }
            }
            return result.filter { it.readings.isNotEmpty() }
        }
    }
}

/** Plain names for what the engine calls things. */
object Names {
    fun profile(id: String?) = when (id) {
        "light" -> "Light"
        "light2" -> "Light+"
        "mid" -> "Medium"
        "heavy" -> "Full"
        else -> "Automatic"
    }

    private val CORES = mapOf(
        "mgba" to "mGBA", "gambatte" to "Gambatte", "sameboy" to "SameBoy", "gpsp" to "gpSP", "vbam" to "VBA-M",
        "vba_next" to "VBA Next", "fceumm" to "FCEUmm", "nestopia" to "Nestopia", "mesen" to "Mesen",
        "snes9x" to "Snes9x", "bsnes" to "bsnes", "genesis_plus_gx" to "Genesis Plus GX", "picodrive" to "PicoDrive",
        "fbneo" to "FinalBurn Neo", "pcsx_rearmed" to "PCSX ReARMed", "swanstation" to "SwanStation",
        "mupen64plus_next" to "Mupen64Plus", "melonds" to "melonDS", "melondsds" to "melonDS DS",
        "flycast" to "Flycast", "ppsspp" to "PPSSPP", "yabasanshiro" to "YabaSanshiro", "dolphin" to "Dolphin",
    )
    private val APPS = mapOf(
        "org.ppsspp.ppsspp" to "PPSSPP", "org.ppsspp.ppssppgold" to "PPSSPP Gold", "com.dsemu.drastic" to "DraStic",
        "com.flycast.emulator" to "Flycast", "org.dolphinemu.dolphinemu" to "Dolphin",
        "com.github.stenzek.duckstation" to "DuckStation", "xyz.aethersx2.android" to "AetherSX2",
    )

    fun game(key: String): String {
        val id = key.substringAfter(':')
        if (key.startsWith("core:")) return CORES[id] ?: id.replace('_', ' ')
        return APPS[id] ?: id.substringAfterLast('.')
    }
}
