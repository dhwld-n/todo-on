package com.todoon.todo_on

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.CalendarContract
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Its own subclass so it can't clash with a plugin's FileProvider entry. */
class UpdateFileProvider : FileProvider()

private const val CALENDAR_PERMISSION_REQUEST = 7301

class MainActivity : FlutterActivity() {
    private var calendarPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // In-app update: Dart downloads the apk to [apkPath], then
        // [installApk] hands it to the system installer - no browser, so no
        // hunting for the file in Downloads.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "todo_on/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "apkPath" -> {
                        val dir = File(cacheDir, "updates").apply { mkdirs() }
                        result.success(File(dir, "TODOon-update.apk").absolutePath)
                    }
                    "installApk" -> {
                        val file = File(call.argument<String>("path")!!)
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_ACTIVITY_NEW_TASK
                            )
                        })
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // 캘린더에서 가져오기: reads the phone's calendars (Samsung Calendar
        // keeps its events there too), never writes.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "todo_on/calendar")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "askPermission" -> askCalendarPermission(result)
                    "openSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null)
                            )
                        )
                        result.success(null)
                    }
                    "calendars" -> inBackground(result) { readCalendars() }
                    "events" -> {
                        val begin = call.argument<Number>("begin")!!.toLong()
                        val end = call.argument<Number>("end")!!.toLong()
                        inBackground(result) { readEvents(begin, end) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun askCalendarPermission(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        // One question at a time: an earlier one left open counts as a no.
        calendarPermissionResult?.success(false)
        calendarPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.READ_CALENDAR),
            CALENDAR_PERMISSION_REQUEST
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != CALENDAR_PERMISSION_REQUEST) return
        calendarPermissionResult?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        )
        calendarPermissionResult = null
    }

    private fun inBackground(result: MethodChannel.Result, read: () -> Any) {
        Thread {
            try {
                val value = read()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("calendar", e.message, null) }
            }
        }.start()
    }

    private fun readCalendars(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(
                CalendarContract.Calendars._ID,
                CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
                CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL
            ),
            null, null, null
        )?.use { c ->
            while (c.moveToNext()) {
                out += mapOf(
                    "id" to c.getLong(0),
                    "name" to c.getString(1),
                    // Holidays, birthdays and the like can't be written to.
                    "writable" to
                        (c.getInt(2) >= CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR)
                )
            }
        }
        return out
    }

    /** Every occurrence between the two times, repeats already spelled out. */
    private fun readEvents(begin: Long, end: Long): List<Map<String, Any?>> {
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, begin)
            ContentUris.appendId(it, end)
        }.build()
        val out = mutableListOf<Map<String, Any?>>()
        contentResolver.query(
            uri,
            arrayOf(
                CalendarContract.Instances.CALENDAR_ID,
                CalendarContract.Instances.TITLE,
                CalendarContract.Instances.DESCRIPTION,
                CalendarContract.Instances.BEGIN,
                CalendarContract.Instances.END,
                CalendarContract.Instances.ALL_DAY,
                CalendarContract.Instances.STATUS,
                CalendarContract.Instances.SELF_ATTENDEE_STATUS
            ),
            null, null, CalendarContract.Instances.BEGIN
        )?.use { c ->
            while (c.moveToNext()) {
                // Called off, or an invitation turned down.
                if (!c.isNull(6) && c.getInt(6) == CalendarContract.Events.STATUS_CANCELED) continue
                if (c.getInt(7) == CalendarContract.Attendees.ATTENDEE_STATUS_DECLINED) continue
                out += mapOf(
                    "calendarId" to c.getLong(0),
                    "title" to c.getString(1),
                    "note" to c.getString(2),
                    "begin" to c.getLong(3),
                    "end" to c.getLong(4),
                    "allDay" to (c.getInt(5) == 1)
                )
            }
        }
        return out
    }
}
