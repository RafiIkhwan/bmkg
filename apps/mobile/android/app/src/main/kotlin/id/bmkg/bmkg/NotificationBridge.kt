package id.bmkg.bmkg

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.service.notification.NotificationListenerService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** MethodChannel "id.bmkg/notifications", the Android side of lib/features/notifications/notification_bridge.dart. */
object NotificationBridge {
    private const val CHANNEL = "id.bmkg/notifications"

    @Volatile
    private var channel: MethodChannel? = null

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                try {
                    handle(activity, call, result)
                } catch (e: Exception) {
                    result.error("NATIVE", e.message, null)
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /** Tells a running app that something was buffered so it can send it right away. */
    fun notifyCaptured() {
        channel?.invokeMethod("captured", null)
    }

    private fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val context = activity.applicationContext
        val store = NotificationStore(context)
        when (call.method) {
            "status" -> {
                val granted = permissionGranted(context)
                if (store.enabled && granted && !BmkgNotificationListener.isConnected && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    NotificationListenerService.requestRebind(ComponentName(context, BmkgNotificationListener::class.java))
                }
                result.success(
                    mapOf(
                        "permissionGranted" to granted,
                        "connected" to BmkgNotificationListener.isConnected,
                        "batteryOptimized" to batteryOptimized(context),
                        "enabled" to store.enabled,
                        "packages" to store.packages.toList(),
                        "buffered" to store.buffered().size,
                    ),
                )
            }
            "configure" -> {
                store.setPatterns(
                    call.argument<List<String>>("blockPatterns") ?: emptyList(),
                    call.argument<String>("amountPattern") ?: "",
                )
                store.packages = call.argument<List<String>>("packages")?.toSet() ?: emptySet()
                store.enabled = call.argument<Boolean>("enabled") ?: false
                if (store.enabled && permissionGranted(context) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    NotificationListenerService.requestRebind(ComponentName(context, BmkgNotificationListener::class.java))
                }
                result.success(null)
            }
            "buffered" -> result.success(
                store.buffered().map {
                    mapOf(
                        "id" to it.optString("id"),
                        "packageName" to it.optString("packageName"),
                        "title" to it.optString("title"),
                        "text" to it.optString("text"),
                        "postedAt" to it.optLong("postedAt"),
                    )
                },
            )
            "acknowledge" -> {
                store.remove(call.argument<List<String>>("ids")?.toSet() ?: emptySet())
                result.success(null)
            }
            "openListenerSettings" -> {
                activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                result.success(null)
            }
            "openBatterySettings" -> {
                activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                result.success(null)
            }
            "openAppSettings" -> {
                activity.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)),
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Notification Access granted to this app in the OS settings. */
    private fun permissionGranted(context: Context): Boolean {
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
        val mine = ComponentName(context, BmkgNotificationListener::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == mine }
    }

    /** True when the OS may stop the listener in the background (not exempt from battery optimisation). */
    private fun batteryOptimized(context: Context): Boolean {
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return !power.isIgnoringBatteryOptimizations(context.packageName)
    }
}
