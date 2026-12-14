package com.example.arenaannouncer

import com.destroystokyo.paper.event.player.PlayerConnectionCloseEvent
import io.papermc.paper.event.connection.configuration.AsyncPlayerConnectionConfigureEvent
import net.kyori.adventure.resource.ResourcePackInfo
import net.kyori.adventure.resource.ResourcePackRequest
import net.kyori.adventure.text.Component
import org.bukkit.event.EventHandler
import org.bukkit.event.Listener
import org.bukkit.event.player.PlayerJoinEvent
import org.bukkit.event.player.PlayerQuitEvent
import org.bukkit.event.server.ServerLoadEvent
import java.net.URI
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Java clients get the audio pack during configuration, stacked with
 * `replace(false)` so another server pack is left in place. Join is the
 * fallback when configuration did not run. Bedrock packs are not sent here.
 *
 * A player is offered the pack once per connection. The mark is cleared when
 * the connection closes, not on quit: a player who leaves during
 * configuration (declines a required pack, or closes the game on the
 * download screen) never joins, so no [PlayerQuitEvent] fires for them.
 */
class PackListener internal constructor(
    private val packOffer: () -> PackOffer?,
    private val forget: (UUID) -> Unit,
    private val attachAdapters: () -> Unit,
) : Listener {
    constructor(plugin: ArenaAnnouncerPlugin) : this(
        packOffer = { plugin.packOffer },
        forget = { plugin.engine.forget(it) },
        attachAdapters = { plugin.attachExternalAdapters() },
    )

    private val offered = ConcurrentHashMap.newKeySet<UUID>()

    @EventHandler
    fun onConfigure(event: AsyncPlayerConnectionConfigureEvent) {
        val id = event.connection.profile.id ?: return
        if (!offered.add(id)) return
        send(event.connection.audience, id)
    }

    @EventHandler
    fun onJoin(event: PlayerJoinEvent) {
        if (!offered.add(event.player.uniqueId)) return
        send(event.player, event.player.uniqueId)
    }

    @EventHandler
    fun onQuit(event: PlayerQuitEvent) {
        forget(event.player.uniqueId)
    }

    /** Fires for every closed connection, including one that never reached join. */
    @EventHandler
    fun onConnectionClose(event: PlayerConnectionCloseEvent) {
        offered.remove(event.playerUniqueId)
    }

    @EventHandler
    fun onServerLoad(event: ServerLoadEvent) {
        attachAdapters()
    }

    fun clearOffered() {
        offered.clear()
    }

    private fun send(audience: net.kyori.adventure.audience.Audience, id: UUID) {
        val offer = packOffer()
        if (offer == null) {
            offered.remove(id)
            return
        }
        val uri = try {
            URI.create(offer.url)
        } catch (_: IllegalArgumentException) {
            offered.remove(id)
            return
        }
        val info = ResourcePackInfo.resourcePackInfo(PACK_ID, uri, offer.sha1)
        val request = ResourcePackRequest.resourcePackRequest()
            .packs(info)
            .replace(false)
            .required(offer.required)
            .prompt(Component.text(offer.prompt))
            .build()
        audience.sendResourcePacks(request)
    }

    private companion object {
        val PACK_ID: UUID = UUID.nameUUIDFromBytes(
            "com.example.arenaannouncer.java-pack".toByteArray(Charsets.UTF_8),
        )
    }
}
