package com.nuvio.app.features.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Language
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalUriHandler
import com.nuvio.app.features.servers.ServerConnection
import com.nuvio.app.features.servers.presentServerWebPage
import com.nuvio.app.features.servers.serverWebPage
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.servers_open_web
import nuvio.composeapp.generated.resources.servers_open_web_description
import org.jetbrains.compose.resources.stringResource

/** Opens everything on [connection], including what Nuvio has no screens for. */
@Composable
internal fun ServerWebClientRow(connection: ServerConnection, isTablet: Boolean) {
    val uriHandler = LocalUriHandler.current
    SettingsNavigationRow(
        title = stringResource(Res.string.servers_open_web),
        description = stringResource(Res.string.servers_open_web_description, connection.name),
        icon = Icons.Rounded.Language,
        enabled = connection.enabled,
        isTablet = isTablet,
        onClick = {
            val page = serverWebPage(connection)
            if (!presentServerWebPage(page)) runCatching { uriHandler.openUri(page.url) }
        },
    )
}
