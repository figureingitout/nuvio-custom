package com.nuvio.app.features.servers

import com.nuvio.app.core.sync.SyncClientIdentity

/** The server's own web client, which covers everything Nuvio has no native screens for. */
internal data class ServerWebPage(
    val url: String,
    val address: String,
    val name: String,
    val serverId: String,
    val userId: String,
    val deviceId: String,
    /** Null when the page has to ask for a password itself. */
    val token: String?,
) {
    override fun toString(): String = "ServerWebPage(url=$url)"
}

internal fun serverWebPage(connection: ServerConnection): ServerWebPage {
    val sharesSession = ServerRepository.provider(connection)?.webClientSharesSession == true
    return ServerWebPage(
        url = connection.address.trimEnd('/') + "/web/",
        address = connection.address.trimEnd('/'),
        name = connection.name,
        serverId = connection.remoteServerId,
        userId = connection.remoteUserId,
        deviceId = SyncClientIdentity.currentClientId(),
        token = if (sharesSession) ServerRepository.session(connection.id)?.token else null,
    )
}

/** Shows [page] inside the app. Returns false where the browser has to open it instead. */
internal expect fun presentServerWebPage(page: ServerWebPage): Boolean
