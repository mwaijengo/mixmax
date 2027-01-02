package com.mixmax.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.ConnectionPool
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Shared OkHttp client and Media3 DataSource factory for live video & radio streams.
 *
 * Key reliability guarantees:
 * - In-memory [CookieJar] preserves CDN/gateway session cookies (`Set-Cookie` on manifests ->
 *   subsequent playlist refreshes & segments) without breaking explicit `Cookie` headers.
 * - HTTP/2 ping keep-alive prevents mobile carrier NATs from silently killing streams after
 *   15–30 seconds of playback.
 * - Strips hop-by-hop `Connection` header so HTTP/2 CDNs never reset streams with PROTOCOL_ERROR.
 * - Live streams intentionally bypass disk `SimpleCache`: live manifests, cyclic segment names
 *   (`0.ts..5.ts`), and infinite progressive TS streams must never be served stale or locked on disk.
 */
@OptIn(UnstableApi::class)
object StreamHttpClient {
    private const val CONNECT_TIMEOUT_SEC = 15L
    private const val READ_TIMEOUT_SEC = 25L
    private const val WRITE_TIMEOUT_SEC = 15L

    private class MemoryCookieJar : CookieJar {
        private val store = ConcurrentHashMap<String, MutableList<Cookie>>()

        override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
            if (cookies.isEmpty()) return
            val now = System.currentTimeMillis()
            for (incoming in cookies) {
                val domainKey = incoming.domain.lowercase().ifBlank { url.host.lowercase() }
                val list = store.computeIfAbsent(domainKey) { mutableListOf() }
                synchronized(list) {
                    list.removeAll { it.expiresAt < now }
                    list.removeAll {
                        it.name == incoming.name &&
                            it.domain == incoming.domain &&
                            it.path == incoming.path
                    }
                    if (incoming.expiresAt >= now) {
                        list.add(incoming)
                    }
                    // Keep memory bounded across long sessions.
                    if (list.size > 64) {
                        list.subList(0, list.size - 64).clear()
                    }
                }
            }
        }

        override fun loadForRequest(url: HttpUrl): List<Cookie> {
            val now = System.currentTimeMillis()
            val matched = mutableListOf<Cookie>()
            val host = url.host.lowercase()
            // Match exact host and parent domains saved under cookie domain/host.
            for ((key, list) in store) {
                if (host != key && !host.endsWith(".$key")) continue
                synchronized(list) {
                    val iter = list.iterator()
                    while (iter.hasNext()) {
                        val c = iter.next()
                        if (c.expiresAt < now) {
                            iter.remove()
                        } else if (c.matches(url)) {
                            matched.add(c)
                        }
                    }
                }
            }
            return matched
        }

        fun clear() {
            store.clear()
        }
    }

    private val cookieJar = MemoryCookieJar()

    val okHttpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(CONNECT_TIMEOUT_SEC, TimeUnit.SECONDS)
            .readTimeout(READ_TIMEOUT_SEC, TimeUnit.SECONDS)
            .writeTimeout(WRITE_TIMEOUT_SEC, TimeUnit.SECONDS)
            .pingInterval(20, TimeUnit.SECONDS)
            .connectionPool(ConnectionPool(8, 2, TimeUnit.MINUTES))
            .cookieJar(cookieJar)
            .retryOnConnectionFailure(true)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }

    fun clearCookies() {
        cookieJar.clear()
    }

    fun dataSourceFactory(headers: Map<String, String>): HttpDataSource.Factory {
        val userAgent = headers.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }
            ?.value
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !PlaybackHttpHeaders.isLegacyUserAgent(it) }
            ?: PlaybackHttpHeaders.USER_AGENT

        // Strip hop-by-hop headers (like Connection: keep-alive) that violate HTTP/2 (RFC 9113)
        // and cause strict CDNs to reset streams after a few seconds. OkHttp manages pooling itself.
        val cleanHeaders = LinkedHashMap<String, String>()
        for ((k, v) in headers) {
            val lower = k.trim().lowercase()
            if (lower == "connection" || lower == "keep-alive" || lower == "transfer-encoding") continue
            if (k.isNotBlank() && v.isNotBlank()) {
                cleanHeaders[k] = v
            }
        }

        return OkHttpDataSource.Factory(okHttpClient)
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(cleanHeaders)
    }

    /**
     * Direct network DataSource factory for live & adaptive streams.
     * Kept as a method for API compatibility while bypassing disk SimpleCache
     * (which previously cached extensionless live playlists and cyclic `.ts` segments,
     * causing playback to freeze or fail after ~10–20 seconds).
     */
    fun cachedDataSourceFactory(@Suppress("UNUSED_PARAMETER") context: Context, headers: Map<String, String>): DataSource.Factory {
        return dataSourceFactory(headers)
    }
}
