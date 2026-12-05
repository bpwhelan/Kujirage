package org.moonfin.androidtv

import android.app.Activity
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateApkProvider : FileProvider() {
    companion object {
        fun attach(activity: Activity, messenger: BinaryMessenger) {
            MethodChannel(messenger, "kujirage/updates").setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val apk = File(activity.cacheDir, "updates/Kujirage.apk")
                    require(apk.isFile) { "Downloaded APK is missing" }
                    val uri = getUriForFile(activity, "${activity.packageName}.updates", apk)
                    activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                    result.success(null)
                } catch (e: Exception) {
                    result.error("INSTALL_FAILED", e.message, null)
                }
            }
        }
    }
}
