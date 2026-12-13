package com.example.arenaannouncer

/**
 * Who should hear a cue. Leave every audience field empty and the command
 * layer treats the sender as the audience. [everyone] plays it for the whole server.
 * [worlds] and [players] narrow it. Player names are matched ignoring case.
 */
data class AnnouncerContext @JvmOverloads constructor(
    val players: Set<String> = emptySet(),
    val worlds: Set<String> = emptySet(),
    val everyone: Boolean = false,
    val tokens: Map<String, String> = emptyMap(),
    val priority: Int? = null,
    val immediate: Boolean? = null,
    val lethal: Boolean = false,
) {
    companion object {
        @JvmStatic
        fun everyone(tokens: Map<String, String> = emptyMap()): AnnouncerContext =
            AnnouncerContext(everyone = true, tokens = tokens)

        @JvmStatic
        fun player(name: String, tokens: Map<String, String> = emptyMap()): AnnouncerContext =
            AnnouncerContext(players = setOf(name), tokens = tokens)

        @JvmStatic
        fun world(name: String, tokens: Map<String, String> = emptyMap()): AnnouncerContext =
            AnnouncerContext(worlds = setOf(name), tokens = tokens)
    }
}

/**
 * Public entry point. Other plugins, datapacks, and command blocks call
 * [trigger]. The live plugin registers an implementation with Bukkit's
 * [org.bukkit.plugin.ServicesManager] and points [lookup] at it.
 *
 * `AnnouncerAPI.trigger("first_blood", AnnouncerContext.player("Alex", mapOf("killer" to "Alex")))`
 */
fun interface AnnouncerAPI {
    fun trigger(cue: String, context: AnnouncerContext)

    companion object {
        @Volatile
        var lookup: (() -> AnnouncerAPI?)? = null

        fun trigger(cue: String, context: AnnouncerContext) {
            val api = lookup?.invoke() ?: loadFromBukkit()
            api?.trigger(cue, context)
        }

        private fun loadFromBukkit(): AnnouncerAPI? = try {
            org.bukkit.Bukkit.getServicesManager().load(AnnouncerAPI::class.java)
        } catch (_: IllegalStateException) {
            null
        } catch (_: LinkageError) {
            null
        }
    }
}

/**
 * Facts recorded by [AnnouncerHost.recordKill] for games that do not compute
 * streaks themselves. A killing spree starts at 3, which is also the shutdown line.
 */
data class KillRecord(
    val firstBlood: Boolean,
    val multiKill: Int,
    val killerStreak: Int,
    val shutdown: Boolean,
)

/**
 * Optional game hook. Register an implementation with
 * `server.servicesManager.register(AnnouncerAdapter::class.java, adapter, plugin, ServicePriority.Normal)`
 * during your plugin's `onEnable`. ArenaAnnouncer attaches it when the server
 * finishes loading. Garrote and any later minigame can use this, or call
 * [AnnouncerAPI.trigger] directly.
 */
interface AnnouncerAdapter {
    val id: String

    fun attach(host: AnnouncerHost)

    fun detach() {}
}

/** What a registered [AnnouncerAdapter] can ask the announcer to do. */
interface AnnouncerHost {
    val plugin: org.bukkit.plugin.Plugin

    fun play(cue: String, context: AnnouncerContext)

    fun recordKill(scope: String, killerId: String, victimId: String, nowMs: Long): KillRecord?
}
