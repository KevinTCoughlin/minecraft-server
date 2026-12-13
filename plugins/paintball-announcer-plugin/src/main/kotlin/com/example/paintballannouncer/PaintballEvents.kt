package com.example.paintballannouncer

import org.bukkit.entity.Player
import org.bukkit.event.Event
import org.bukkit.event.EventPriority
import org.bukkit.event.Listener
import org.bukkit.plugin.EventExecutor
import org.bukkit.plugin.Plugin
import java.util.logging.Logger

/**
 * Event classes on `KevinTCoughlin/rpe-paintball` branch `cursor/game-event-hooks-888b`.
 * They are loaded from that plugin at runtime. This jar does not bundle them.
 */
internal val PAINTBALL_EVENT_CLASSES: List<Pair<String, String>> = listOf(
    "PaintballHitEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballHitEvent",
    "PaintballKillEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballKillEvent",
    "PaintballMatchStartEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballMatchStartEvent",
    "PaintballMatchEndEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballMatchEndEvent",
    "PaintballFlagEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballFlagEvent",
)

internal class EventBridge(
    private val plugin: PaintballAnnouncerPlugin,
    private val arenaWorlds: ArenaWorlds = ArenaWorlds(),
) {
    private val logged = mutableSetOf<String>()

    fun handle(simpleName: String, event: Any) {
        if (!plugin.isEnabled) return
        try {
            when (simpleName) {
                "PaintballHitEvent" -> onHit(event)
                "PaintballKillEvent" -> onKill(event)
                "PaintballMatchStartEvent" -> onStart(event)
                "PaintballMatchEndEvent" -> onEnd(event)
                "PaintballFlagEvent" -> onFlag(event)
            }
        } catch (ex: Exception) {
            warnOnce(simpleName, "PaintballAnnouncer skipped a $simpleName callout (${ex.javaClass.simpleName}).")
        }
    }

    private fun onHit(event: Any) {
        val snap = readHit(event)
        if (!selectHit(snap.shooter.bot, plugin.settings)) return
        val player = snap.shooter.player as? Player ?: return
        if (!player.isOnline) return
        val presentation = present(
            settings = plugin.settings,
            cue = Cue.HIT,
            also = emptyList(),
            tokens = tokens(event, snap.weapon),
            lethal = snap.lethal,
        ) ?: return
        playResolved(player, presentation)
    }

    private fun onKill(event: Any) {
        val snap = readKill(event)
        val callout = selectKill(
            KillFacts(
                firstBlood = snap.firstBlood,
                multiKill = snap.multiKill,
                killerStreak = snap.killerStreak,
                shutdown = snap.shutdown,
                killerBot = snap.killer.bot,
                victimBot = snap.victim.bot,
            ),
            plugin.settings,
        ) ?: return
        val presentation = present(
            settings = plugin.settings,
            cue = callout.primary,
            also = callout.also,
            tokens = tokens(event, snap.weapon) + mapOf(
                "killer" to displayName(snap.killer.name, "Someone"),
                "victim" to displayName(snap.victim.name, "Someone"),
            ),
            lethal = false,
        ) ?: return
        announce(worldsOf(snap.killer.player, snap.victim.player), snap.arenaId, presentation)
    }

    private fun onStart(event: Any) {
        val snap = readMatchStart(event)
        val worlds = snap.people.filterNot { it.bot }.mapNotNull { worldNameOf(it.player) }.toSet()
        arenaWorlds.remember(snap.arenaId, worlds)
        val cue = selectMatchStart(plugin.settings) ?: return
        val presentation = present(plugin.settings, cue, emptyList(), tokens(event, weapon = null), lethal = false)
            ?: return
        announce(worlds, snap.arenaId, presentation)
    }

    private fun onEnd(event: Any) {
        val snap = readMatchEnd(event)
        val cue = selectMatchEnd(
            MatchEndFacts(
                abandoned = snap.abandoned,
                winner = !snap.winnerLabel.isNullOrBlank(),
                champion = snap.champion != null,
            ),
            plugin.settings,
        )
        if (cue != null) {
            val presentation = present(
                settings = plugin.settings,
                cue = cue,
                also = emptyList(),
                tokens = tokens(event, weapon = null) + mapOf(
                    "team" to displayName(snap.winnerLabel, "The team"),
                    "champion" to displayName(snap.champion?.name, "The champion"),
                ),
                lethal = false,
            )
            if (presentation != null) {
                val worlds = snap.people.filterNot { it.bot }.mapNotNull { worldNameOf(it.player) }.toSet()
                announce(worlds, snap.arenaId, presentation)
            }
        }
        arenaWorlds.forget(snap.arenaId)
    }

    private fun onFlag(event: Any) {
        val snap = readFlag(event)
        val cue = selectFlag(
            action = snap.action,
            actorPresent = snap.actor != null,
            actorBot = snap.actorBot,
            settings = plugin.settings,
        ) ?: return
        val actor = displayName(snap.actor?.name ?: snap.flagLabel, "")
        val presentation = present(
            settings = plugin.settings,
            cue = cue,
            also = emptyList(),
            tokens = tokens(event, weapon = null) + mapOf(
                "actor" to actor,
                "flag" to displayName(snap.flagLabel, ""),
                "killer" to actor,
            ),
            lethal = false,
        ) ?: return
        announce(worldsOf(snap.actor?.player), snap.arenaId, presentation)
    }

    private fun announce(direct: Set<String>, arenaId: String, presentation: Presentation) {
        val worlds = resolveWorlds(direct, arenaWorlds.recall(arenaId))
        val names = playersInWorlds(worlds, onlinePlayers()).map { it.name }.toSet()
        if (names.isEmpty()) return
        plugin.server.onlinePlayers
            .filter { it.name in names }
            .forEach { playResolved(it, presentation) }
    }

    private fun onlinePlayers(): List<WorldPlayer> =
        plugin.server.onlinePlayers.map { WorldPlayer(it.name, it.world.name) }

    private fun worldsOf(vararg players: Any?): Set<String> =
        players.mapNotNull { worldNameOf(it) }.toSet()

    private fun tokens(event: Any, weapon: String?): Map<String, String> = mapOf(
        "mode" to modeLabel(event),
        "weapon" to (weapon ?: ""),
    )

    private fun warnOnce(key: String, message: String) {
        if (logged.add(key)) plugin.logger.warning(message)
    }
}

