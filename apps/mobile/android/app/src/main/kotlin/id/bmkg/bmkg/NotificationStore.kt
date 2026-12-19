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
 * service and the app apply one rule set. Until Dart has sent them, only the previous
 * version's patterns (if any) apply; a fresh install keeps nothing.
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

    fun setPatterns(patterns: Map<String, String>) {
        // Never replace a working rule set with a partial one: accepts() reads all nine keys,
        // so a map missing any of them (or carrying a blank pattern) would keep nothing at all.
        if (patterns.keys != PATTERN_KEYS || patterns.values.any { it.isBlank() }) return
        val json = JSONObject()
        patterns.forEach { (k, v) -> json.put(k, v) }
        // The pre-clause keys are dead once Dart has sent the current rule set.
        prefs.edit().putString(KEY_FILTER, json.toString()).remove(KEY_BLOCK).remove(KEY_AMOUNT).apply()
    }

    /**
     * The same clause semantics as notification_filter.dart: security text and an explicit
     * cancellation always block, a clean completed transaction unit (one clause, or a short
     * amount-less status clause joined to the amount clause right next to it) wins over promo,
     * warning, bill or call-to-action footers in other clauses, and without one they block.
     * An amount is always required.
     *
     * Until the first configure after an update, the previous app version's block/amount patterns
     * still apply, so notifications arriving between the update and the first launch are not lost.
     * Their security pattern is the same one, so no OTP is ever buffered; their older vocabulary
     * may buffer some pending or bill wording the current rules drop, which is safe because Dart
     * re-screens everything buffered with the current rules before anything is sent.
     */
    fun accepts(text: String): Boolean {
        val stored = prefs.getString(KEY_FILTER, null) ?: return acceptsLegacy(text)
        return try {
            val json = JSONObject(stored)
            fun regex(name: String) = Regex(json.getString(name), RegexOption.IGNORE_CASE)
            val security = regex("security")
            val promo = regex("promo")
            val promoWord = regex("promoWord")
            val failure = regex("failure")
            val cancelled = regex("cancelled")
            val notice = regex("notice")
            val callToAction = regex("callToAction")
            val completed = regex("completed")
            val amount = regex("amount")
            if (security.containsMatchIn(text) || cancelled.containsMatchIn(text) || !amount.containsMatchIn(text)) return false
            val clauses = clauses(text)
            fun status(c: String) =
                !amount.containsMatchIn(c) && c.length <= 80 && completed.containsMatchIn(c) &&
                    !failure.containsMatchIn(c) && !promo.containsMatchIn(c) && !callToAction.containsMatchIn(c)
            val units = mutableListOf<String>()
            clauses.forEachIndexed { i, c ->
                units.add(c)
                val next = clauses.getOrNull(i + 1)
                if (next != null && ((status(c) && amount.containsMatchIn(next)) || (amount.containsMatchIn(c) && status(next)))) {
                    units.add("$c $next")
                }
            }
            val cleanCompleted = units.any {
                completed.containsMatchIn(it) && amount.containsMatchIn(it) &&
                    !failure.containsMatchIn(it) && !promo.containsMatchIn(it) && !callToAction.containsMatchIn(it)
            }
            cleanCompleted || clauses.none {
                failure.containsMatchIn(it) || promo.containsMatchIn(it) || promoWord.containsMatchIn(it) ||
                    notice.containsMatchIn(it) || callToAction.containsMatchIn(it)
            }
        } catch (e: Exception) {
            false // a broken pattern keeps nothing rather than everything
        }
    }

    /** Pre-clause rule set of the previous app version; see [accepts]. */
    private fun acceptsLegacy(text: String): Boolean {
        val block = prefs.getString(KEY_BLOCK, null) ?: return false
        val amount = prefs.getString(KEY_AMOUNT, null) ?: return false
        return try {
            val patterns = JSONArray(block)
            for (i in 0 until patterns.length()) {
                if (Regex(patterns.getString(i), RegexOption.IGNORE_CASE).containsMatchIn(text)) return false
            }
            amount.isNotEmpty() && Regex(amount, RegexOption.IGNORE_CASE).containsMatchIn(text)
        } catch (e: Exception) {
            false
        }
    }

    /** Sentence punctuation separates clauses; dots/commas between digits belong to the amount. */
    private fun clauses(text: String): List<String> {
        val clean = text.replace(Regex("\\bs\\.\\s?d\\.", RegexOption.IGNORE_CASE), "sd")
            .replace(Regex("\\bRp\\.", RegexOption.IGNORE_CASE), "Rp")
        val result = mutableListOf<String>()
        val current = StringBuilder()
        fun digit(i: Int) = i in clean.indices && clean[i].isDigit()
        for (i in clean.indices) {
            val ch = clean[i]
            val separator = ch in "\n;!?" || (ch in ".," && !(digit(i - 1) && digit(i + 1)))
            if (separator) {
                if (current.toString().isNotBlank()) result.add(current.toString().trim())
                current.clear()
            } else {
                current.append(ch)
            }
        }
        if (current.toString().isNotBlank()) result.add(current.toString().trim())
        return result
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
        private val PATTERN_KEYS = setOf(
            "security", "promo", "promoWord", "failure", "cancelled",
            "notice", "callToAction", "completed", "amount",
        )
        private const val PREFS = "bmkg_notifications"
        private const val KEY_ENABLED = "enabled"
        private const val KEY_PACKAGES = "packages"
        private const val KEY_FILTER = "filter_patterns"
        // Written by the pre-clause app version; read only until the first configure, then removed.
        private const val KEY_BLOCK = "block_patterns"
        private const val KEY_AMOUNT = "amount_pattern"
        private const val KEY_BUFFER = "buffer"
    }
}
