package com.artifact.powerplan

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Shows from anywhere whether power is being saved, and turns it on or off. It asks the engine each time
 * the shade opens, so what it says is never older than a few seconds.
 */
class SaverTile : TileService() {
    private val clock = Handler(Looper.getMainLooper())
    private var patience = 0L
    private var looks = 0
    private var wanted: Boolean? = null
    private var wantedUntil = 0L
    private var alive = false

    private val look = object : Runnable {
        override fun run() {
            if (looks++ % 5 == 0) Mailbox.send(this@SaverTile, "dump")
            show(Mailbox.status(this@SaverTile))
            clock.postDelayed(this, 1000)
        }
    }

    override fun onStartListening() {
        clock.removeCallbacks(look)
        looks = 0
        patience = SystemClock.elapsedRealtime() + 12_000
        if (Prefs.isSetUp(this)) clock.post(look) else paint(false, "Tap to set up")
    }

    override fun onStopListening() = clock.removeCallbacks(look)

    override fun onClick() {
        if (!alive) return openApp()
        val saving = !(wanted ?: Mailbox.status(this)?.saving ?: true)
        wanted = saving
        wantedUntil = SystemClock.elapsedRealtime() + 8_000
        Mailbox.send(this, "set " + if (saving) "auto" else "off")
        paint(saving, if (saving) "Saving power" else "Saving is off")
    }

    private fun show(status: Status?) {
        alive = Mailbox.isFresh(status, 12)
        if (wanted == status?.saving || SystemClock.elapsedRealtime() > wantedUntil) wanted = null
        val saving = wanted ?: status?.saving ?: false
        when {
            alive && !saving -> paint(false, "Saving is off")
            alive && status?.measuring == true -> paint(true, "Battery test running")
            alive -> paint(true, status?.playing?.let { (key, profile) -> "${Names.game(key)}: ${Names.profile(profile)}" } ?: "Saving power")
            SystemClock.elapsedRealtime() < patience -> paint(saving, "Checking…")
            else -> paint(false, "Not running")
        }
    }

    private fun paint(on: Boolean, words: String) {
        val tile = qsTile ?: return
        tile.label = "PowerPlan"
        tile.subtitle = words
        tile.contentDescription = "PowerPlan. $words"
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.updateTile()
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openApp() {
        val intent = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 2, intent, PendingIntent.FLAG_IMMUTABLE))
        else @Suppress("DEPRECATION") startActivityAndCollapse(intent)
    }

    companion object {
        val canOffer get() = Build.VERSION.SDK_INT >= 33

        /** Android shows its own box with "Add tile" in it. */
        fun offer(context: Context) {
            if (Build.VERSION.SDK_INT < 33) return
            Prefs.tileOffered(context, true)
            runCatching {
                context.getSystemService(StatusBarManager::class.java).requestAddTileService(
                    ComponentName(context, SaverTile::class.java), "PowerPlan",
                    Icon.createWithResource(context, R.drawable.ic_note), context.mainExecutor,
                ) { }
            }
        }
    }
}
