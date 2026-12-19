package id.bmkg.bmkg

import android.app.Notification
import android.content.ComponentName
import android.os.Build
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * FR-006: reads notifications only from the apps the user picked, after the user granted
 * Notification Access. OTP/security, promo and amount-less text is dropped here, before it is
 * stored; the rest waits in a small buffer (max 50) until the app sends it to Inbox Review.
 */
class BmkgNotificationListener : NotificationListenerService() {
    override fun onListenerConnected() {
        super.onListenerConnected()
        isConnected = true
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
        // Ask the OS to bind again (e.g. after a battery-saver kill); the app shows a warning meanwhile.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            NotificationListenerService.requestRebind(ComponentName(this, BmkgNotificationListener::class.java))
        }
    }

    override fun onDestroy() {
        isConnected = false
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val posted = sbn ?: return
        val store = NotificationStore(this)
        if (!store.enabled || !store.packages.contains(posted.packageName)) return
        val notification = posted.notification ?: return
        if (posted.isOngoing || (notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))
            ?.toString()
            .orEmpty()
        if (!store.accepts("$title\n$text")) return
        if (store.append(posted.packageName, title.take(500), text.take(4000), posted.postTime)) {
            NotificationBridge.notifyCaptured()
        }
    }

    companion object {
        // In-memory binding state so a process restart / OS bind rejection never leaves a stale "connected" flag.
        @Volatile
        var isConnected: Boolean = false
            private set
    }
}
