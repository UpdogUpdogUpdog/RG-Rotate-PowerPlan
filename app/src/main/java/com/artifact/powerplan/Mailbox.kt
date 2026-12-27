package com.artifact.powerplan

import android.content.Context
import android.os.SystemClock
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs

/**
 * How the app and the root engine talk. Both sides use this app's private folder, so nothing else on the
 * device can send the engine a request, and the app needs no root access once the engine is installed.
 */
object Mailbox {
    private val counter = AtomicInteger()

    fun send(context: Context, request: String) {
        val box = File(context.filesDir, "inbox").apply { mkdirs() }
        val name = "%015d-%04d".format(System.currentTimeMillis(), counter.incrementAndGet() % 10000)
        val draft = File(box, "$name.tmp")
        draft.writeText(request + "\n")
        draft.renameTo(File(box, "$name.req"))
    }

    fun read(context: Context, name: String): String? =
        runCatching { File(context.filesDir, name).readText() }.getOrNull()

    fun discard(context: Context, name: String) {
        File(context.filesDir, name).delete()
    }

    fun status(context: Context): Status? = read(context, "status")?.let(Status::parse)

    /** True when the engine wrote this moments ago. Uptime restarts at boot, so an old file never passes. */
    fun isFresh(status: Status?, seconds: Int = 15): Boolean =
        status != null && status.running && status.uptime >= 0 &&
            abs(SystemClock.elapsedRealtime() / 1000 - status.uptime) <= seconds
}
