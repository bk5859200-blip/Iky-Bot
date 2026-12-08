package com.bhargava.iky

import android.content.Context
import android.media.AudioManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
                    else -> result.notImplemented()
                }
            }
    }
}
