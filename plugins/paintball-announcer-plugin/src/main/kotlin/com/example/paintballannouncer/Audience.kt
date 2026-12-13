package com.example.paintballannouncer

internal data class WorldPlayer(val name: String, val world: String)

/** Direct worlds win. A flag timeout with no actor falls back to the match worlds. */
internal fun resolveWorlds(direct: Set<String>, remembered: Set<String>): Set<String> =
    direct.ifEmpty { remembered }

internal fun playersInWorlds(worlds: Set<String>, online: List<WorldPlayer>): List<WorldPlayer> {
    if (worlds.isEmpty()) return emptyList()
    return online.filter { it.world in worlds }
}

/**
 * Worlds that heard the last match start, keyed by arena id. Events run on the
 * server thread, and so do commands, so this map is not shared across threads.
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
