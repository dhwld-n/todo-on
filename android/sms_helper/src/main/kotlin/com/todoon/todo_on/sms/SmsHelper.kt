package com.todoon.todo_on.sms

import android.Manifest.permission.READ_SMS
import android.Manifest.permission.RECEIVE_MMS
import android.Manifest.permission.RECEIVE_SMS
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.provider.Telephony
import android.widget.Button
import android.widget.TextView

private const val TODO_ON = "com.todoon.todo_on"

/**
 * Texts that may be a payment. TODO on has the last word
 * (lib/services/payment_texts.dart); any other text never leaves this app.
 */
private val PAYMENT = Regex("승인|일시불|할부|체크|취소|누적")

private fun Context.mayRead() =
    checkSelfPermission(READ_SMS) == PackageManager.PERMISSION_GRANTED

/** Has TODO on come and read, whether or not it is open. */
private fun Context.callTodoOn() =
    sendBroadcast(Intent().setClassName(TODO_ON, "$TODO_ON.PaymentTextReceiver"))

class TextReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val text = Telephony.Sms.Intents.getMessagesFromIntent(intent)
            .joinToString("") { it.messageBody.orEmpty() }
        if (PAYMENT.containsMatchIn(text)) context.callTodoOn()
    }
}

/** A long text is only announced here; its words are still to be downloaded. */
class LongTextReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = context.callTodoOn()
}

/** The payment texts received after the time given as the only argument. */
class PaymentTextProvider : ContentProvider() {
    override fun query(
        uri: Uri,
        projection: Array<String>?,
        selection: String?,
        selectionArgs: Array<String>?,
        sortOrder: String?,
    ): Cursor? {
        val context = context!!
        if (!context.mayRead()) return null
        val since = selectionArgs!!.single().toLong()
        val found = MatrixCursor(arrayOf("at", "text"))
        fun add(at: Long, text: String?) {
            if (text != null && PAYMENT.containsMatchIn(text)) found.addRow(arrayOf<Any>(at, text))
        }
        fun read(from: Uri, columns: Array<String>, where: String, arg: Any, row: (Cursor) -> Unit) =
            context.contentResolver.query(from, columns, where, arrayOf("$arg"), null)
                ?.use { while (it.moveToNext()) row(it) }

        read(Telephony.Sms.Inbox.CONTENT_URI, arrayOf("date", "body"), "date > ?", since) {
            add(it.getLong(0), it.getString(1))
        }
        // A long text is an MMS: dated in seconds, its words kept apart.
        read(Telephony.Mms.Inbox.CONTENT_URI, arrayOf("date", "_id"), "date > ?", since / 1000) { mms ->
            val words = StringBuilder()
            read(
                Uri.parse("content://mms/part"),
                arrayOf("text"),
                "ct = 'text/plain' AND mid = ?",
                mms.getLong(1),
            ) { words.append(it.getString(0).orEmpty()) }
            add(mms.getLong(0) * 1000, words.toString())
        }
        return found
    }

    override fun onCreate() = true
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, args: Array<String>?) = 0
    override fun update(uri: Uri, v: ContentValues?, selection: String?, args: Array<String>?) = 0
}

class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.main)
    }

    override fun onResume() {
        super.onResume()
        val on = mayRead()
        findViewById<TextView>(R.id.title).text =
            if (on) "켜져 있어요" else "결제 문자를 가계부에 적어 드려요"
        findViewById<TextView>(R.id.detail).text =
            if (on) {
                "카드 결제 문자가 오면\nTODO on 가계부에 알아서 적혀요.\n이 앱은 다시 열지 않아도 돼요."
            } else {
                "금액, 날짜, 가게 이름만 적어요.\n문자 내용은 이 폰 밖으로 나가지 않아요."
            }
        findViewById<Button>(R.id.button).apply {
            text = if (on) "TODO on 열기" else "문자 읽기 허용"
            setOnClickListener {
                if (on) {
                    packageManager.getLaunchIntentForPackage(TODO_ON)?.let(::startActivity)
                } else {
                    requestPermissions(arrayOf(READ_SMS, RECEIVE_SMS, RECEIVE_MMS), 0)
                }
            }
        }
        // This month so far goes in as soon as it is allowed.
        if (on) callTodoOn()
    }

    override fun onRequestPermissionsResult(code: Int, asked: Array<String>, answers: IntArray) {
        // Refused before, or held back by Android for an app from outside the
        // store: then only the app's own settings page can allow it.
        if (!mayRead() && !shouldShowRequestPermissionRationale(READ_SMS)) {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
            )
        }
    }
}
