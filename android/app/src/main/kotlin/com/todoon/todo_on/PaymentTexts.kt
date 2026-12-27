package com.todoon.todo_on

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/**
 * Lets lib/services/payment_texts.dart ask TODO on 문자 (android/sms_helper)
 * for the payments texted to this phone. TODO on can't read texts itself:
 * that app's build file says why.
 */
fun servePaymentTexts(context: Context, engine: FlutterEngine, onDone: (Boolean) -> Unit = {}) {
    val messenger = engine.dartExecutor.binaryMessenger
    MethodChannel(
        messenger,
        "todo_on/payment_texts",
        StandardMethodCodec.INSTANCE,
        // Going through a phone's texts takes a moment: not on the UI thread.
        messenger.makeBackgroundTaskQueue(),
    ).setMethodCallHandler { call, result ->
        when (call.method) {
            // Null when that app isn't here, or isn't allowed to read yet.
            "read" -> result.success(
                context.contentResolver.query(
                    Uri.parse("content://com.todoon.todo_on.sms"),
                    null, null, arrayOf(call.arguments.toString()), null,
                )?.use {
                    buildList {
                        while (it.moveToNext()) {
                            add(mapOf("at" to it.getLong(0), "text" to it.getString(1)))
                        }
                    }
                }
            )
            "done" -> {
                result.success(null)
                Handler(Looper.getMainLooper()).post { onDone(call.arguments as Boolean) }
            }
            else -> result.notImplemented()
        }
    }
}

/** TODO on 문자 calls this when a payment is texted. */
class PaymentTextReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        context.getSystemService(JobScheduler::class.java).schedule(
            JobInfo.Builder(JOB_ID, ComponentName(context, PaymentTextJob::class.java))
                // The phone files the text first, and a long one downloads.
                .setMinimumLatency(10_000)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build()
        )
    }

    private companion object {
        const val JOB_ID = 20261227
    }
}

/** Writes them into 가계부 without the app being opened, so the PC has them too. */
class PaymentTextJob : JobService() {
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val engine = FlutterEngine(applicationContext).also { engine = it }
        servePaymentTexts(applicationContext, engine) { ok ->
            stop()
            jobFinished(params, !ok)
        }
        engine.dartExecutor.executeDartEntrypoint(
            DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "paymentTextsMain",
            )
        )
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        stop()
        return true
    }

    private fun stop() {
        engine?.destroy()
        engine = null
    }
}
