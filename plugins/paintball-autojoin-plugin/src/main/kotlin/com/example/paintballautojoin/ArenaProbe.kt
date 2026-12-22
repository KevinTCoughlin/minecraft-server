package com.example.paintballautojoin

import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.util.UUID

/**
 * Reads the configured arena from a live RPE Paintball plugin without linking
 * against that jar. PaintballAutoJoin stays a soft dependency: a missing
 * method becomes [ArenaSnapshot.unreadable] instead of a crash.
 *
 * The names match `PaintballPlugin.games()`, `GameManager.existing(id)`,
 * `Game.phase()`, `Game.size()`, `Game.active()`, `GamePlayer.isBot()`,
 * `GamePlayer.player()`, and `Player.getUniqueId()` on the pinned 0.5.2 build.
 */
internal fun readArenaSnapshot(paintballPlugin: Any?, arenaId: String): ArenaSnapshot {
    if (paintballPlugin == null || arenaId.isBlank()) return ArenaSnapshot.unreadable
    return try {
        val games = call(paintballPlugin, "games") ?: return ArenaSnapshot.unreadable
        val game = call(games, "existing", arenaId) ?: return ArenaSnapshot.ready(humanPlayers = 0)
        val phase = arenaPhaseOf(call(game, "phase"))
        val humans = (call(game, "size") as? Number)?.toInt() ?: countHumans(game)
        ArenaSnapshot(
            readable = true,
            phase = phase,
            humanPlayers = humans.coerceAtLeast(0),
            starterId = starterId(game),
        )
    } catch (_: RuntimeException) {
        ArenaSnapshot.unreadable
    }
}

private fun countHumans(game: Any): Int {
    val active = call(game, "active") as? Iterable<*> ?: return 0
    return active.count { person -> person != null && call(person, "isBot") != true }
}

private fun starterId(game: Any): UUID? {
    val active = call(game, "active") as? Iterable<*> ?: return null
    for (person in active) {
        if (person == null || call(person, "isBot") == true) continue
        val player = call(person, "player") ?: continue
        val id = call(player, "getUniqueId")
        if (id is UUID) return id
    }
    return null
}

private fun call(target: Any, name: String, vararg args: Any?): Any? {
    val method = findMethod(target, name, args.size) ?: return null
    return invoke(method, target, args)
}

private fun findMethod(target: Any, name: String, parameterCount: Int): Method? =
    target.javaClass.methods.firstOrNull { it.name == name && it.parameterCount == parameterCount }

private fun invoke(method: Method, target: Any, args: Array<out Any?>): Any? = try {
    method.invoke(target, *args)
} catch (_: IllegalAccessException) {
    null
} catch (_: InvocationTargetException) {
    null
} catch (_: IllegalArgumentException) {
    null
}
