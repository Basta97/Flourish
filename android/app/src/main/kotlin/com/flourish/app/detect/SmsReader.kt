package com.flourish.app.detect

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.provider.Telephony
import androidx.core.content.ContextCompat
import java.time.Instant

/**
 * Reads received text messages from a start date, for the "scan messages"
 * catch-up. Only messages that look like payments ([PreFilter]) leave this
 * class, so chats and one-time codes never reach Flutter.
 */
object SmsReader {
    private const val LIMIT = 5000

    fun granted(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.READ_SMS) ==
            PackageManager.PERMISSION_GRANTED

    fun read(context: Context, sinceMillis: Long): List<Map<String, Any?>> {
        if (!granted(context)) return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        context.contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
            "${Telephony.Sms.DATE} >= ?",
            arrayOf(sinceMillis.toString()),
            "${Telephony.Sms.DATE} ASC",
        )?.use { c ->
            val id = c.getColumnIndexOrThrow(Telephony.Sms._ID)
            val address = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val body = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val date = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            while (c.moveToNext() && out.size < LIMIT) {
                val text = c.getString(body) ?: continue
                if (!PreFilter.looksLikePayment(text)) continue
                out.add(
                    mapOf(
                        "id" to "sms-${c.getLong(id)}",
                        // Same redaction as queued notifications: codes and
                        // full card numbers never leave this class.
                        "text" to Redactor.redact(text),
                        "sender" to c.getString(address),
                        "receivedAt" to Instant.ofEpochMilli(c.getLong(date)).toString(),
                        "source" to "android_sms",
                    ),
                )
            }
        }
        return out
    }
}
