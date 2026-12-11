package com.bhargava.iky

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.provider.CalendarContract
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "iky/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAudioState" -> {
                        try {
                            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            val mediaVol = am.getStreamVolume(AudioManager.STREAM_MUSIC)
                            val mediaMax = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            val alarmVol = am.getStreamVolume(AudioManager.STREAM_ALARM)
                            val ringer = am.ringerMode
                            result.success(
                                mapOf(
                                    "mediaVolume" to mediaVol,
                                    "mediaMax" to mediaMax,
                                    "alarmVolume" to alarmVol,
                                    "ringerMode" to ringer
                                )
                            )
                        } catch (e: Exception) {
                            result.success(mapOf("mediaVolume" to 1, "mediaMax" to 1, "alarmVolume" to 1, "ringerMode" to 2))
                        }
                    }
                    "getLocalTimeZoneId" -> {
                        result.success(TimeZone.getDefault().id)
                    }
                    "openCalendarApp" -> {
                        try {
                            val startMs = call.argument<Number>("startMs")?.toLong()
                            val intent = if (startMs != null && startMs > 0L) {
                                val builder = CalendarContract.CONTENT_URI.buildUpon()
                                    .appendPath("time")
                                    .appendPath(startMs.toString())
                                Intent(Intent.ACTION_VIEW).setData(builder.build())
                            } else {
                                Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_CALENDAR)
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            try {
                                val fallback = Intent(Intent.ACTION_VIEW, Uri.parse("content://com.android.calendar/time"))
                                fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(fallback)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "setSecureScreen" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        runOnUiThread {
                            if (enable) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(true)
                    }
                    "isSecureScreen" -> {
                        val flags = window.attributes.flags
                        result.success((flags and WindowManager.LayoutParams.FLAG_SECURE) != 0)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
