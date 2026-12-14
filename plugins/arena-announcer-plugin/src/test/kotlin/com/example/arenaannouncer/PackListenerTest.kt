package com.example.arenaannouncer

import com.destroystokyo.paper.event.player.PlayerConnectionCloseEvent
import com.destroystokyo.paper.profile.PlayerProfile
import io.papermc.paper.connection.PlayerConfigurationConnection
import io.papermc.paper.event.connection.configuration.AsyncPlayerConnectionConfigureEvent
import net.kyori.adventure.audience.Audience
import net.kyori.adventure.resource.ResourcePackRequest
import org.junit.jupiter.api.Test
import java.lang.reflect.Proxy
import java.net.InetSocketAddress
import java.util.UUID
import kotlin.test.assertEquals

class PackListenerTest {
    private val offer = PackOffer(
        url = "https://example.com/announcer.zip",
        sha1 = "0123456789abcdef0123456789abcdef01234567",
        required = true,
        prompt = "Arena announcer sounds",
    )
    private val sent = mutableListOf<ResourcePackRequest>()
    private val listener = PackListener(packOffer = { offer }, forget = {}, attachAdapters = {})

    private inline fun <reified T> proxy(crossinline answer: (String, Array<out Any?>?) -> Any?): T =
        Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { self, method, args ->
            when (method.name) {
                "hashCode" -> System.identityHashCode(self)
                "equals" -> self === args?.firstOrNull()
                "toString" -> T::class.java.simpleName
                else -> answer(method.name, args)
            }
        } as T

    private fun configure(id: UUID) {
        val audience = proxy<Audience> { name, args ->
            if (name == "sendResourcePacks" && args?.size == 1) sent += args[0] as ResourcePackRequest
            null
        }
        val profile = proxy<PlayerProfile> { name, _ -> if (name == "getId") id else null }
        val connection = proxy<PlayerConfigurationConnection> { name, _ ->
            when (name) {
                "getAudience" -> audience
                "getProfile" -> profile
                else -> null
            }
        }
        listener.onConfigure(AsyncPlayerConnectionConfigureEvent(connection))
    }

    private fun close(id: UUID) {
        listener.onConnectionClose(
            PlayerConnectionCloseEvent(id, "Alex", InetSocketAddress("127.0.0.1", 50_000), false),
        )
    }

    @Test
    fun `a player who left during configuration is offered the pack on the next connection`() {
        // Declining a required pack, or closing the game on the download
        // screen, ends the connection before join. No PlayerQuitEvent fires
        // for that player, so the offer must be cleared when the connection
        // closes, or the next connection never sees the pack. Replayed on
        // Paper 26.3 build 277 with a client that left during configuration.
        val id = UUID.randomUUID()

        configure(id)
        assertEquals(1, sent.size)
        assertEquals(true, sent.single().required())

        close(id)
        configure(id)
        assertEquals(2, sent.size)
    }

    @Test
    fun `one connection is offered the pack once`() {
        val id = UUID.randomUUID()
        configure(id)
        configure(id)
        assertEquals(1, sent.size)
    }
}
