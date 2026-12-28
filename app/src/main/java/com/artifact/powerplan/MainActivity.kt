package com.artifact.powerplan

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.min

/** A page fills the space between the tabs and the button hints. */
abstract class Page(val app: MainActivity) {
    protected val kit get() = app.kit
    abstract fun build(): View
    open fun refresh(status: Status?) {}

    /** The player came back from another app. */
    open fun returned() {}

    /** True when the page dealt with B itself. */
    open fun back(): Boolean = false
}

class MainActivity : Activity() {
    lateinit var kit: Kit
        private set
    private lateinit var tabs: LinearLayout
    private lateinit var body: FrameLayout
    private lateinit var hints: TextView
    private val clock = Handler(Looper.getMainLooper())
    private var tab = 0
    private var page: Page? = null
    private var overlay: Page? = null
    private var asked = 0
    private var checkedEngine = false
    private var askedToNotify = false
    @Volatile private var patience = 0L
    private var demo: String? = null
    var status: Status? = null
        private set

    private val names = listOf("Now", "Test", "Sleep", "Games", "Settings")

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        demo = if (BuildConfig.DEBUG) intent.getStringExtra("demo") else null
        build()
        when {
            demo != null -> Demo.open(this, demo!!)
            Prefs.isSetUp(this) -> openTab(0)
            else -> openOverlay(SetupPage(this))
        }
    }

    private fun build() {
        val bounds = windowManager.currentWindowMetrics.bounds
        kit = Kit(this, min(bounds.width(), bounds.height()) / 360f)
        val root = kit.column()
        tabs = kit.line().apply { setPadding(kit.px(8), kit.px(4), kit.px(8), 0) }
        body = FrameLayout(this)
        hints = kit.text("", 12, Palette.MUTED).apply { gravity = Gravity.CENTER }
        root.addView(tabs, kit.place(height = kit.px(46)))
        root.addView(body, kit.place(height = 0, weight = 1f))
        root.addView(hints, kit.place(height = kit.px(22)))
        setContentView(root)
        names.forEachIndexed { index, name ->
            tabs.addView(kit.text(name, 15, bold = true).apply {
                gravity = Gravity.CENTER
                isClickable = true
                isFocusable = false // the shoulder buttons do this, so the D-pad stays inside the page
                setOnClickListener { openTab(index) }
            }, kit.place(width = 0, height = LinearLayout.LayoutParams.MATCH_PARENT, weight = 1f))
        }
        hideBars()
    }

    private fun hideBars() {
        window.setDecorFitsSystemWindows(false)
        window.decorView.windowInsetsController?.apply {
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsets.Type.systemBars())
        }
    }

    override fun onWindowFocusChanged(focused: Boolean) {
        super.onWindowFocusChanged(focused)
        if (focused) hideBars()
    }

    fun openTab(index: Int) {
        tab = (index + names.size) % names.size
        overlay = null
        show(
            when (tab) {
                0 -> NowPage(this)
                1 -> TestPage(this)
                2 -> SleepPage(this)
                3 -> GamesPage(this)
                else -> SettingsPage(this)
            }
        )
    }

    /** Covers the current page until B is pressed. */
    fun openOverlay(next: Page) {
        overlay = next
        show(next)
    }

    fun closeOverlay() = openTab(tab)

    private fun show(next: Page) {
        page = next
        tabs.visibility = if (overlay == null) View.VISIBLE else View.GONE
        for (index in 0 until tabs.childCount) (tabs.getChildAt(index) as TextView).apply {
            setTextColor(if (index == tab) Palette.INK else Palette.MUTED)
            background = if (index == tab) kit.plate(Palette.AMBER) else null
            isSelected = index == tab
        }
        hints.text = if (overlay == null) "L1 R1  Switch tab      A  Select      B  Exit" else "A  Select      B  Back"
        val view = next.build()
        body.removeAllViews()
        body.addView(view)
        next.refresh(status)
        if (!view.isInTouchMode) view.post { firstFocusable(view)?.requestFocus() }
    }

    private fun firstFocusable(view: View): View? = view.getFocusables(View.FOCUS_FORWARD).firstOrNull()

    fun send(request: String) {
        if (demo == null) Mailbox.send(this, request)
    }

    fun useDemo(text: String) {
        status = Status.parse(text)
        page?.refresh(status)
    }

    fun engineAlive() = demo != null || Mailbox.isFresh(status)

    /** The engine reports only while this app is in front, so for a moment after opening there is nothing recent. */
    fun stillChecking() = !engineAlive() && SystemClock.elapsedRealtime() < patience

    private val tick = object : Runnable {
        override fun run() {
            if (demo == null) {
                status = Mailbox.status(this@MainActivity)
                bringEngineAlong()
                // The engine refreshes the file by itself while this app is in front. Ask only if it has not.
                if (!Mailbox.isFresh(status, 6) && asked++ % 5 == 0 && Prefs.isSetUp(this@MainActivity)) send("dump")
                page?.refresh(status)
            }
            clock.postDelayed(this, 1000)
        }
    }

    /** Android tells an app about its own update, but not one that was fully closed. This catches that case. */
    private fun bringEngineAlong() {
        val running = status?.takeIf { Mailbox.isFresh(it) }?.version ?: return
        if (checkedEngine) return
        checkedEngine = true
        Root.worker.execute {
            if (running == Root.engineVersion(this)) return@execute
            Root.unpackEngine(this)
            Mailbox.send(this, "update")
            patience = SystemClock.elapsedRealtime() + 40_000 // it stops and starts again
        }
    }

    override fun onResume() {
        super.onResume()
        patience = maxOf(patience, SystemClock.elapsedRealtime() + 15_000)
        page?.returned()
        clock.post(tick)
        if (demo == null) Notes.clear(this)
        offerTileOnce()
    }

    /** Once, and only when nothing else is on screen. It stays available under Settings. */
    fun offerTileOnce() {
        if (demo == null && overlay == null && Prefs.isSetUp(this) && !Prefs.tileOffered(this)) SaverTile.offer(this)
    }

    override fun onPause() {
        clock.removeCallbacks(tick)
        super.onPause()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val first = event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0
        when (event.keyCode) {
            KeyEvent.KEYCODE_BUTTON_L1, KeyEvent.KEYCODE_BUTTON_R1 -> {
                if (first && overlay == null) openTab(tab + if (event.keyCode == KeyEvent.KEYCODE_BUTTON_R1) 1 else -1)
                return true
            }
            KeyEvent.KEYCODE_BUTTON_A -> {
                if (first) currentFocus?.performClick() ?: body.getChildAt(0)?.let { firstFocusable(it)?.requestFocus() }
                return true
            }
            KeyEvent.KEYCODE_BUTTON_B -> {
                if (first) goBack()
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() = goBack()

    fun goBack() {
        val current = overlay
        when {
            current == null -> finish()
            current.back() -> Unit
            Prefs.isSetUp(this) || demo != null -> closeOverlay()
            else -> finish()
        }
    }

    fun askToNotify() {
        if (Build.VERSION.SDK_INT >= 33 && demo == null &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }

    /** For a page that refreshes every second. */
    fun askToNotifyOnce() {
        if (askedToNotify) return
        askedToNotify = true
        askToNotify()
    }

    fun share(text: String) = startActivity(
        Intent.createChooser(
            Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_SUBJECT, "PowerPlan report")
                .putExtra(Intent.EXTRA_TEXT, text), "Share the report"
        )
    )
}
