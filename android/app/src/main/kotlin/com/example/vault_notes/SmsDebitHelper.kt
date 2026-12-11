package com.example.vault_notes

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

data class ParsedDebit(
    val amount: Double,
    val hint: String?
)

object SmsDebitHelper {
    private const val PREFS_NAME = "vault_notes_sms_debits"
    private const val KEY_PENDING_DEBITS = "pending_debits"
    private const val KEY_PENDING_AUTO_SAVES = "pending_auto_saves"

    const val CHANNEL_ID = "bank_debit_channel"
    const val KEY_REPLY_DESC = "key_debit_desc"
    const val ACTION_INLINE_SAVE = "com.example.vault_notes.ACTION_DEBIT_INLINE_SAVE"
    const val ACTION_CANCEL = "com.example.vault_notes.ACTION_DEBIT_CANCEL"
    const val EXTRA_DEBIT_ID = "extra_debit_id"
    const val EXTRA_NOTIF_ID = "extra_notif_id"
    const val EXTRA_OPEN_DEBIT_ID = "open_debit_id"

    private val IGNORE_REGEX = Regex(
        """\b(otp|one\s*time\s*password|verification\s*code|declined|failed|unsuccessful|will\s+be\s+debited|request\s+of|collect\s+request)\b""",
        RegexOption.IGNORE_CASE
    )
    // "Never share your OTP" at the end of a bank alert is advice, not an OTP message.
    private val SAFETY_WARNING_REGEX = Regex(
        """\b(?:never|do\s*not|don'?t)\s+(?:share|disclose|ask)[^.!?\n]*""",
        RegexOption.IGNORE_CASE
    )
    // SBI and others write "debited by 500.0" with no Rs / INR.
    private val AMOUNT_AFTER_VERB_REGEX = Regex(
        """\b(?:debited|withdrawn|deducted)\s+(?:by|with)\s+([0-9][0-9,]*(?:\.[0-9]{1,2})?)(?![-/:0-9]|,[0-9])""",
        RegexOption.IGNORE_CASE
    )
    private val DEBIT_REGEX = Regex(
        """\b(debited|spent|paid|sent|withdrawn|deducted|transferred|dr\.?)\b""",
        RegexOption.IGNORE_CASE
    )
    private val CREDIT_REGEX = Regex(
        """\b(credited|received|deposited|refunded)\b""",
        RegexOption.IGNORE_CASE
    )
    private val AMOUNT_PREFIX_REGEX = Regex(
        """(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)""",
        RegexOption.IGNORE_CASE
    )
    private val AMOUNT_SUFFIX_REGEX = Regex(
        """([0-9,]+(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr)""",
        RegexOption.IGNORE_CASE
    )
    private val MERCHANT_REGEX = Regex(
        """\b(?:to|at|via|info[:\s]+)\s*([A-Za-z0-9@._\-\s]{2,32})""",
        RegexOption.IGNORE_CASE
    )

    fun parseDebitSms(body: String): ParsedDebit? {
        if (body.isBlank()) return null
        if (IGNORE_REGEX.containsMatchIn(SAFETY_WARNING_REGEX.replace(body, " "))) return null

        val hasDebit = DEBIT_REGEX.containsMatchIn(body)
        if (!hasDebit) return null

        // Ignore credit alerts that happen to contain "dr" or similar if no clear debit verb
        if (CREDIT_REGEX.containsMatchIn(body) &&
            !Regex("""\b(debited|spent|paid|withdrawn|deducted)\b""", RegexOption.IGNORE_CASE).containsMatchIn(body)
        ) {
            return null
        }

        // The verb form goes first: the first "Rs" in such a message is usually the balance.
        val amountMatch = AMOUNT_AFTER_VERB_REGEX.find(body)
            ?: AMOUNT_PREFIX_REGEX.find(body)
            ?: AMOUNT_SUFFIX_REGEX.find(body)
            ?: return null
        val amountStr = amountMatch.groupValues[1].replace(",", "")
        val amount = amountStr.toDoubleOrNull() ?: return null
        if (amount <= 0.0) return null

        val hint = MERCHANT_REGEX.find(body)?.groupValues?.getOrNull(1)?.trim()
        return ParsedDebit(amount = amount, hint = hint?.takeIf { it.isNotEmpty() })
    }

    fun formatAmount(amount: Double): String {
        return if (amount % 1.0 == 0.0) {
            amount.toLong().toString()
        } else {
            String.format(Locale.US, "%.2f", amount)
        }
    }

