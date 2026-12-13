package com.example.arenaannouncer

import java.util.UUID

internal data class WorldPlayer(val name: String, val world: String)

internal data class OnlinePlayer(val id: UUID, val name: String, val world: String)

/** Direct worlds win. A flag timeout with no actor falls back to the match worlds. */
internal fun resolveWorlds(direct: Set<String>, remembered: Set<String>): Set<String> =
    direct.ifEmpty { remembered }

internal fun playersInWorlds(worlds: Set<String>, online: List<WorldPlayer>): List<WorldPlayer> {
    if (worlds.isEmpty()) return emptyList()
    return online.filter { it.world in worlds }
}

internal fun audienceFor(
    context: AnnouncerContext,
    online: List<OnlinePlayer>,
    sender: OnlinePlayer?,
): List<OnlinePlayer> {
    if (context.everyone) return online
    if (context.worlds.isNotEmpty()) return online.filter { it.world in context.worlds }
    if (context.players.isNotEmpty()) {
        val wanted = context.players.map { it.lowercase() }.toSet()
        return online.filter { it.name.lowercase() in wanted }
    }
    return listOfNotNull(sender)
}

/**
 * Worlds that heard the last match start, keyed by arena id. Events and
 * commands run on the server thread, so this map is not shared across threads.
 */
internal class ArenaWorlds {
    private val worlds = linkedMapOf<String, Set<String>>()

    fun remember(arenaId: String, worldNames: Set<String>) {
        if (worldNames.isEmpty()) return
        worlds[arenaId] = worldNames
    }

    fun recall(arenaId: String): Set<String> = worlds[arenaId].orEmpty()

    fun forget(arenaId: String) {
        worlds.remove(arenaId)
    }
}
