package app.kvall

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

class MainActivity : Activity() {
    private lateinit var webView: WebView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        webView = WebView(this)
        webView.settings.javaScriptEnabled = true
        webView.settings.domStorageEnabled = true
        webView.addJavascriptInterface(NativeBridge(), "kvaellNative")
        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (url.startsWith("http://") || url.startsWith("https://")) {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    return true
                }
                return false
            }

            override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) {
                view.evaluateJavascript(NOTIFICATION_SHIM, null)
            }
        }
        setContentView(webView)
        webView.loadUrl("file:///android_asset/index.html")

        UpdateChecker.checkOnFirstLaunchOfDay(this)
    }

    override fun onBackPressed() {
        if (webView.canGoBack()) webView.goBack() else super.onBackPressed()
    }

    inner class NativeBridge {
        @JavascriptInterface
        fun postMessage(json: String) {
            val message = JSONObject(json)
            when (message.optString("type")) {
                "requestPermission" -> runOnUiThread {
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
                    }
                    webView.evaluateJavascript(
                        "window.__kvaellSetNotificationPermission && " +
                            "window.__kvaellSetNotificationPermission('granted')", null)
                }
                "notify" -> showNotification(
                    message.optString("title", "Kväll"),
                    message.optString("body", ""))
            }
        }
    }

    private fun showNotification(title: String, body: String) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel("kvaell", "Kväll", NotificationManager.IMPORTANCE_DEFAULT))
        val notification = NotificationCompat.Builder(this, "kvaell")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .build()
        try {
            manager.notify(System.currentTimeMillis().toInt(), notification)
        } catch (_: SecurityException) {
            // Notification permission not granted.
        }
    }

    companion object {
        private const val NOTIFICATION_SHIM = """
        (() => {
          if ('Notification' in window) return;
          let permission = 'default';
          let resolvePermission = null;
          window.__kvaellSetNotificationPermission = (value) => {
            permission = value;
            if (resolvePermission) { resolvePermission(value); resolvePermission = null; }
          };
          class KvaellNotification {
            constructor(title, options = {}) {
              window.kvaellNative.postMessage(JSON.stringify({
                type: 'notify', title: String(title), body: String(options.body || '')
              }));
            }
            static get permission() { return permission; }
            static requestPermission() {
              return new Promise((resolve) => {
                resolvePermission = resolve;
                window.kvaellNative.postMessage(JSON.stringify({ type: 'requestPermission' }));
              });
            }
          }
          window.Notification = KvaellNotification;
        })();
        """
    }
}

/**
 * Checks GitHub Releases for a newer build on the first launch of each day,
 * downloads the APK and hands it to the Android package installer.
 */
object UpdateChecker {
    private const val LATEST_RELEASE_URL =
        "https://api.github.com/repos/8accurateBITS/kvaell/releases/latest"

    fun checkOnFirstLaunchOfDay(activity: Activity) {
        val prefs = activity.getSharedPreferences("updates", Activity.MODE_PRIVATE)
        val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        if (prefs.getString("lastUpdateCheckDay", null) == today) return

        thread {
            try {
                val connection = URL(LATEST_RELEASE_URL).openConnection() as HttpURLConnection
                connection.setRequestProperty("Accept", "application/vnd.github+json")
                connection.setRequestProperty("User-Agent", "Kvaell")
                connection.connectTimeout = 20_000
                connection.readTimeout = 20_000
                val release = JSONObject(connection.inputStream.bufferedReader().readText())
                val tag = release.getString("tag_name")
                val publishedAt = release.getString("published_at")
                val assets = release.getJSONArray("assets")
                var apkUrl: String? = null
                for (i in 0 until assets.length()) {
                    val asset = assets.getJSONObject(i)
                    if (asset.getString("name").endsWith(".apk")) {
                        apkUrl = asset.getString("browser_download_url")
                    }
                }
                val downloadUrl = apkUrl ?: return@thread

                prefs.edit().putString("lastUpdateCheckDay", today).apply()
                if (!isNewer(tag, publishedAt)) return@thread

                activity.runOnUiThread {
                    AlertDialog.Builder(activity)
                        .setTitle("Update verfügbar")
                        .setMessage(
                            "Kväll $tag ist verfügbar " +
                                "(installiert: ${BuildConfig.VERSION_NAME}). " +
                                "Das Update wird heruntergeladen und installiert.")
                        .setPositiveButton("Installieren") { _, _ ->
                            downloadAndInstall(activity, downloadUrl)
                        }
                        .setNegativeButton("Später", null)
                        .show()
                }
            } catch (_: Exception) {
                // Offline or API error: retry on the next launch.
            }
        }
    }

    private fun isNewer(tag: String, publishedAt: String): Boolean {
        if (tag == BuildConfig.VERSION_NAME) return false
        return try {
            val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
            iso.timeZone = TimeZone.getTimeZone("UTC")
            val releaseDate = iso.parse(publishedAt)!!
            val buildDate = iso.parse(BuildConfig.BUILD_DATE)!!
            releaseDate.after(buildDate)
        } catch (_: Exception) {
            tag > BuildConfig.VERSION_NAME
        }
    }

    private fun downloadAndInstall(activity: Activity, downloadUrl: String) {
        if (!activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}")))
            return
        }
        thread {
            try {
                val dir = File(activity.cacheDir, "updates").apply { mkdirs() }
                val apk = File(dir, "Kvaell-update.apk")
                URL(downloadUrl).openStream().use { input ->
                    apk.outputStream().use { output -> input.copyTo(output) }
                }
                val uri = FileProvider.getUriForFile(activity, "app.kvall.fileprovider", apk)
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(intent)
            } catch (_: Exception) {
                activity.runOnUiThread {
                    AlertDialog.Builder(activity)
                        .setTitle("Download fehlgeschlagen")
                        .setMessage("Das Update konnte nicht heruntergeladen werden.")
                        .setPositiveButton("OK", null)
                        .show()
                }
            }
        }
    }
}
