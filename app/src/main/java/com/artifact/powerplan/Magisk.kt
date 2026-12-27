package com.artifact.powerplan

import android.content.Context
import android.content.Intent
import java.util.concurrent.TimeUnit

/**
 * Finds out about Magisk without needing its permission, so that setup can explain a refusal.
 * Magisk's prompt refuses by itself when its timer runs out, stores that for good, and never asks again.
 */
object Magisk {
    enum class State { ABSENT, APP_ONLY, ACTIVE }

    private const val PACKAGE = "com.topjohnwu.magisk"

    /** "su -v" only prints a version, so Magisk answers it even while it refuses everything else. */
    fun state(context: Context): State {
        val version = runCatching {
            val process = ProcessBuilder("su", "-v").redirectErrorStream(true).start()
            process.outputStream.close()
            if (!process.waitFor(4, TimeUnit.SECONDS)) process.destroyForcibly()
            process.inputStream.bufferedReader().readText()
        }.getOrDefault("")
        return when {
            isMagisk(version) -> State.ACTIVE
            hasApp(context) -> State.APP_ONLY
            else -> State.ABSENT
        }
    }

    fun isMagisk(version: String) = version.trim().endsWith(":MAGISKSU")

    /** False as well when the player has hidden the Magisk app under another name. */
    fun hasApp(context: Context) = context.packageManager.getLaunchIntentForPackage(PACKAGE) != null

    /** Opens the Magisk app on its Superuser page. It only reads that wish when it starts afresh. */
    fun open(context: Context) {
        val intent = context.packageManager.getLaunchIntentForPackage(PACKAGE) ?: return
        context.startActivity(
            intent.putExtra("section", "superuser").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        )
    }
}