internal fun findPaintball(plugin: Plugin): Plugin? {
    plugin.server.pluginManager.getPlugin("RPEPaintball")?.let { return it }
    return plugin.server.pluginManager.plugins.firstOrNull { it.name.equals("RPEPaintball", ignoreCase = true) }
}

internal fun loadEvent(loaders: List<ClassLoader>, className: String): Class<*>? {
    for (loader in loaders) {
        try {
            return Class.forName(className, true, loader)
        } catch (_: ClassNotFoundException) {
            continue
        } catch (_: LinkageError) {
            continue
        }
    }
    return null
}

internal fun registerPaintballEvents(plugin: PaintballAnnouncerPlugin, logger: Logger): HookResult {
    val paintball = findPaintball(plugin)
    if (paintball == null) {
        return HookResult(pluginPresent = false, registered = emptyList(), missing = emptyList())
    }
    val selfLoader = plugin.javaClass.classLoader
    val loaders = listOfNotNull(paintball.javaClass.classLoader, selfLoader).distinct()
    val bridge = EventBridge(plugin)
    val listener = object : Listener {}
    val registered = mutableListOf<String>()
    val missing = mutableListOf<String>()
    for ((simple, className) in PAINTBALL_EVENT_CLASSES) {
        val loaded = loadEvent(loaders, className)
        if (loaded == null || !Event::class.java.isAssignableFrom(loaded)) {
            missing += simple
            continue
        }
        if (registerOne(plugin, listener, bridge, loaded, simple, logger)) {
            registered += simple
        } else {
            missing += simple
        }
    }
    return HookResult(pluginPresent = true, registered = registered, missing = missing)
}

private fun registerOne(
    plugin: Plugin,
    listener: Listener,
    bridge: EventBridge,
    loaded: Class<*>,
    simple: String,
    logger: Logger,
): Boolean {
    @Suppress("UNCHECKED_CAST")
    val eventClass = loaded as Class<out Event>
    return try {
        plugin.server.pluginManager.registerEvent(
            eventClass,
            listener,
            EventPriority.NORMAL,
            EventExecutor { _, event -> bridge.handle(simple, event) },
            plugin,
            true,
        )
        true
    } catch (ex: Exception) {
        logger.warning(
            "PaintballAnnouncer could not listen for $simple (${ex.javaClass.simpleName}).",
        )
        false
    }
}
