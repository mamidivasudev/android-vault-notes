package com.example.vault_notes

import android.os.Bundle
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Older versions read bank SMS: remove the messages they kept and their alerts.
        deleteSharedPreferences("vault_notes_sms_debits")
        NotificationManagerCompat.from(this).deleteNotificationChannel("bank_debit_channel")
    }
}
