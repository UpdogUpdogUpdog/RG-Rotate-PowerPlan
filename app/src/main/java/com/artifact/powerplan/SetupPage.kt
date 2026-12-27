package com.artifact.powerplan

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import rikka.shizuku.Shizuku

/**
 * First-run setup for someone who has never heard of root. One short instruction and one obvious button
 * per screen, and it moves on by itself as soon as it sees that a step is done.
 */
class SetupPage(app: MainActivity, private val preview: Stage? = null) : Page(app) {
    enum class Stage {
        WELCOME, LOOKING, MAGISK, NO_ROOT, INSTALL, WIFI, DEVELOPER, WIRELESS, START, ALLOW, CONNECTING, NOT_ENOUGH, QUESTION, WORKING, DONE,
    }

    private val step = kit.text("", 13, Palette.AMBER, bold = true)
    private val top = kit.line()
    private val back = kit.backLink { app.goBack() }
    private val title = kit.text("", 23, bold = true)
    private val words = kit.text("", 16, Palette.TEXT)
    private val extra = kit.column()
    private val buttons = kit.column()
    private var stage = Stage.WELCOME
    private var viaShizuku = false
    private var shell: RootShell? = null
    private var results: Map<String, String> = emptyMap()
    private var installing = false
    private var magisk = Magisk.State.ABSENT
    private var atMagisk = false
    private var blockedBefore = false
    private var receiver: BroadcastReceiver? = null

    override fun build(): View {
        val page = kit.column(14)
        top.addView(step, kit.place(width = 0, weight = 1f))
        top.addView(back, kit.place(width = ViewGroup.LayoutParams.WRAP_CONTENT))
        page.addView(top)
        page.addView(title, kit.place(top = 2))
        page.addView(words, kit.place(top = 8))
        page.addView(kit.scroll(extra), kit.place(height = 0, weight = 1f, top = 8))
        page.addView(buttons)
        go(preview ?: Stage.WELCOME)
        return page
    }

    override fun refresh(status: Status?) {
        if (!viaShizuku || preview != null || installing) return
        val next = when (ShizukuSetup.next(app)) {
            ShizukuSetup.Step.INSTALL -> Stage.INSTALL
            ShizukuSetup.Step.WIFI -> Stage.WIFI
            ShizukuSetup.Step.DEVELOPER -> Stage.DEVELOPER
            ShizukuSetup.Step.WIRELESS -> Stage.WIRELESS
            ShizukuSetup.Step.START -> Stage.START
            ShizukuSetup.Step.ALLOW -> Stage.ALLOW
            ShizukuSetup.Step.DONE -> Stage.CONNECTING
        }
        if (stage in GUIDED && next != stage) go(next)
    }

    /** Back from switching PowerPlan on in Magisk: look again without being told to. */
    override fun returned() {
        if (!atMagisk || stage != Stage.MAGISK) return
        atMagisk = false
        lookForRoot()
    }

    override fun back(): Boolean {
        if (stage == Stage.WELCOME || stage == Stage.DONE || stage == Stage.WORKING) return stage == Stage.WORKING
        viaShizuku = false
        go(if (stage == Stage.NO_ROOT || stage == Stage.MAGISK) Stage.WELCOME else Stage.NO_ROOT)
        return true
    }

    private fun say(heading: String, text: String) {
        title.text = heading
        words.text = text
    }

    private fun button(label: String, primary: Boolean = true, action: () -> Unit) {
        buttons.addView(kit.button(label, primary, action), kit.place(top = 6))
    }

