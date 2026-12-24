package com.nuvio.app.features.servers

import com.nuvio.app.features.downloads.downloadFileExtension
import com.nuvio.app.features.streams.hasActions
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ServerDownloadsTest {
    @AfterTest
    fun tearDown() = removeFakeServer()

    @Test
    fun resolvesAServerStreamWithoutStartingPlayback() = runTest {
        val provider = FakeServerProvider()
        val connection = installFakeServer(provider)
        val stream = ServerStreams.candidates(ServerItemRef(connection.id, "42")).single()
        assertTrue(stream.hasActions)

        val resolved = ServerDownloads.resolve(stream)

        assertEquals("https://fake.example/src-42/file", resolved.playableDirectUrl)
        assertEquals(mapOf("Authorization" to "token"), resolved.behaviorHints.proxyHeaders?.request)
        assertEquals(listOf("eng"), resolved.externalSubtitles.map { it.language })
        assertEquals("item-42.mkv", resolved.behaviorHints.filename)
        assertTrue(provider.playbackRequests.isEmpty())
        assertFalse(ServerPlayback.isServerSource(resolved.url))
    }

    @Test
    fun keepsTheServerFilesExtension() {
        val url = "https://media.example.com/Items/abc/Download"
        assertEquals("mkv", downloadFileExtension(url, "Movie #1 (2020).mkv"))
        assertEquals("mp4", downloadFileExtension(url, null))
        assertEquals("mp4", downloadFileExtension(url, "Movie"))
        assertEquals("webm", downloadFileExtension("https://cdn.example.com/a.webm?x=1.mkv#b", null))
    }

    @Test
    fun webPageOnlyCarriesTheTokenWhenTheClientCanUseIt() {
        val shared = serverWebPage(installFakeServer(FakeServerProvider(webClientSharesSession = true)))
        assertEquals("https://fake.example/web/", shared.url)
        assertEquals("server-1", shared.serverId)
        assertEquals("user-1", shared.userId)
        assertEquals("token", shared.token)
        assertFalse("token" in shared.toString())

        assertNull(serverWebPage(installFakeServer(FakeServerProvider())).token)
    }
}
