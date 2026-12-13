package com.example.arenaannouncer

import org.bukkit.entity.Entity
import org.bukkit.entity.Player
import org.bukkit.entity.Projectile
import org.bukkit.event.Event
import org.bukkit.event.EventPriority
import org.bukkit.event.HandlerList
import org.bukkit.event.Listener
import org.bukkit.event.entity.EntityDamageByEntityEvent
import org.bukkit.event.entity.PlayerDeathEvent
import org.bukkit.plugin.EventExecutor
import org.bukkit.plugin.Plugin
import java.util.logging.Logger

internal data class HookResult(
    val pluginPresent: Boolean,
    val registered: List<String>,
    val missing: List<String>,
)

internal val PAINTBALL_EVENT_CLASSES: List<Pair<String, String>> = listOf(
    "PaintballHitEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballHitEvent",
    "PaintballKillEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballKillEvent",
    "PaintballMatchStartEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballMatchStartEvent",
    "PaintballMatchEndEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballMatchEndEvent",
    "PaintballFlagEvent" to "ai.resourcepack.addons.paintball.api.event.PaintballFlagEvent",
)

/**
 * Optional event names. A Garrote build that does not ship these classes stays
 * quiet. The supported hook is [AnnouncerAPI.trigger] or an [AnnouncerAdapter]
 * registered with Bukkit's services manager.
 */
internal val GARROTE_EVENT_CLASSES: List<Pair<String, String>> = listOf(
    "GarroteHitEvent" to "com.example.garrote.api.event.GarroteHitEvent",
    "GarroteKillEvent" to "com.example.garrote.api.event.GarroteKillEvent",
    "GarroteMatchStartEvent" to "com.example.garrote.api.event.GarroteMatchStartEvent",
    "GarroteMatchEndEvent" to "com.example.garrote.api.event.GarroteMatchEndEvent",
)

internal fun paintballHookMessage(result: HookResult): String = when {
    !result.pluginPresent ->
        "Paintball adapter is dormant: RPEPaintball is not installed. " +
            "/announcer test still previews a cue."
    result.registered.isEmpty() ->
        "Paintball adapter is dormant: RPEPaintball is installed, but " +
            "ai.resourcepack.addons.paintball.api.event is missing. Update RPEPaintball to a build " +
            "with the game event hooks. /announcer test still previews a cue."
    result.missing.isEmpty() ->
        "Paintball adapter is listening for ${result.registered.joinToString(", ")}."
    else ->
        "Paintball adapter is listening for ${result.registered.joinToString(", ")}. " +
            "Not found: ${result.missing.joinToString(", ")}."
}

internal fun garroteHookMessage(result: HookResult): String = when {
    !result.pluginPresent ->
        "Garrote adapter is dormant: Garrote is not installed. " +
            "A Garrote plugin can call AnnouncerAPI.trigger or register an AnnouncerAdapter."
    result.registered.isEmpty() ->
        "Garrote is installed, but no announcer events were found. " +
            "Call AnnouncerAPI.trigger or register an AnnouncerAdapter."
    result.missing.isEmpty() ->
        "Garrote adapter is listening for ${result.registered.joinToString(", ")}."
    else ->
        "Garrote adapter is listening for ${result.registered.joinToString(", ")}. " +
            "Not found: ${result.missing.joinToString(", ")}."
}

internal fun vanillaPvpStatus(settings: VanillaPvPSettings): String = when {
    settings.mode != VanillaPvPMode.ALLOWLIST || settings.worlds.isEmpty() ->
        "VanillaPvP is off. Set adapters.vanilla-pvp.mode to allowlist and list world names to announce PvP there."
    else -> "VanillaPvP is listening in ${settings.worlds.sorted().joinToString(", ")}."
}