    private fun go(next: Stage) {
        stage = next
        extra.removeAllViews()
        buttons.removeAllViews()
        val number = GUIDED.indexOf(next)
        step.text = if (number in 0..5) "STEP ${number + 1} OF 6" else ""
        val waiting = next in listOf(Stage.LOOKING, Stage.CONNECTING, Stage.WORKING)
        back.visibility = if (next == Stage.DONE || next == Stage.WORKING || (next == Stage.WELCOME && !Prefs.isSetUp(app))) View.INVISIBLE else View.VISIBLE
        top.visibility = if (back.visibility == View.VISIBLE || step.text.isNotEmpty()) View.VISIBLE else View.GONE
        if (waiting) extra.addView(ProgressBar(app), kit.place(height = kit.px(40), top = 20))
        when (next) {
            Stage.WELCOME -> {
                say("Play longer on every charge", "PowerPlan gives each game only the power it needs, and makes sure your Rotate really sleeps when you put it down.\n\nSetup takes about 5 minutes. You can undo all of it by uninstalling the app.")
                button("Set up") { lookForRoot() }
                if (preview == null) warnAboutMagisk()
            }
            Stage.LOOKING -> say("Looking for access…", "If a box asks whether PowerPlan can have superuser rights, choose Grant before its timer runs out.")
            Stage.MAGISK -> {
                say(
                    if (blockedBefore) "Still blocked by Magisk" else "Magisk is blocking PowerPlan",
                    "Magisk says no by itself when nobody answers in time, and then it stops asking.\n\n" +
                        "Open Magisk and switch PowerPlan on in its Superuser list. Then come back here.",
                )
                blockedBefore = true
                button("Open Magisk") {
                    atMagisk = true
                    Magisk.open(app)
                }
                val pair = kit.line()
                pair.addView(kit.button("Try again", primary = false) { lookForRoot() }, kit.place(width = 0, weight = 1f))
                pair.addView(kit.button("Use Shizuku", primary = false) { go(Stage.NO_ROOT) }, kit.place(width = 0, weight = 1f, left = 6))
                buttons.addView(pair, kit.place(top = 6))
            }
            Stage.NO_ROOT -> {
                say("One door to open", "PowerPlan needs deep access to change your Rotate's speed. GammaOS allows that, but only through a helper app.\n\nShizuku is free and doesn't need a computer. PowerPlan walks you through it.")
                button("Set up Shizuku") {
                    viaShizuku = true
                    go(Stage.INSTALL)
                    refresh(app.status)
                }
                button("I already have root: try again", primary = false) { lookForRoot(insist = true) }
                when (magisk) {
                    Magisk.State.APP_ONLY -> note("The Magisk app is installed, but Magisk itself isn't active, so it can't give access.")
                    Magisk.State.NO_APP -> note("Hidden your Magisk app? Choose \"I already have root\".", Palette.MUTED)
                    else -> Unit
                }
            }
            Stage.INSTALL -> {
                say("Install Shizuku", "PowerPlan downloads it straight from its developers and checks that it's genuine. Your Rotate will ask you to confirm.")
                button("Download and install") { fetchShizuku() }
            }
            Stage.WIFI -> {
                say("Connect to Wi-Fi", "The next steps need Wi-Fi, even though nothing goes over the internet. It's only for setup.")
                button("Open Wi-Fi settings") { ShizukuSetup.openWifi(app) }
            }
            Stage.DEVELOPER -> {
                say("Unlock the hidden settings", "On the next screen, scroll to the bottom and tap Build number 7 times. Then come back here.")
                button("Open About device") { ShizukuSetup.openAbout(app) }
            }
            Stage.WIRELESS -> {
                say("Turn on Wireless debugging", "Find Wireless debugging in the list and switch it on. If it asks, tick Always allow on this network and tap Allow.")
                button("Open the setting") { ShizukuSetup.openWireless(app) }
            }
            Stage.START -> {
                say("Start Shizuku", "")
                words.visibility = View.GONE
                listOf(
                    "In Shizuku, tap Pairing. Allow notifications if it asks.",
                    "Open Wireless debugging and tap Pair device with pairing code.",
                    "Pull down the notifications and type that code into Shizuku's.",
                    "Go back to Shizuku and tap Start.",
                ).forEachIndexed { index, line -> extra.addView(numbered(index + 1, line), kit.place(top = 5)) }
                // Side by side, so that all four lines stay on screen.
                val pair = kit.line()
                pair.addView(kit.button("Shizuku") { ShizukuSetup.open(app) }, kit.place(width = 0, weight = 1f))
                pair.addView(
                    kit.button("Wireless debugging", primary = false) { ShizukuSetup.openWireless(app) },
                    kit.place(width = 0, weight = 1.6f, left = 6),
                )
                buttons.addView(pair, kit.place(top = 6))
            }
            Stage.ALLOW -> {
                val refused = preview == null && Root.shizukuState() == Root.Bridge.REFUSED
                if (refused) {
                    say("Let PowerPlan in", "Shizuku is blocking PowerPlan. Open Shizuku, tap Authorized applications and switch PowerPlan on.")
                    button("Open Shizuku") { ShizukuSetup.open(app) }
                } else {
                    say("Let PowerPlan in", "Shizuku is running. It'll ask if PowerPlan may use it. Choose Allow all the time.")
                    button("Ask Shizuku") { runCatching { Shizuku.requestPermission(1) } }
                }
            }
            Stage.CONNECTING -> {
                say("Checking the access…", "Making sure Shizuku can do what PowerPlan needs.")
                if (preview == null) connectShizuku()
            }
            Stage.NOT_ENOUGH -> {
                say("Almost: Shizuku needs root", "Shizuku works, but without the full access GammaOS can give it. Open Developer options and turn on Rooted debugging if it's there. Then stop Shizuku, start it again and try again.")
                button("Try again") { go(Stage.CONNECTING) }
                button("Open Developer options", primary = false) { ShizukuSetup.openWireless(app) }
            }
            Stage.QUESTION -> {
                say("Do your games need Wi-Fi?", "Turning Wi-Fi off while you play saves power. It comes back when you leave the game.\n\nKeep it on if you play online or use RetroAchievements without an offline helper.")
                button("No, turn it off while I play") { install(wifiOff = true) }
                button("Yes, keep it on", primary = false) { install(wifiOff = false) }
            }
            Stage.WORKING -> say("Setting up…", "This takes about 20 seconds. The screen may flicker while PowerPlan tests each control.")
            Stage.DONE -> showResult()
        }
        if (next != Stage.START) words.visibility = View.VISIBLE
        if (!buttons.isInTouchMode) buttons.post { buttons.getFocusables(View.FOCUS_FORWARD).firstOrNull()?.requestFocus() }
    }

