package com.mova.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Looper
import androidx.core.content.ContextCompat
import com.mova.analytics.WeatherCode
import com.mova.ui.TemperatureUnit
import com.mova.ui.UnitPrefs
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import kotlin.coroutines.resume

/**
 * The Today-header weather + place readout — twin of `HeaderWeather` in
 * `Strand/App/HeaderWeather.swift` (the "icon · temp · city" slot that rotates with the date,
 * ~3s date / ~4s weather).
 *
 * One-shot by design: a single one-shot fix (a fresh-enough cached fix is reused — a weather
 * lookup needs a town, not a track), one Open-Meteo `current` call and one reverse-geocode,
 * re-armed by the caller on Today entry + a ~30-minute staleness clock. NOT a tracking stream
 * like [LocationTracker].
 *
 * OFFLINE POSTURE: this is the one Today surface that touches the network, and only when the
 * Settings toggle (`mova.todayHeaderWeather`, byte-identical key on iOS) is on AND location
 * permission is held. Toggled off, permission denied, or no network all degrade to the plain
 * date — [fetch] simply returns null and the header never blocks on it.
 */
object HeaderWeather {

    /** The rendered slot content. `text` is preformatted at fetch time ("24° · Mumbai" in display
     *  units) — equivalent to iOS formatting at render, since the line is re-fetched on entry. */
    data class Line(val condition: WeatherCode.Condition, val text: String)

    private val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .build()

    /** ACCESS_FINE_LOCATION covers it; a coarse grant alone (user picked "approximate") is enough
     *  for a weather lookup, so we accept that too rather than leave the feature dead for a grant
     *  that satisfies it. */
    fun hasLocationPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    /**
     * One fix → one forecast call → one geocode. Returns null on ANY failure — permission lost
     * mid-flow, no fix, offline, non-200, parse error — so the caller's header just stays on the
     * date. Same fail-safe posture as [LocationTracker]'s stream simply ending (#101).
     */
    suspend fun fetch(context: Context): Line? {
        val app = context.applicationContext
        val fix = currentFix(app) ?: return null
        val now = fetchCurrent(fix.latitude, fix.longitude) ?: return null
        val place = locality(app, fix.latitude, fix.longitude).orEmpty()
        val temp = WeatherCode.headerTemp(
            now.tempC, UnitPrefs.temperature(app) == TemperatureUnit.FAHRENHEIT)
        return Line(
            condition = WeatherCode.condition(now.code, now.isDay),
            text = if (place.isEmpty()) temp else "$temp · $place",
        )
    }

    private data class Now(val tempC: Double, val code: Int, val isDay: Boolean)

    /** A fresh-enough cached fix, else a bounded one-shot request on the network provider
     *  (city-level, fast — no GPS lock wait). 15s cap so a dead provider can't park the caller. */
    @SuppressLint("MissingPermission") // callers gate on hasLocationPermission; a revoked grant
                                       // surfaces as SecurityException → null below.
    private suspend fun currentFix(context: Context): Location? = withContext(Dispatchers.IO) {
        try {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                ?: return@withContext null
            val cached = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
                .mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }
                .maxByOrNull { it.time }
            if (cached != null && System.currentTimeMillis() - cached.time < 60 * 60 * 1000L) {
                return@withContext cached
            }
            val provider = when {
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) ->
                    LocationManager.NETWORK_PROVIDER
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ->
                    LocationManager.GPS_PROVIDER
                else -> null
            } ?: return@withContext cached
            withTimeoutOrNull(15_000L) {
                suspendCancellableCoroutine<Location?> { cont ->
                    if (Build.VERSION.SDK_INT >= 30) {
                        val signal = CancellationSignal()
                        cont.invokeOnCancellation { signal.cancel() }
                        lm.getCurrentLocation(provider, signal,
                            ContextCompat.getMainExecutor(context)) { loc ->
                            cont.resume(loc)
                        }
                    } else {
                        @Suppress("DEPRECATION")
                        val listener = object : LocationListener {
                            override fun onLocationChanged(loc: Location) {
                                lm.removeUpdates(this)
                                cont.resume(loc)
                            }
                        }
                        @Suppress("DEPRECATION")
                        lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                        cont.invokeOnCancellation { lm.removeUpdates(listener) }
                    }
                }
            } ?: cached
        } catch (e: SecurityException) {
            null
        }
    }

    /** Locality name for the slot — API 33's listener API when present, the blocking call below.
     *  Falls back up the administrative chain when `locality` is absent (rural fixes often carry
     *  only a region), and may still come back null — the header then shows just "24°". */
    private suspend fun locality(context: Context, lat: Double, lon: Double): String? =
        withContext(Dispatchers.IO) {
            if (!Geocoder.isPresent()) return@withContext null
            try {
                val geo = Geocoder(context, Locale.getDefault())
                fun pick(a: android.location.Address) = a.locality ?: a.subAdminArea ?: a.adminArea
                if (Build.VERSION.SDK_INT >= 33) {
                    suspendCancellableCoroutine { cont ->
                        geo.getFromLocation(lat, lon, 1) { list ->
                            cont.resume(list.firstOrNull()?.let(::pick))
                        }
                    }
                } else {
                    @Suppress("DEPRECATION")
                    geo.getFromLocation(lat, lon, 1)?.firstOrNull()?.let(::pick)
                }
            } catch (e: Exception) {
                null
            }
        }

    /** One `current` reading from Open-Meteo (no key, HTTPS only). The response carries WMO
     *  `weather_code` + `is_day`, the same JSON contract the Swift twin parses. */
    private suspend fun fetchCurrent(lat: Double, lon: Double): Now? = withContext(Dispatchers.IO) {
        val url = "https://api.open-meteo.com/v1/forecast" +
            "?latitude=${"%.4f".format(Locale.US, lat)}" +
            "&longitude=${"%.4f".format(Locale.US, lon)}" +
            "&current=temperature_2m,weather_code,is_day&timezone=auto"
        try {
            http.newCall(Request.Builder().url(url).build()).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext null
                val now = JSONObject(resp.body?.string() ?: return@withContext null)
                    .getJSONObject("current")
                Now(now.getDouble("temperature_2m"), now.getInt("weather_code"),
                    now.getInt("is_day") != 0)
            }
        } catch (e: Exception) {
            null
        }
    }
}
