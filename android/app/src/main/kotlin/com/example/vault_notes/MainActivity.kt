package com.example.vault_notes

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL = "com.example.vault_notes/sms_debit"
        private const val SMS_PERMISSION_REQ = 4021
        private const val NOTIF_PERMISSION_REQ = 4022

        @Volatile
        private var methodChannel: MethodChannel? = null

        fun notifyDebitUpdated(openDebitId: String?) {
            val ch = methodChannel ?: return
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                if (openDebitId != null) {
                    ch.invokeMethod("onOpenDebit", openDebitId)
                } else {
                    ch.invokeMethod("onDebitUpdated", null)
                }
            }
        }
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var initialDebitId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialDebitId = intent?.getStringExtra(SmsDebitHelper.EXTRA_OPEN_DEBIT_ID)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val debitId = intent.getStringExtra(SmsDebitHelper.EXTRA_OPEN_DEBIT_ID)
        if (!debitId.isNullOrEmpty()) {
            notifyDebitUpdated(openDebitId = debitId)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = ch

        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasNotificationPermission" -> {
                    result.success(hasNotificationPermission())
                }
                "requestNotificationPermission" -> {
                    if (hasNotificationPermission()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            NOTIF_PERMISSION_REQ
                        )
                    } else {
                        result.success(false)
                    }
                }
                "hasSmsPermission" -> {
                    result.success(hasSmsPermissions())
                }
                "requestSmsPermission" -> {
                    if (hasSmsPermissions()) {
                        result.success(true)
                    } else {
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECEIVE_SMS, Manifest.permission.READ_SMS),
                            SMS_PERMISSION_REQ
                        )
                    }
                }
                "consumeInitialDebitId" -> {
                    val id = initialDebitId
                    initialDebitId = null
                    result.success(id)
                }
                "getPendingDebits" -> {
                    result.success(SmsDebitHelper.getPendingDebitsJson(this))
                }
                "removePendingDebit" -> {
                    val id = call.argument<String>("id")
                    if (id != null) {
                        val removed = SmsDebitHelper.removePendingDebit(this, id)
                        val notifId = removed?.optInt("notifId", -1) ?: -1
                        if (notifId != -1) {
                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            nm.cancel(notifId)
                        }
                    }
                    result.success(null)
                }
                "getAutoSaves" -> {
                    result.success(SmsDebitHelper.consumePendingAutoSavesJson(this))
                }
                "clearAutoSaves" -> {
                    // Already consumed in getAutoSaves
                    result.success(null)
                }
                "triggerTestDebit" -> {
                    val body = call.argument<String>("body")
                        ?: "Sent Rs.220.00 From HDFC Bank A/C *9295 To TEST MERCHANT"
                    val parsed = SmsDebitHelper.parseDebitSms(body)
                    if (parsed != null) {
                        val now = System.currentTimeMillis()
                        val id = java.util.UUID.randomUUID().toString()
                        val notifId = ((now % 90000) + 10000).toInt()
                        SmsDebitHelper.addPendingDebit(
                            context = this,
                            id = id,
                            amount = parsed.amount,
                            sender = "TEST-BANK",
                            body = body,
                            hint = parsed.hint,
                            timestamp = now,
                            notifId = notifId
                        )
                        SmsDebitHelper.showDebitNotification(
                            context = this,
                            id = id,
                            amount = parsed.amount,
                            hint = parsed.hint,
                            notifId = notifId
                        )
                        notifyDebitUpdated(openDebitId = null)
                    }
                    result.success(parsed != null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        methodChannel = null
        super.onDestroy()
    }

    private fun hasNotificationPermission(): Boolean {
        if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun hasSmsPermissions(): Boolean {
        val receive = ContextCompat.checkSelfPermission(this, Manifest.permission.RECEIVE_SMS) ==
            PackageManager.PERMISSION_GRANTED
        val read = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) ==
            PackageManager.PERMISSION_GRANTED
        return receive && read
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SMS_PERMISSION_REQ || requestCode == NOTIF_PERMISSION_REQ) {
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }
}