    private fun note(text: String, color: Int = Palette.AMBER) = extra.addView(kit.text(text, 14, color), kit.place(top = 2))

    /** Said before the prompt appears, because the prompt itself covers the screen and is on a timer. */
    private fun warnAboutMagisk() = Root.worker.execute {
        magisk = Magisk.state(app)
        app.runOnUiThread {
            if (stage == Stage.WELCOME && magisk == Magisk.State.ACTIVE && extra.childCount == 0) {
                note("Next, Magisk asks about superuser rights. Choose Grant before its timer runs out.")
            }
        }
    }

    private fun numbered(number: Int, text: String): View {
        val line = kit.line().apply { gravity = Gravity.TOP }
        line.addView(kit.text("$number", 16, Palette.AMBER, bold = true), kit.place(width = kit.px(20)))
        line.addView(kit.text(text, 15), kit.place(width = 0, weight = 1f))
        return line
    }

    /** Without its app Magisk cannot ask anyone, and a request would only make it install one. So insist first. */
    private fun lookForRoot(insist: Boolean = false) {
        go(Stage.LOOKING)
        if (preview != null) return
        Root.worker.execute {
            magisk = Magisk.state(app)
            val found = if (magisk == Magisk.State.NO_APP && !insist) null else Root.viaSu()
            app.runOnUiThread {
                shell = found
                go(
                    when {
                        found != null -> Stage.QUESTION
                        magisk == Magisk.State.ACTIVE -> Stage.MAGISK
                        else -> Stage.NO_ROOT
                    }
                )
            }
        }
    }

