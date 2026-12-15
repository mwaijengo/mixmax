package uz.shs.better_player_plus

import android.net.Uri
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource

internal object DataSourceUtils {
    private const val CHROME_USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/130.0.6723.107 Mobile Safari/537.36"
    private const val CONNECT_TIMEOUT_MS = 12_000
    private const val READ_TIMEOUT_MS = 20_000

    @JvmStatic
    fun getUserAgent(headers: Map<String, String>?): String {
        val fromHeaders = headers?.entries
            ?.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }
            ?.value
            ?.trim()
            ?.takeIf { it.isNotEmpty() && !it.lowercase().startsWith("mixmax/") }
        return fromHeaders ?: CHROME_USER_AGENT
    }

    @JvmStatic
    fun getDataSourceFactory(
        userAgent: String?,
        headers: Map<String, String>?
    ): HttpDataSource.Factory {
        val effectiveUa = userAgent?.trim()
            ?.takeIf { it.isNotEmpty() && !it.lowercase().startsWith("mixmax/") }
            ?: CHROME_USER_AGENT
        val factory = DefaultHttpDataSource.Factory()
            .setUserAgent(effectiveUa)
            .setAllowCrossProtocolRedirects(true)
            .setKeepPostFor302Redirects(true)
            .setConnectTimeoutMs(CONNECT_TIMEOUT_MS)
            .setReadTimeoutMs(READ_TIMEOUT_MS)

        val cleaned = LinkedHashMap<String, String>()
        headers?.forEach { (rawKey, rawVal) ->
            val k = rawKey.trim()
            val v = rawVal.trim()
            if (k.isNotEmpty() && v.isNotEmpty()) {
                cleaned.keys.firstOrNull { it.equals(k, ignoreCase = true) }?.let(cleaned::remove)
                cleaned[k] = v
            }
        }
        cleaned.keys.firstOrNull { it.equals("User-Agent", ignoreCase = true) }?.let(cleaned::remove)
        cleaned["User-Agent"] = effectiveUa
        if (cleaned.keys.none { it.equals("Accept", ignoreCase = true) }) {
            cleaned["Accept"] = "*/*"
        }
        if (cleaned.keys.none { it.equals("Connection", ignoreCase = true) }) {
            cleaned["Connection"] = "keep-alive"
        }
        factory.setDefaultRequestProperties(cleaned)
        return factory
    }

    @JvmStatic
    fun isHTTP(uri: Uri?): Boolean {
        if (uri == null || uri.scheme == null) {
            return false
        }
        val scheme = uri.scheme
        return scheme.equals("http", ignoreCase = true) || scheme.equals("https", ignoreCase = true)
    }
}
