package pk.cinejoy.tv

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ParserException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit
import kotlin.math.min

@OptIn(UnstableApi::class)
object ResilientNetworkClient {

    class ResilientLoadErrorPolicy : DefaultLoadErrorHandlingPolicy() {
        override fun getMinimumLoadableRetryCount(dataType: Int): Int {
            return 3
        }

        override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
            val ex = loadErrorInfo.exception
            if (ex is ParserException) {
                return C.TIME_UNSET
            }
            if (ex is HttpDataSource.InvalidResponseCodeException) {
                val code = ex.responseCode
                if (code == 403 || code == 404 || code == 410) {
                    return C.TIME_UNSET
                }
            }
            val exponent = min(maxOf(loadErrorInfo.errorCount - 1, 0), 3)
            return min(300L * (1L shl exponent), 2400L)
        }
    }

    @Volatile
    private var clientInitialized = false

    val okHttpClient: OkHttpClient by lazy {
        clientInitialized = true
        OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .followRedirects(true)
            .followSslRedirects(false)
            .connectionPool(ConnectionPool(5, 5, TimeUnit.MINUTES))
            .build()
    }

    fun isInitialized(): Boolean = clientInitialized

    fun evictIdleConnectionsIfInitialized() {
        if (!clientInitialized) {
            return
        }
        try {
            okHttpClient.connectionPool.evictAll()
        } catch (_: Throwable) {
        }
    }
}
