package com.example.arenaannouncer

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
 */
class PackListener(private val plugin: ArenaAnnouncerPlugin) : Listener {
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
        offered.remove(event.player.uniqueId)
        plugin.engine.forget(event.player.uniqueId)
    }

    @EventHandler
    fun onServerLoad(event: ServerLoadEvent) {
        plugin.attachExternalAdapters()
    }

    fun clearOffered() {
        offered.clear()
    }

    private fun send(audience: net.kyori.adventure.audience.Audience, id: UUID) {
        val offer = plugin.packOffer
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
