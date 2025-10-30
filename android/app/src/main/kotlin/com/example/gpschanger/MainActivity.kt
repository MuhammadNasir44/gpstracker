package com.example.gpschanger

import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.location.LocationManager
import android.location.Criteria
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.FusedLocationProviderClient
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import android.location.Location

class MainActivity : FlutterActivity() {
    private val channelName = "gpschanger/mock"
    private lateinit var fusedClient: FusedLocationProviderClient
    private val handler = Handler(Looper.getMainLooper())
    private var isMocking: Boolean = false
    private var intervalMs: Long = 1000L
    private var targetLat: Double = 0.0
    private var targetLng: Double = 0.0
    private var targetAccuracy: Float = 5f
    private lateinit var locationManager: LocationManager

    private val mockRunnable = object : Runnable {
        override fun run() {
            if (!isMocking) return
            val mockLocation = Location("gpschanger").apply {
                latitude = targetLat
                longitude = targetLng
                accuracy = targetAccuracy
                altitude = 0.0
                bearing = 0f
                speed = 0f
                time = System.currentTimeMillis()
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                // mark as mock on newer APIs implicitly via setMockLocation
            }
            try {
                fusedClient.setMockLocation(mockLocation)
            } catch (e: SecurityException) {
                // Not set as mock location app
            }
            // Also try injecting into GPS and Network providers for better compatibility
            try {
                pushLocationToLocationManager(mockLocation)
            } catch (_: Exception) { }
            handler.postDelayed(this, intervalMs)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        fusedClient = LocationServices.getFusedLocationProviderClient(this)
        locationManager = getSystemService(LOCATION_SERVICE) as LocationManager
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
            targetLat = lat
            targetLng = lng
            targetAccuracy = accuracy
            intervalMs = everyMs
            fusedClient.setMockMode(true)
            isMocking = true
            handler.removeCallbacks(mockRunnable)
            handler.post(mockRunnable)
            result.success(true)
        } catch (e: SecurityException) {
            result.error("SECURITY", "App is not set as Mock location app in Developer Options", null)
        } catch (e: Exception) {
            result.error("ERROR", e.message, null)
        }
    }

    private fun stopMock() {
        isMocking = false
        handler.removeCallbacks(mockRunnable)
        try {
            fusedClient.setMockMode(false)
        } catch (_: Exception) { }
        try {
            disableTestProviders()
        } catch (_: Exception) { }
    }

    private fun pushLocationToLocationManager(location: Location) {
        ensureTestProvider(LocationManager.GPS_PROVIDER)
        ensureTestProvider(LocationManager.NETWORK_PROVIDER)

        // Clone and set provider-specific
        val gpsLoc = Location(location).apply { provider = LocationManager.GPS_PROVIDER }
        val netLoc = Location(location).apply { provider = LocationManager.NETWORK_PROVIDER }

        locationManager.setTestProviderLocation(LocationManager.GPS_PROVIDER, gpsLoc)
        locationManager.setTestProviderLocation(LocationManager.NETWORK_PROVIDER, netLoc)
    }

    private fun ensureTestProvider(provider: String) {
        if (locationManager.getProvider(provider) == null) {
            // On some devices, provider will always exist; on others we need to add a test provider
            try {
                locationManager.addTestProvider(
                    provider,
                    /*requiresNetwork=*/ false,
                    /*requiresSatellite=*/ false,
                    /*requiresCell=*/ false,
                    /*hasMonetaryCost=*/ false,
                    /*supportsAltitude=*/ true,
                    /*supportsSpeed=*/ true,
                    /*supportsBearing=*/ true,
                    Criteria.POWER_LOW,
                    Criteria.ACCURACY_FINE
                )
            } catch (_: IllegalArgumentException) { /* already exists */ }
        }
        try {
            locationManager.setTestProviderEnabled(provider, true)
        } catch (_: Exception) { }
    }

    private fun disableTestProviders() {
        try { locationManager.setTestProviderEnabled(LocationManager.GPS_PROVIDER, false) } catch (_: Exception) { }
        try { locationManager.setTestProviderEnabled(LocationManager.NETWORK_PROVIDER, false) } catch (_: Exception) { }
    }
}
