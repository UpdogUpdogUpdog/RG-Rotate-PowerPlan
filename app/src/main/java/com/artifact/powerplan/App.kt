package com.artifact.powerplan

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.app.Notification
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import rikka.shizuku.Shizuku

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(Notes.CHANNEL, "PowerPlan", NotificationManager.IMPORTANCE_DEFAULT)
        )
        // Shizuku wakes this app when it starts. Without Magisk's boot scripts, that is the moment the
        // engine can be started again after a reboot. Shizuku also uses a second process, which is skipped.
        if (getProcessName() == packageName) runCatching {
            Shizuku.addBinderReceivedListenerSticky { Root.worker.execute { restartIfNeeded() } }
        }
    }

    private fun restartIfNeeded() {
        if (!Prefs.isSetUp(this) || EngineCheck.isAlive(this)) return
        val shell = Root.viaShizuku().shell ?: return
        if (Root.install(this, shell)["engine"] == "ok") Notes.clear(this)
    }
}

object Prefs {
    private fun store(context: Context) = context.getSharedPreferences("powerplan", Context.MODE_PRIVATE)
    fun isSetUp(context: Context) = store(context).getBoolean("setup", false)
    fun setUp(context: Context, done: Boolean) = store(context).edit().putBoolean("setup", done).apply()
    fun tileOffered(context: Context) = store(context).getBoolean("tile", false)
    fun tileOffered(context: Context, done: Boolean) = store(context).edit().putBoolean("tile", done).apply()
}

object EngineCheck {
    /** Asks the engine for a sign of life and waits for the answer. Not for the main thread. */
    fun isAlive(context: Context): Boolean {
        if (Mailbox.isFresh(Mailbox.status(context))) return true
        Mailbox.send(context, "dump")
        repeat(10) {
            Thread.sleep(1000)
            if (Mailbox.isFresh(Mailbox.status(context))) return true
        }
        return false
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!Prefs.isSetUp(context)) return
        when (intent.action) {
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                Root.unpackEngine(context)
                Mailbox.send(context, "update")
            }
            Intent.ACTION_BOOT_COMPLETED -> CheckJob.schedule(context)
        }
    }
}

/** Three minutes after boot, checks that the engine came back, and says so if it did not. */
class CheckJob : JobService() {
    override fun onStartJob(parameters: JobParameters): Boolean {
        Root.worker.execute {
            if (!EngineCheck.isAlive(this)) Notes.show(
                this, "PowerPlan isn't running", "Your battery isn't being saved. Tap to start it again."
            )
            jobFinished(parameters, false)
        }
        return true
    }

    override fun onStopJob(parameters: JobParameters) = false

    companion object {
        fun schedule(context: Context) {
            context.getSystemService(JobScheduler::class.java).schedule(
                JobInfo.Builder(1, ComponentName(context, CheckJob::class.java))
                    .setMinimumLatency(180_000).setOverrideDeadline(420_000).build()
            )
        }
    }
}

/** The engine calls this when a battery test finishes, or when a charger is too strong. */
class EngineReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == "${context.packageName}.CHARGER_HIGH") {
            val (title, text) = Charger.warning(intent.getStringExtra("kind"), intent.getIntExtra("peak", 0)) ?: return
            return Notes.show(context, title, "$text.", Notes.CHARGER)
        }
        if (intent.action != "${context.packageName}.TEST_DONE") return
        val pending = goAsync()
        Mailbox.send(context, "dump")
        Handler(Looper.getMainLooper()).postDelayed({
            val test = Mailbox.status(context)?.tests?.firstOrNull()
            val best = test?.readings?.firstOrNull { it.profile == test.best }
            Notes.show(
                context, "Battery test finished",
                if (test != null && best != null)
                    "${Names.game(test.game)}: about ${best.hours} hours on ${Names.profile(best.profile)}."
                else "Tap to see the result.",
            )
            pending.finish()
        }, 5000)
    }
}

object Notes {
    const val CHANNEL = "powerplan"
    private const val GENERAL = 1
    const val CHARGER = 2 // apart from the rest, so that neither replaces the other

    fun show(context: Context, title: String, text: String, id: Int = GENERAL) {
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        context.getSystemService(NotificationManager::class.java).notify(
            id, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_note)
                .setContentTitle(title).setContentText(text).setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(open).setAutoCancel(true).build()
        )
    }

    fun clear(context: Context) = context.getSystemService(NotificationManager::class.java).run {
        cancel(GENERAL)
        cancel(CHARGER)
    }
}
