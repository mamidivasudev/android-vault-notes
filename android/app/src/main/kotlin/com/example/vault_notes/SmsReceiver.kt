package com.example.vault_notes

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony
import java.util.UUID

class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (messages.isNullOrEmpty()) return

        // Reassemble multi-part SMS by sender
        val grouped = linkedMapOf<String, StringBuilder>()
        for (msg in messages) {
            val sender = msg.displayOriginatingAddress ?: "Bank"
            val body = msg.messageBody ?: ""
            grouped.getOrPut(sender) { StringBuilder() }.append(body)
        }

        for ((sender, sb) in grouped) {
            val fullBody = sb.toString().trim()
            val parsed = SmsDebitHelper.parseDebitSms(fullBody) ?: continue
            val now = System.currentTimeMillis()
            val id = UUID.randomUUID().toString()
            val notifId = ((now % 90000) + 10000).toInt()

            SmsDebitHelper.addPendingDebit(
                context = context,
                id = id,
                amount = parsed.amount,
                sender = sender,
                body = fullBody,
                hint = parsed.hint,
                timestamp = now,
                notifId = notifId
            )
            SmsDebitHelper.showDebitNotification(
                context = context,
                id = id,
                amount = parsed.amount,
                hint = parsed.hint,
                notifId = notifId
            )
            MainActivity.notifyDebitUpdated(openDebitId = null)
        }
    }
}
