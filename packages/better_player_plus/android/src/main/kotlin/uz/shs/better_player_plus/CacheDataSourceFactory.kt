package uz.shs.better_player_plus

import android.content.Context
import android.net.Uri
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.CacheDataSink
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter

/**
 * Smart LRU segment cache that mirrors JamboPlus [StreamHttpClient]:
 * - Never caches live playlists or manifests (`.m3u8`, `.mpd`, `/live/`, `playlist`, `manifest`)
 *   so live streams stay fresh and never loop stale playlists.
 * - Caches media segments with [CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR] for smoother
 *   playback and instant seek/rebuffer recovery.
 */
internal class CacheDataSourceFactory(
    private val context: Context,
    private val maxCacheSize: Long,
    private val maxFileSize: Long,
    upstreamDataSource: DataSource.Factory?
) : DataSource.Factory {
    private var defaultDatasourceFactory: DefaultDataSource.Factory? = null

    init {
        val bandwidthMeter = DefaultBandwidthMeter.Builder(context).build()
        upstreamDataSource?.let {
            defaultDatasourceFactory = DefaultDataSource.Factory(context, upstreamDataSource)
            defaultDatasourceFactory?.setTransferListener(bandwidthMeter)
        }
    }

    fun createCacheDataSource(): CacheDataSource {
        val upstreamFactory = defaultDatasourceFactory
            ?: DefaultDataSource.Factory(context)
        val betterPlayerCache = BetterPlayerCache.createCache(context, maxCacheSize)
            ?: throw IllegalStateException("Cache can't be null.")
        return CacheDataSource(
            betterPlayerCache,
            upstreamFactory.createDataSource(),
            FileDataSource(),
            CacheDataSink(betterPlayerCache, maxFileSize),
            CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR,
            null
        )
    }

    override fun createDataSource(): DataSource {
        val upstreamFactory = defaultDatasourceFactory
            ?: DefaultDataSource.Factory(context)
        val upstreamSource = upstreamFactory.createDataSource()
        if (BetterPlayerCache.createCache(context, maxCacheSize) == null) {
            return upstreamSource
        }
        val cacheSource = createCacheDataSource()

        return object : DataSource {
            private var activeSource: DataSource = upstreamSource

            override fun addTransferListener(transferListener: TransferListener) {
                cacheSource.addTransferListener(transferListener)
                upstreamSource.addTransferListener(transferListener)
            }

            override fun open(dataSpec: DataSpec): Long {
                val uriStr = dataSpec.uri.toString().lowercase()
                val path = dataSpec.uri.path?.lowercase().orEmpty()
                val isPlaylistOrManifest = uriStr.contains(".m3u8") ||
                    uriStr.contains(".mpd") ||
                    uriStr.contains("/live/") ||
                    uriStr.contains("playlist") ||
                    uriStr.contains("manifest") ||
                    path.endsWith(".m3u8") ||
                    path.endsWith(".m3u") ||
                    path.endsWith(".mpd")
                activeSource = if (isPlaylistOrManifest) upstreamSource else cacheSource
                return activeSource.open(dataSpec)
            }

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
                activeSource.read(buffer, offset, length)

            override fun getUri(): Uri? = activeSource.uri

            override fun getResponseHeaders(): Map<String, List<String>> =
                activeSource.responseHeaders

            override fun close() {
                activeSource.close()
            }
        }
    }
}
