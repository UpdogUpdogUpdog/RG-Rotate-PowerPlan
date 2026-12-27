package com.artifact.powerplan

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.provider.Settings
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Everything setup needs to know about Shizuku, and the one thing it can do itself: install it. */
object ShizukuSetup {
    const val PACKAGE = "moe.shizuku.privileged.api"

    /** SHA-256 of the certificate that signs the official releases at github.com/RikkaApps/Shizuku. */
    private const val SIGNER = "268b5590e868fb08bae7e0ac413564cd1ff88f5ccff74af9dbd0dc918e30db30"
    private const val LATEST = "https://api.github.com/repos/RikkaApps/Shizuku/releases/latest"
    private const val KNOWN_GOOD =
        "https://github.com/RikkaApps/Shizuku/releases/download/v13.6.0/shizuku-v13.6.0.r1086.2650830c-release.apk"

    enum class Step { INSTALL, WIFI, DEVELOPER, WIRELESS, START, ALLOW, DONE }

    /** The first thing still missing. Setup shows exactly one step at a time. */
    fun next(context: Context): Step = when (Root.shizukuState()) {
        Root.Bridge.READY -> Step.DONE
        Root.Bridge.NOT_ALLOWED, Root.Bridge.REFUSED -> Step.ALLOW
        Root.Bridge.STOPPED -> when {
            !isInstalled(context) -> Step.INSTALL
            !onWifi(context) -> Step.WIFI
            global(context, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED) == 0 -> Step.DEVELOPER
            global(context, "adb_wifi_enabled") == 0 -> Step.WIRELESS
            else -> Step.START
        }
    }

    fun isInstalled(context: Context) = runCatching {
        context.packageManager.getPackageInfo(PACKAGE, 0)
    }.isSuccess

    private fun onWifi(context: Context): Boolean {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        return manager.getNetworkCapabilities(manager.activeNetwork)
            ?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
    }

    /** Null when the system will not say, in which case that step is skipped rather than blocking setup. */
    private fun global(context: Context, name: String): Int? =
        runCatching { Settings.Global.getInt(context.contentResolver, name, 0) }.getOrNull()

    fun open(context: Context) {
        context.packageManager.getLaunchIntentForPackage(PACKAGE)?.let(context::startActivity)
    }

    fun openAbout(context: Context) = context.startActivity(Intent(Settings.ACTION_DEVICE_INFO_SETTINGS))

    fun openWifi(context: Context) = context.startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))

    /** Opens Developer options scrolled to Wireless debugging. */
    fun openWireless(context: Context) = context.startActivity(
        Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
            .putExtra(":settings:fragment_args_key", "toggle_adb_wireless")
    )

    /** Downloads the official release and refuses anything not signed by Shizuku's own developers. */
    fun download(context: Context, progress: (Int) -> Unit): File {
        val target = File(context.cacheDir, "shizuku.apk")
        fetch(latest() ?: KNOWN_GOOD, target, progress)
        if (!isGenuine(context, target)) {
            target.delete()
            throw SecurityException("The download was not signed by Shizuku's developers.")
        }
        return target
    }

    private fun latest(): String? = runCatching {
        val connection = URL(LATEST).openConnection() as HttpURLConnection
        connection.connectTimeout = 10_000
        connection.readTimeout = 10_000
        val assets = JSONObject(connection.inputStream.bufferedReader().readText()).getJSONArray("assets")
        (0 until assets.length()).map { assets.getJSONObject(it).getString("browser_download_url") }
            .firstOrNull { it.startsWith("https://github.com/RikkaApps/Shizuku/") && it.endsWith(".apk") }
    }.getOrNull()

    private fun fetch(address: String, target: File, progress: (Int) -> Unit) {
        val connection = URL(address).openConnection() as HttpURLConnection
        connection.connectTimeout = 15_000
        connection.readTimeout = 20_000
        val total = connection.contentLengthLong
        connection.inputStream.use { source ->
            target.outputStream().use { sink ->
                val buffer = ByteArray(64 * 1024)
                var done = 0L
                while (true) {
                    val count = source.read(buffer)
                    if (count < 0) break
                    sink.write(buffer, 0, count)
                    done += count
                    if (total > 0) progress((done * 100 / total).toInt())
                }
            }
        }
    }

    private fun isGenuine(context: Context, apk: File): Boolean {
        val info = context.packageManager.getPackageArchiveInfo(
            apk.path, PackageManager.GET_SIGNING_CERTIFICATES
        ) ?: return false
        val signers = info.signingInfo?.apkContentsSigners ?: return false
        return info.packageName == PACKAGE && signers.size == 1 && sha256(signers[0].toByteArray()) == SIGNER
    }

    private fun sha256(data: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }

    /** Hands the file to Android's installer, which asks the player to confirm. */
    fun install(context: Context, apk: File, callback: PendingIntent) {
        val installer = context.packageManager.packageInstaller
        val parameters = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        parameters.setAppPackageName(PACKAGE)
        val session = installer.openSession(installer.createSession(parameters))
        session.use {
            it.openWrite("shizuku", 0, apk.length()).use { sink ->
                apk.inputStream().use { source -> source.copyTo(sink) }
                it.fsync(sink)
            }
            it.commit(callback.intentSender)
        }
    }
}
