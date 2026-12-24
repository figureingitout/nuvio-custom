package com.nuvio.app.features.servers

import com.nuvio.app.features.streams.StreamItem
import com.nuvio.app.features.streams.StreamProxyHeaders
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.servers_download_failed
import nuvio.composeapp.generated.resources.servers_download_forbidden
import org.jetbrains.compose.resources.getString

internal object ServerDownloads {
    /** Fills in the address and headers for downloading [stream]'s original file from its server. */
    suspend fun resolve(stream: StreamItem): StreamItem {
        val target = stream.serverTarget ?: return stream
        val source = ServerRepository.call(target.item.connectionId) { provider, session ->
            provider.downloadSource(session, target)
        }
        return stream.copy(
            url = source.url,
            externalSubtitles = source.subtitles + stream.externalSubtitles,
            behaviorHints = stream.behaviorHints.copy(
                proxyHeaders = source.headers.takeIf { it.isNotEmpty() }?.let { StreamProxyHeaders(request = it) },
            ),
        )
    }
}

internal suspend fun Throwable.serverDownloadMessage(): String = getString(
    when (val failure = serverFailure()) {
        ServerFailure.FORBIDDEN -> Res.string.servers_download_forbidden
        ServerFailure.FAILED -> Res.string.servers_download_failed
        else -> failure.message()
    },
)
