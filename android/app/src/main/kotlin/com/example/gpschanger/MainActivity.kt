package com.example.gpschanger

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "gpschanger/mock"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "startMock" -> {
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        val accuracy = call.argument<Double>("accuracy") ?: 5.0
                        val everyMs = call.argument<Int>("intervalMs") ?: 1000
                        if (lat == null || lng == null) {
                            result.error("ARG_ERROR", "lat/lng required", null)
                            return@setMethodCallHandler
                        }
                        startMock(lat, lng, accuracy.toFloat(), everyMs.toLong(), result)
                    }
                    "stopMock" -> {
                        stopMock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startMock(lat: Double, lng: Double, accuracy: Float, everyMs: Long, result: MethodChannel.Result) {
        try {
            // Always stop existing service first to ensure clean state
            stopMock()
            
            // Wait a bit for service to fully stop
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                try {
                    val intent = Intent(this, MockLocationService::class.java).apply {
                        action = MockLocationService.ACTION_START_MOCK
                        putExtra("lat", lat)
                        putExtra("lng", lng)
                        putExtra("accuracy", accuracy)
                        putExtra("intervalMs", everyMs)
                    }
                    
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    
                    result.success(true)
                } catch (e: Exception) {
                    result.error("ERROR", e.message, null)
                }
            }, 500)
        } catch (e: SecurityException) {
            result.error("SECURITY", "App is not set as Mock location app in Developer Options", null)
        } catch (e: Exception) {
            result.error("ERROR", e.message, null)
        }
    }

    private fun stopMock() {
        try {
            val intent = Intent(this, MockLocationService::class.java).apply {
                action = MockLocationService.ACTION_STOP_MOCK
            }
            stopService(intent)
        } catch (_: Exception) { }
    }
}
