package id.bmkg.bmkg

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * FR-006 listener preferences and the offline buffer, shared by [BmkgNotificationListener] and
 * [NotificationBridge]. Everything runs on the main thread, so there is no concurrent writer.
 *
 * The filter patterns come from Dart (lib/features/notifications/notification_filter.dart), so the
 * service and the app apply one rule set. Until Dart has sent them, nothing is kept.
 */
class NotificationStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    var enabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

    /** Android package names of the apps the user picked. */
    var packages: Set<String>
        get() = prefs.getStringSet(KEY_PACKAGES, emptySet())?.toSet() ?: emptySet()
        set(value) = prefs.edit().putStringSet(KEY_PACKAGES, value).apply()

    /** Last state reported by the OS (onListenerConnected / onListenerDisconnected). */
    var connected: Boolean
        get() = prefs.getBoolean(KEY_CONNECTED, false)
        set(value) = prefs.edit().putBoolean(KEY_CONNECTED, value).apply()

    fun setPatterns(block: List<String>, amount: String) {
        prefs.edit().putString(KEY_BLOCK, JSONArray(block).toString()).putString(KEY_AMOUNT, amount).apply()
    }

    /** False for OTP/security and promo text and for text without a Rupiah amount. */
    fun accepts(text: String): Boolean {
        val block = prefs.getString(KEY_BLOCK, null) ?: return false
        val amount = prefs.getString(KEY_AMOUNT, null) ?: return false
        return try {
            val patterns = JSONArray(block)
            for (i in 0 until patterns.length()) {
                if (Regex(patterns.getString(i), RegexOption.IGNORE_CASE).containsMatchIn(text)) return false
            }
            amount.isNotEmpty() && Regex(amount, RegexOption.IGNORE_CASE).containsMatchIn(text)
        } catch (e: Exception) {
            false // a broken pattern keeps nothing rather than everything
        }
    }

    fun buffered(): List<JSONObject> {
        val items = try {
            JSONArray(prefs.getString(KEY_BUFFER, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }
        return (0 until items.length()).map { items.getJSONObject(it) }
    }

    /** Adds one notification, dropping the oldest beyond [MAX_BUFFER]. False for an exact repeat. */
    fun append(packageName: String, title: String, text: String, postedAt: Long): Boolean {
        val items = buffered().toMutableList()
        val repeat = items.any {
            it.optString("packageName") == packageName && it.optString("title") == title &&
                it.optString("text") == text && it.optLong("postedAt") == postedAt
        }
        if (repeat) return false
        items.add(
            JSONObject()
                .put("id", UUID.randomUUID().toString())
                .put("packageName", packageName)
                .put("title", title)
                .put("text", text)
                .put("postedAt", postedAt),
        )
        while (items.size > MAX_BUFFER) items.removeAt(0)
        save(items)
        return true
    }

    fun remove(ids: Set<String>) {
        save(buffered().filterNot { ids.contains(it.optString("id")) })
    }

    private fun save(items: List<JSONObject>) {
        val array = JSONArray()
        items.forEach { array.put(it) }
        prefs.edit().putString(KEY_BUFFER, array.toString()).apply()
    }

    companion object {
        const val MAX_BUFFER = 50
        private const val PREFS = "bmkg_notifications"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_PACKAGES = "packages"
        private const val KEY_CONNECTED = "connected"
        private const val KEY_BLOCK = "block_patterns"
        private const val KEY_AMOUNT = "amount_pattern"
        private const val KEY_BUFFER = "buffer"
    }
}
