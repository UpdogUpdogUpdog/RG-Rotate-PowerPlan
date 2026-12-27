package com.artifact.powerplan

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import android.util.Base64
import rikka.shizuku.Shizuku
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/** Something that can run a script as root. */
fun interface RootShell {
    fun run(script: String): String?
}

/** Finds root and installs the engine. Every call here blocks, so none may be made on the main thread. */
object Root {
    val worker: ExecutorService = Executors.newSingleThreadExecutor()
    const val HOME = "/data/adb/powerplan"

    /** Asks a root manager such as Magisk. The player may see a prompt, so this waits for an answer. */
    fun viaSu(): RootShell? {
        val shell = RootShell { script -> runShell(listOf("su"), script) }
        val probe: Future<String?> = Executors.newSingleThreadExecutor().submit<String?> { shell.run("id -u\n") }
        val answer = runCatching { probe.get(40, TimeUnit.SECONDS) }.getOrNull()
        return shell.takeIf { answer?.trim()?.lines()?.lastOrNull() == "0" }
    }

    enum class Bridge { STOPPED, NOT_ALLOWED, REFUSED, READY }

    fun shizukuState(): Bridge = try {
        when {
            !Shizuku.pingBinder() || Shizuku.isPreV11() -> Bridge.STOPPED
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED -> Bridge.READY
            Shizuku.shouldShowRequestPermissionRationale() -> Bridge.REFUSED
            else -> Bridge.NOT_ALLOWED
        }
    } catch (_: Throwable) {
        Bridge.STOPPED
    }

    /** What Shizuku gave us: a root shell, or the uid it is stuck with, or -1 when it did not answer. */
    class ShizukuResult(val shell: RootShell?, val uid: Int)

    fun viaShizuku(): ShizukuResult {
        if (shizukuState() != Bridge.READY) return ShizukuResult(null, -1)
        val arguments = Shizuku.UserServiceArgs(
            ComponentName(BuildConfig.APPLICATION_ID, RootService::class.java.name)
        ).daemon(false).processNameSuffix("root").debuggable(BuildConfig.DEBUG).version(BuildConfig.VERSION_CODE)
        val ready = CountDownLatch(1)
        var service: IRootService? = null
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                if (binder != null && binder.pingBinder()) service = IRootService.Stub.asInterface(binder)
                ready.countDown()
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                service = null
            }
        }
        return try {
            Shizuku.bindUserService(arguments, connection)
            ready.await(20, TimeUnit.SECONDS)
            val bound = service ?: return ShizukuResult(null, -1)
            val uid = bound.uid()
            ShizukuResult(if (uid == 0) RootShell { script -> bound.run(script) } else null, uid)
        } catch (_: Throwable) {
            ShizukuResult(null, -1)
        }
    }

    /** Unpacks the engine where the running one can pick it up after an app update. */
    fun unpackEngine(context: Context) {
        val folder = java.io.File(context.filesDir, "engine").apply { mkdirs() }
        for (name in FILES) context.assets.open("engine/$name").use { source ->
            java.io.File(folder, name).outputStream().use { source.copyTo(it) }
        }
    }

    /** Copies the engine into place and starts it. Returns its own report, one name=result per line. */
    fun install(context: Context, shell: RootShell): Map<String, String> {
        val script = StringBuilder("mkdir -p $HOME/bin || exit 1\n")
        for (name in FILES) {
            val data = context.assets.open("engine/$name").use { it.readBytes() }
            // Written beside the old file and then swapped in, because a running shell may still be reading it.
            script.append("base64 -d > $HOME/bin/$name.n <<'PP_FILE'\n")
                .append(Base64.encodeToString(data, Base64.DEFAULT)).append("PP_FILE\n")
                .append("mv -f $HOME/bin/$name.n $HOME/bin/$name\n")
        }
        script.append("chmod 700 $HOME/bin/powerplan.sh\n/system/bin/sh $HOME/bin/powerplan.sh install\nexit\n")
        return results(shell.run(script.toString()).orEmpty())
    }

    fun results(text: String): Map<String, String> = text.lineSequence()
        .mapNotNull { Regex("""^([a-z]+)=(\S+)$""").find(it.trim()) }
        .associate { it.groupValues[1] to it.groupValues[2] }

    fun engineVersion(context: Context): String = context.assets.open("engine/powerplan.sh").bufferedReader()
        .useLines { lines -> lines.first { it.startsWith("VERSION=") }.substringAfter('=') }

    private val FILES = listOf("powerplan.sh", "profiles.default")
}