    fun addPendingDebit(
        context: Context,
        id: String,
        amount: Double,
        sender: String,
        body: String,
        hint: String?,
        timestamp: Long,
        notifId: Int
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val arr = JSONArray(prefs.getString(KEY_PENDING_DEBITS, "[]") ?: "[]")
        val obj = JSONObject().apply {
            put("id", id)
            put("amount", amount)
            put("sender", sender)
            put("body", body)
            put("hint", hint ?: "")
            put("timestamp", timestamp)
            put("notifId", notifId)
        }
        arr.put(obj)
        prefs.edit().putString(KEY_PENDING_DEBITS, arr.toString()).apply()
    }

    fun getPendingDebitsJson(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_PENDING_DEBITS, "[]") ?: "[]"
    }

    fun removePendingDebit(context: Context, id: String): JSONObject? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val arr = JSONArray(prefs.getString(KEY_PENDING_DEBITS, "[]") ?: "[]")
        val next = JSONArray()
        var removed: JSONObject? = null
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            if (item.optString("id") == id && removed == null) {
                removed = item
            } else {
                next.put(item)
            }
        }
        prefs.edit().putString(KEY_PENDING_DEBITS, next.toString()).apply()
        return removed
    }

    fun addPendingAutoSave(
        context: Context,
        id: String,
        amount: Double,
        description: String,
        timestamp: Long
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val arr = JSONArray(prefs.getString(KEY_PENDING_AUTO_SAVES, "[]") ?: "[]")
        val obj = JSONObject().apply {
            put("id", id)
            put("amount", amount)
            put("description", description)
            put("timestamp", timestamp)
        }
        arr.put(obj)
        prefs.edit().putString(KEY_PENDING_AUTO_SAVES, arr.toString()).apply()
    }

    fun consumePendingAutoSavesJson(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_PENDING_AUTO_SAVES, "[]") ?: "[]"
        prefs.edit().putString(KEY_PENDING_AUTO_SAVES, "[]").apply()
        return raw
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Bank Debit Alerts",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Prompts to save detected bank debit SMS as expenses"
                    enableVibration(true)
                }
                nm.createNotificationChannel(channel)
            }
        }
    }

    fun showDebitNotification(
        context: Context,
        id: String,
        amount: Double,
        hint: String?,
        notifId: Int
    ) {
        ensureChannel(context)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
            putExtra(EXTRA_OPEN_DEBIT_ID, id)
        }
        val contentPi = PendingIntent.getActivity(
            context,
            notifId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val remoteInput = RemoteInput.Builder(KEY_REPLY_DESC)
            .setLabel("Enter description to save")
            .build()

        val replyIntent = Intent(context, SmsDebitActionReceiver::class.java).apply {
            action = ACTION_INLINE_SAVE
            putExtra(EXTRA_DEBIT_ID, id)
            putExtra(EXTRA_NOTIF_ID, notifId)
        }
        val replyPiFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val replyPi = PendingIntent.getBroadcast(context, notifId + 10000, replyIntent, replyPiFlags)

        val saveAction = NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_save,
            "Save",
            replyPi
        )
            .addRemoteInput(remoteInput)
            .setAllowGeneratedReplies(false)
            .build()

        val cancelIntent = Intent(context, SmsDebitActionReceiver::class.java).apply {
            action = ACTION_CANCEL
            putExtra(EXTRA_DEBIT_ID, id)
            putExtra(EXTRA_NOTIF_ID, notifId)
        }
        val cancelPi = PendingIntent.getBroadcast(
            context,
            notifId + 20000,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val cancelAction = NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_close_clear_cancel,
            "Cancel",
            cancelPi
        ).build()

        val amtText = formatAmount(amount)
        val bodyText = if (!hint.isNullOrBlank()) {
            "Tap to add description ($hint) or reply below"
        } else {
            "Tap to add description & save, or reply below"
        }

        val notifBuilder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setContentTitle("₹$amtText debited")
            .setContentText(bodyText)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAllowSystemGeneratedContextualActions(false)
            .setAutoCancel(false)
            .setContentIntent(contentPi)

        try {
            val notif = notifBuilder
                .addAction(saveAction)
                .addAction(cancelAction)
                .build()
            nm.notify(notifId, notif)
        } catch (_: Exception) {
            try {
                nm.notify(notifId, notifBuilder.build())
            } catch (_: Exception) {
            }
        }
    }
}
