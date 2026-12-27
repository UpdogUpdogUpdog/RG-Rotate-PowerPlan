package com.artifact.powerplan

import android.content.Context
import android.system.Os
import androidx.annotation.Keep
import java.io.IOException
import kotlin.system.exitProcess

/** Runs a script through a shell and returns everything it printed. */
internal fun runShell(command: List<String>, script: String): String? = try {
    val process = ProcessBuilder(command).redirectErrorStream(true).start()
    process.outputStream.use { it.write(script.toByteArray()) }
    val output = process.inputStream.bufferedReader().readText()
    process.waitFor()
    output
} catch (_: IOException) {
    null
}

/**
 * Started by Shizuku, outside this app, with whatever identity Shizuku itself has. On GammaOS that is
 * expected to be root. Where it is only "shell", the system's own su lets shell become root on
 * userdebug builds, so that is tried next.
 */
@Keep
class RootService() : IRootService.Stub() {
    @Keep
    @Suppress("UNUSED_PARAMETER")
    constructor(context: Context) : this()

    private val command: List<String>? by lazy {
        listOf(listOf("sh"), listOf("su", "0", "sh"), listOf("su", "root", "sh"))
            .firstOrNull { runShell(it, "id -u\n")?.trim() == "0" }
    }

    override fun uid(): Int = if (command != null) 0 else Os.getuid()

    override fun run(script: String): String = command?.let { runShell(it, script) }.orEmpty()

    override fun destroy() {
        exitProcess(0)
    }
}