internal fun findNamedPlugin(plugin: Plugin, name: String): Plugin? {
    plugin.server.pluginManager.getPlugin(name)?.let { return it }
    return plugin.server.pluginManager.plugins.firstOrNull { it.name.equals(name, ignoreCase = true) }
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

internal fun registerReflectedEvents(
    plugin: Plugin,
    bridge: (String, Any) -> Unit,
    classes: List<Pair<String, String>>,
    loaders: List<ClassLoader>,
    logger: Logger,
    label: String,
): HookResult {
    val listener = object : Listener {}
    val registered = mutableListOf<String>()
    val missing = mutableListOf<String>()
    for ((simple, className) in classes) {
        val loaded = loadEvent(loaders, className)
        if (loaded == null || !Event::class.java.isAssignableFrom(loaded)) {
            missing += simple
            continue
        }
        if (registerOne(plugin, listener, bridge, loaded, simple, logger, label)) {
            registered += simple
        } else {
            missing += simple
        }
    }
    return HookResult(pluginPresent = true, registered = registered, missing = missing)
}

internal fun playerAttacker(damager: Entity): Player? = when (damager) {
    is Player -> damager
    is Projectile -> damager.shooter as? Player
    else -> null
}

internal class PaintballBridge(
    private val plugin: ArenaAnnouncerPlugin,
    private val enabled: () -> Boolean = { plugin.engine.settings.paintballEnabled },
) {
    private val arenaWorlds = ArenaWorlds()
    private val logged = mutableSetOf<String>()

    fun handle(simpleName: String, event: Any) {
        if (!plugin.isEnabled || !enabled()) return
        try {
            when (simpleName) {
                "PaintballHitEvent" -> onHit(event)
                "PaintballKillEvent" -> onKill(event)
                "PaintballMatchStartEvent" -> onStart(event)
                "PaintballMatchEndEvent" -> onEnd(event)
                "PaintballFlagEvent" -> onFlag(event)
            }
        } catch (ex: Exception) {
            warnOnce(simpleName, "ArenaAnnouncer skipped a $simpleName callout (${ex.javaClass.simpleName}).")
        }
    }

    private fun onHit(event: Any) {
        val snap = readHit(event)
        if (!selectHit(snap.shooter.bot, plugin.engine.settings)) return
        val player = snap.shooter.player as? Player ?: return
        if (!player.isOnline) return
        plugin.playFor(
            player,
            listOf(Cue.HIT),
            tokens(event, snap.weapon),
            lethal = snap.lethal,
        )
    }

    private fun onKill(event: Any) {
        val snap = readKill(event)
        val cues = selectKillCues(
            KillFacts(
                firstBlood = snap.firstBlood,
                multiKill = snap.multiKill,
                killerStreak = snap.killerStreak,
                shutdown = snap.shutdown,
                killerBot = snap.killer.bot,
                victimBot = snap.victim.bot,
            ),
            plugin.engine.settings,
        )
        if (cues.isEmpty()) return
        send(
            worldsOf(snap.killer.player, snap.victim.player),
            snap.arenaId,
            cues,
            tokens(event, snap.weapon) + mapOf(
                "killer" to displayName(snap.killer.name, "Someone"),
                "victim" to displayName(snap.victim.name, "Someone"),
            ),
        )
    }

    private fun onStart(event: Any) {
        val snap = readMatchStart(event)
        val worlds = snap.people.filterNot { it.bot }.mapNotNull { worldNameOf(it.player) }.toSet()
        arenaWorlds.remember(snap.arenaId, worlds)
        val cue = selectMatchStart(plugin.engine.settings) ?: return
        send(worlds, snap.arenaId, listOf(cue), tokens(event, weapon = null))
    }

    private fun onEnd(event: Any) {
        val snap = readMatchEnd(event)
        val cue = selectMatchEnd(
            MatchEndFacts(
                abandoned = snap.abandoned,
                winner = !snap.winnerLabel.isNullOrBlank(),
                champion = snap.champion != null,
            ),
            plugin.engine.settings,
        )
        if (cue != null) {
            send(
                snap.people.filterNot { it.bot }.mapNotNull { worldNameOf(it.player) }.toSet(),
                snap.arenaId,
                listOf(cue),
                tokens(event, weapon = null) + mapOf(
                    "team" to displayName(snap.winnerLabel, "The team"),
                    "champion" to displayName(snap.champion?.name, "The champion"),
                ),
            )
        }
        arenaWorlds.forget(snap.arenaId)
    }

    private fun onFlag(event: Any) {
        val snap = readFlag(event)
        val cue = selectFlag(
            action = snap.action,
            actorPresent = snap.actor != null,
            actorBot = snap.actorBot,
            settings = plugin.engine.settings,
        ) ?: return
        val actor = displayName(snap.actor?.name ?: snap.flagLabel, "")
        send(
            worldsOf(snap.actor?.player),
            snap.arenaId,
            listOf(cue),
            tokens(event, weapon = null) + mapOf(
                "actor" to actor,
                "flag" to displayName(snap.flagLabel, ""),
                "killer" to actor,
            ),
        )
    }

    private fun send(direct: Set<String>, arenaId: String, cues: List<Cue>, tokens: Map<String, String>) {
        plugin.broadcast(cues, resolveWorlds(direct, arenaWorlds.recall(arenaId)), tokens)
    }

    private fun tokens(event: Any, weapon: String?): Map<String, String> = mapOf(
        "mode" to modeLabel(event),
        "weapon" to (weapon ?: ""),
    )

    private fun worldsOf(vararg players: Any?): Set<String> =
        players.mapNotNull { worldNameOf(it) }.toSet()

    private fun warnOnce(key: String, message: String) {
        if (logged.add(key)) plugin.logger.warning(message)
    }
}

internal fun worldNameOf(player: Any?): String? {
    val online = player as? Player ?: return null
    return online.world.name
}

internal fun attachPaintball(plugin: ArenaAnnouncerPlugin): HookResult {
    if (!plugin.engine.settings.paintballEnabled) {
        return HookResult(pluginPresent = false, registered = emptyList(), missing = listOf("disabled"))
    }
    val paintball = findNamedPlugin(plugin, "RPEPaintball")
        ?: return HookResult(pluginPresent = false, registered = emptyList(), missing = emptyList())
    val loaders = listOfNotNull(paintball.javaClass.classLoader, plugin.javaClass.classLoader).distinct()
    val bridge = PaintballBridge(plugin)
    return registerReflectedEvents(
        plugin,
        bridge::handle,
        PAINTBALL_EVENT_CLASSES,
        loaders,
        plugin.logger,
        "Paintball",
    )
}

internal fun attachGarrote(plugin: ArenaAnnouncerPlugin): HookResult {
    if (!plugin.engine.settings.garroteEnabled) {
        return HookResult(pluginPresent = false, registered = emptyList(), missing = listOf("disabled"))
    }
    val garrote = findNamedPlugin(plugin, "Garrote")
        ?: return HookResult(pluginPresent = false, registered = emptyList(), missing = emptyList())
    val loaders = listOfNotNull(garrote.javaClass.classLoader, plugin.javaClass.classLoader).distinct()
    val bridge = PaintballBridge(plugin) { plugin.engine.settings.garroteEnabled }
    return registerReflectedEvents(
        plugin,
        { simple, event ->
            val mapped = when (simple) {
                "GarroteHitEvent" -> "PaintballHitEvent"
                "GarroteKillEvent" -> "PaintballKillEvent"
                "GarroteMatchStartEvent" -> "PaintballMatchStartEvent"
                "GarroteMatchEndEvent" -> "PaintballMatchEndEvent"
                else -> simple
            }
            bridge.handle(mapped, event)
        },
        GARROTE_EVENT_CLASSES,
        loaders,
        plugin.logger,
        "Garrote",
    )
}

/**
 * Player-versus-player callouts. The listener is registered only after an
 * operator sets `adapters.vanilla-pvp.mode` to `allowlist` and names at least
 * one world, so a survival world stays quiet and fire damage is never observed.
 */
internal class VanillaPvPAdapter(
    private val plugin: ArenaAnnouncerPlugin,
) : Listener {
    private var registered = false

    fun sync() {
        val settings = plugin.engine.settings.vanillaPvp
        val active = settings.mode == VanillaPvPMode.ALLOWLIST && settings.worlds.isNotEmpty()
        if (active && !registered) {
            plugin.server.pluginManager.registerEvents(this, plugin)
            registered = true
        } else if (!active && registered) {
            HandlerList.unregisterAll(this)
            registered = false
        }
    }

    fun detach() {
        if (!registered) return
        HandlerList.unregisterAll(this)
        registered = false
    }

    @org.bukkit.event.EventHandler(ignoreCancelled = true)
    fun onDamage(event: EntityDamageByEntityEvent) {
        val settings = plugin.engine.settings
        val victim = event.entity as? Player ?: return
        if (!settings.vanillaPvp.allows(victim.world.name)) return
        val attacker = playerAttacker(event.damager) ?: return
        if (attacker.uniqueId == victim.uniqueId) return
        if (!selectHit(shooterBot = false, settings)) return
        val lethal = event.finalDamage >= victim.health
        plugin.playFor(
            attacker,
            listOf(Cue.HIT),
            mapOf("killer" to attacker.name, "victim" to victim.name),
            lethal = lethal,
        )
    }

    @org.bukkit.event.EventHandler
    fun onDeath(event: PlayerDeathEvent) {
        val settings = plugin.engine.settings
        val victim = event.entity
        if (!settings.vanillaPvp.allows(victim.world.name)) return
        val killer = victim.killer ?: return
        if (killer.uniqueId == victim.uniqueId) return
        val facts = plugin.engine.streaks.onKill(
            scope = victim.world.name,
            killerId = killer.uniqueId.toString(),
            victimId = victim.uniqueId.toString(),
            nowMs = System.currentTimeMillis(),
        ) ?: return
        val cues = selectKillCues(facts, settings)
        if (cues.isEmpty()) return
        plugin.broadcast(
            cues,
            setOf(victim.world.name),
            mapOf("killer" to killer.name, "victim" to victim.name),
        )
    }
}

private fun registerOne(
    plugin: Plugin,
    listener: Listener,
    bridge: (String, Any) -> Unit,
    loaded: Class<*>,
    simple: String,
    logger: Logger,
    label: String,
): Boolean {
    @Suppress("UNCHECKED_CAST")
    val eventClass = loaded as Class<out Event>
    return try {
        plugin.server.pluginManager.registerEvent(
            eventClass,
            listener,
            EventPriority.NORMAL,
            EventExecutor { _, event -> bridge(simple, event) },
            plugin,
            true,
        )
        true
    } catch (ex: Exception) {
        logger.warning(
            "ArenaAnnouncer could not listen for $label $simple (${ex.javaClass.simpleName}).",
        )
        false
    }
}
