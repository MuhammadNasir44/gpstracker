package com.example.gpschanger

import android.app.*
import android.content.Intent
import android.location.Location
import android.location.LocationManager
import android.location.Criteria
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.FusedLocationProviderClient
import kotlin.math.abs

class MockLocationService : Service() {
    private lateinit var fusedClient: FusedLocationProviderClient
    private lateinit var locationManager: LocationManager
    private val handler = Handler(Looper.getMainLooper())
    @Volatile
    private var isMocking: Boolean = false
    private var intervalMs: Long = 1000L
    private val mockLock = Any() // Synchronization lock
    
    // Use synchronized access for target values
    @Volatile
    private var targetLat: Double = 0.0
    @Volatile
    private var targetLng: Double = 0.0
    @Volatile
    private var targetAccuracy: Float = 5f
    
    private val channelId = "mock_location_channel"
    private val notificationId = 1
    private var currentRunnable: Runnable? = null

    private fun createMockRunnable(): Runnable {
        return object : Runnable {
            override fun run() {
                // Double check we're still mocking and this runnable is still valid
                if (!isMocking || currentRunnable !== this) return
                
                // Capture current target values atomically
                val currentLat = targetLat
                val currentLng = targetLng
                val currentAccuracy = targetAccuracy
                
                // Verify we have valid coordinates
                if (currentLat == 0.0 && currentLng == 0.0) {
                    handler.postDelayed(this, intervalMs)
                    return
                }
                
                val mockLocation = Location("gpschanger").apply {
                    latitude = currentLat
                    longitude = currentLng
                    accuracy = currentAccuracy
                    altitude = 0.0
                    bearing = 0f
                    speed = 0f
                    time = System.currentTimeMillis()
                    elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                }
                
                try {
                    fusedClient.setMockLocation(mockLocation)
                } catch (e: SecurityException) {
                    // Not set as mock location app
                }
                try {
                    pushLocationToLocationManager(mockLocation)
                } catch (_: Exception) { }
                
                // Only continue if still mocking and this is still the active runnable
                if (isMocking && currentRunnable === this) {
                    handler.postDelayed(this, intervalMs)
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        fusedClient = LocationServices.getFusedLocationProviderClient(this)
        locationManager = getSystemService(LOCATION_SERVICE) as LocationManager
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        synchronized(mockLock) {
            when (intent?.action) {
                ACTION_START_MOCK -> {
                    val lat = intent.getDoubleExtra("lat", 0.0)
                    val lng = intent.getDoubleExtra("lng", 0.0)
                    val accuracy = intent.getFloatExtra("accuracy", 5f)
                    val interval = intent.getLongExtra("intervalMs", 1000L)
                    
                    // Always stop any existing mocking first - no exceptions
                    stopMockingCompletely()
                    
                    // Wait longer for complete cleanup before starting new location
                    handler.postDelayed({
                        synchronized(mockLock) {
                            startMocking(lat, lng, accuracy, interval)
                        }
                    }, 500)
                }
                ACTION_STOP_MOCK -> {
                    // Push final location one last time and keep it set (don't remove test providers)
                    if (targetLat != 0.0 && targetLng != 0.0) {
                        val finalLocation = Location("gpschanger").apply {
                            latitude = targetLat
                            longitude = targetLng
                            accuracy = targetAccuracy
                            altitude = 0.0
                            bearing = 0f
                            speed = 0f
                            time = System.currentTimeMillis()
                            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
                        }
                        try {
                            fusedClient.setMockLocation(finalLocation)
                        } catch (_: Exception) { }
                        try {
                            // Ensure test providers exist and are enabled
                            ensureTestProvider(LocationManager.GPS_PROVIDER)
                            ensureTestProvider(LocationManager.NETWORK_PROVIDER)
                            val gpsLoc = Location(finalLocation).apply { provider = LocationManager.GPS_PROVIDER }
                            val netLoc = Location(finalLocation).apply { provider = LocationManager.NETWORK_PROVIDER }
                            // Set the final location - this will "stick"
                            locationManager.setTestProviderLocation(LocationManager.GPS_PROVIDER, gpsLoc)
                            locationManager.setTestProviderLocation(LocationManager.NETWORK_PROVIDER, netLoc)
                        } catch (_: Exception) { }
                        // Stop updating but keep the location set
                        isMocking = false
                        currentRunnable = null
                        handler.removeCallbacksAndMessages(null)
                        try {
                            fusedClient.setMockMode(false)
                        } catch (_: Exception) { }
                        // Keep test providers enabled with the last location - don't remove them
                        // This ensures the last location "sticks"
                        stopSelf()
                    } else {
                        stopMockingCompletely()
                        stopSelf()
                    }
                }
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Mock Location Service",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Mocking GPS location"
            }
            val notificationManager = getSystemService(NotificationManager::class.java)
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun startMocking(lat: Double, lng: Double, accuracy: Float, interval: Long) {
        // Ensure we're completely stopped
        stopMockingCompletely()
        
        // Set new target values IMMEDIATELY - this is the ONLY location that matters
        targetLat = lat
        targetLng = lng
        targetAccuracy = accuracy
        intervalMs = interval
        
        // Wait to ensure previous mocking is fully stopped
        handler.postDelayed({
            synchronized(mockLock) {
                // Double check we're still supposed to be mocking
                if (targetLat == lat && targetLng == lng) {
                    try {
                        // Completely reset mock mode
                        try {
                            fusedClient.setMockMode(false)
                            disableTestProviders()
                            // Clear all test locations
                            try {
                                locationManager.clearTestProviderLocation(LocationManager.GPS_PROVIDER)
                            } catch (_: Exception) { }
                            try {
                                locationManager.clearTestProviderLocation(LocationManager.NETWORK_PROVIDER)
                            } catch (_: Exception) { }
                        } catch (_: Exception) { }
                        
                        // Wait for reset, then start fresh
                        handler.postDelayed({
                            synchronized(mockLock) {
                                // Triple check location hasn't changed
                                if (targetLat == lat && targetLng == lng) {
                                    try {
                                        // Enable test providers fresh
                                        ensureTestProvider(LocationManager.GPS_PROVIDER)
                                        ensureTestProvider(LocationManager.NETWORK_PROVIDER)
                                        
                                        // Enable mock mode
                                        fusedClient.setMockMode(true)
                                        
                                        // Create a NEW runnable instance - this ensures old ones are invalidated
                                        currentRunnable = createMockRunnable()
                                        isMocking = true
                                        
                                        // Start the location updates with the new runnable
                                        handler.removeCallbacksAndMessages(null)
                                        handler.post(currentRunnable!!)
                                        
                                        // Show notification
                                        startForeground(notificationId, createNotification())
                                    } catch (e: Exception) {
                                        isMocking = false
                                        currentRunnable = null
                                    }
                                }
                            }
                        }, 300)
                    } catch (e: Exception) {
                        isMocking = false
                        currentRunnable = null
                    }
                }
            }
        }, 400)
    }

    private fun stopMockingCompletely() {
        synchronized(mockLock) {
            isMocking = false
            // Invalidate current runnable so it stops executing
            currentRunnable = null
            // Remove ALL callbacks to ensure nothing continues running
            handler.removeCallbacksAndMessages(null)
            
            try {
                fusedClient.setMockMode(false)
            } catch (_: Exception) { }
            
            // Only clear if we're starting a new mock - when stopping normally, keep last location
            // This method is called when starting a new mock, so we DO want to clear everything
            try {
                locationManager.setTestProviderEnabled(LocationManager.GPS_PROVIDER, false)
            } catch (_: Exception) { }
            try {
                locationManager.setTestProviderEnabled(LocationManager.NETWORK_PROVIDER, false)
            } catch (_: Exception) { }
            
            // Clear test provider locations when switching locations
            try {
                locationManager.clearTestProviderLocation(LocationManager.GPS_PROVIDER)
            } catch (_: Exception) { }
            try {
                locationManager.clearTestProviderLocation(LocationManager.NETWORK_PROVIDER)
            } catch (_: Exception) { }
            
            // Remove test providers completely when switching locations
            try {
                locationManager.removeTestProvider(LocationManager.GPS_PROVIDER)
            } catch (_: Exception) { }
            try {
                locationManager.removeTestProvider(LocationManager.NETWORK_PROVIDER)
            } catch (_: Exception) { }
            
            // Reset target values for next mock
            targetLat = 0.0
            targetLng = 0.0
        }
    }

    private fun createNotification(): Notification {
        val notificationIntent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, notificationIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        return NotificationCompat.Builder(this, channelId)
            .setContentTitle("Fake GPS Active")
            .setContentText("Mocking location: (${String.format("%.5f", targetLat)}, ${String.format("%.5f", targetLng)})")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    private fun pushLocationToLocationManager(location: Location) {
        // Double check we're still supposed to be mocking this location
        if (!isMocking || currentRunnable == null) {
            return
        }
        
        // Verify the location matches current target (prevent old location updates)
        if (abs(location.latitude - targetLat) > 0.0001 ||
            abs(location.longitude - targetLng) > 0.0001) {
            // Location doesn't match target, don't push it
            return
        }
        
        ensureTestProvider(LocationManager.GPS_PROVIDER)
        ensureTestProvider(LocationManager.NETWORK_PROVIDER)

        val gpsLoc = Location(location).apply { provider = LocationManager.GPS_PROVIDER }
        val netLoc = Location(location).apply { provider = LocationManager.NETWORK_PROVIDER }

        synchronized(mockLock) {
            // Only push if we're still mocking and location matches
            if (isMocking && currentRunnable != null &&
                abs(targetLat - location.latitude) < 0.0001 &&
                abs(targetLng - location.longitude) < 0.0001) {
                try {
                    locationManager.setTestProviderLocation(LocationManager.GPS_PROVIDER, gpsLoc)
                    locationManager.setTestProviderLocation(LocationManager.NETWORK_PROVIDER, netLoc)
                } catch (_: Exception) { }
            }
        }
    }

    private fun ensureTestProvider(provider: String) {
        if (locationManager.getProvider(provider) == null) {
            try {
                locationManager.addTestProvider(
                    provider,
                    false, false, false, false,
                    true, true, true,
                    Criteria.POWER_LOW,
                    Criteria.ACCURACY_FINE
                )
            } catch (_: IllegalArgumentException) { }
        }
        try {
            locationManager.setTestProviderEnabled(provider, true)
        } catch (_: Exception) { }
    }

    private fun disableTestProviders() {
        try { locationManager.setTestProviderEnabled(LocationManager.GPS_PROVIDER, false) } catch (_: Exception) { }
        try { locationManager.setTestProviderEnabled(LocationManager.NETWORK_PROVIDER, false) } catch (_: Exception) { }
    }

    companion object {
        const val ACTION_START_MOCK = "com.example.gpschanger.START_MOCK"
        const val ACTION_STOP_MOCK = "com.example.gpschanger.STOP_MOCK"
    }
}