    private fun connectShizuku() = Root.worker.execute {
        val found = Root.viaShizuku()
        app.runOnUiThread {
            shell = found.shell
            go(if (found.shell != null) Stage.QUESTION else Stage.NOT_ENOUGH)
        }
    }

    private fun fetchShizuku() {
        if (installing || preview != null) return
        installing = true
        val button = buttons.getChildAt(0) as TextView
        button.text = "Downloading…"
        val action = "${app.packageName}.SHIZUKU_INSTALLED"
        listen(action)
        val callback = PendingIntent.getBroadcast(
            app, 0, Intent(action).setPackage(app.packageName),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        Root.worker.execute {
            val problem = runCatching {
                val file = ShizukuSetup.download(app) { percent -> app.runOnUiThread { button.text = "Downloading $percent%" } }
                ShizukuSetup.install(app, file, callback)
            }.exceptionOrNull()
            app.runOnUiThread {
                installing = false
                if (problem != null && stage == Stage.INSTALL) {
                    go(Stage.INSTALL)
                    words.text = when (problem) {
                        is SecurityException -> "The file wasn't the real Shizuku, so PowerPlan deleted it. Try again on a network you trust."
                        else -> "The download didn't finish. Check that you're connected to the internet, then try again."
                    }
                }
            }
        }
    }

    /** Android answers the install request here, first with a screen for the player to confirm. */
    private fun listen(action: String) {
        if (receiver != null) return
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)?.let {
                        app.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                } else if (stage == Stage.INSTALL) {
                    go(Stage.INSTALL)
                    if (status != PackageInstaller.STATUS_SUCCESS) words.text = "Shizuku wasn't installed. Try again when you're ready."
                }
            }
        }
        app.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
    }

    private fun install(wifiOff: Boolean) {
        val root = shell
        go(Stage.WORKING)
        if (root == null) return
        Root.worker.execute {
            val found = Root.install(app, root)
            if (found["engine"] == "ok") {
                Mailbox.send(app, "cfg WIFI_OFF_IN_GAMES ${if (wifiOff) 1 else 0}")
                Mailbox.send(app, "set auto")
                Prefs.setUp(app, true)
            }
            app.runOnUiThread {
                results = found
                go(Stage.DONE)
            }
        }
    }

    fun previewResults(sample: Map<String, String>) {
        results = sample
        go(Stage.DONE)
    }

    private fun showResult() {
        val broken = Checks.problems(results)
        fun finish() {
            app.openTab(0)
            if (results["boot"] != "ok") app.askToNotify() // for the reminder to start Shizuku after a restart
            else app.offerTileOnce()
        }
        when {
            results["chip"] == "other" -> {
                say("Not made for this device", "PowerPlan only works with the T618 chip in the RG Rotate, so it hasn't changed anything. You can uninstall it now.")
                button("Close") { app.finish() }
                return
            }
            results["engine"] != "ok" -> {
                say("PowerPlan couldn't start", "Nothing on your Rotate was changed for good. Try again, or share a report so someone can help.")
                button("Try again") { lookForRoot() }
            }
            results["boot"] != "ok" -> {
                say("You're set", "One thing to remember: after a restart, open Shizuku and tap Start. PowerPlan does the rest.")
                button("Done") { finish() }
            }
            else -> {
                say(
                    if (broken.isEmpty()) "You're set" else "Running, with limits",
                    when {
                        results["old"] == "removed" -> "Rotate Battery is off and its settings are undone. PowerPlan kept what it learned. Restart once to clear it from Magisk's list."
                        viaShizuku -> "PowerPlan now starts by itself. You don't need Shizuku any more, and you can turn Wireless debugging off."
                        else -> "PowerPlan now starts by itself whenever your Rotate does."
                    },
                )
                button("Done") { finish() }
            }
        }
        Checks.fill(kit, extra as LinearLayout, results)
    }

    private companion object {
        val GUIDED = listOf(Stage.INSTALL, Stage.WIFI, Stage.DEVELOPER, Stage.WIRELESS, Stage.START, Stage.ALLOW, Stage.CONNECTING)
    }
}
