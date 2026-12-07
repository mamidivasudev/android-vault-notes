package com.example.vault_notes

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput

class SmsDebitActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val debitId = intent.getStringExtra(SmsDebitHelper.EXTRA_DEBIT_ID) ?: return
        val notifId = intent.getIntExtra(SmsDebitHelper.EXTRA_NOTIF_ID, -1)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        when (intent.action) {
            SmsDebitHelper.ACTION_INLINE_SAVE -> {
                val replyText = RemoteInput.getResultsFromIntent(intent)
                    ?.getCharSequence(SmsDebitHelper.KEY_REPLY_DESC)
                    ?.toString()
                    ?.trim()
                    ?: ""
                val removed = SmsDebitHelper.removePendingDebit(context, debitId)
                var savedAmount = 0.0
                var savedDesc = "Bank Debit"
                if (removed != null) {
                    val amount = removed.optDouble("amount", 0.0)
                    val ts = removed.optLong("timestamp", System.currentTimeMillis())
                    val hint = removed.optString("hint", "")
                    val desc = when {
                        replyText.isNotEmpty() -> replyText
                        hint.isNotEmpty() -> hint
                        else -> "Bank Debit"
                    }
                    if (amount > 0) {
                        savedAmount = amount
                        savedDesc = desc
                        SmsDebitHelper.addPendingAutoSave(
                            context = context,
                            id = debitId,
                            amount = amount,
                            description = desc,
                            timestamp = ts
                        )
                    }
                }
                // Android requires updating a RemoteInput notification before cancelling,
                // otherwise SystemUI keeps showing the typed reply & action buttons.
                if (notifId != -1) {
                    SmsDebitHelper.ensureChannel(context)
                    val amtText = if (savedAmount > 0) "₹${SmsDebitHelper.formatAmount(savedAmount)} " else ""
                    val doneNotif = NotificationCompat.Builder(context, SmsDebitHelper.CHANNEL_ID)
                        .setSmallIcon(R.mipmap.launcher_icon)
                        .setContentTitle("Saved ${amtText}expense")
                        .setContentText(savedDesc)
                        .setTimeoutAfter(2500)
                        .setAutoCancel(true)
                        .build()
                    nm.notify(notifId, doneNotif)
                }
                MainActivity.notifyDebitUpdated(openDebitId = null)
            }

            SmsDebitHelper.ACTION_CANCEL -> {
                SmsDebitHelper.removePendingDebit(context, debitId)
                if (notifId != -1) nm.cancel(notifId)
                MainActivity.notifyDebitUpdated(openDebitId = null)
            }
        }
    }
}
