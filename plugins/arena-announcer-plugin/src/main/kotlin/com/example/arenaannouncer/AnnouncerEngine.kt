package com.example.arenaannouncer

import java.util.UUID

internal data class Playback(
    val playerId: UUID,
    val cue: Cue,
    val presentation: Presentation,
    val ignoreMute: Boolean,
)

/**
 * Decides what each player hears. Voice cues sit in a per-player queue until
 * [tick]. Hit beeps, hitmarkers, and admin previews are returned immediately
 * and do not clear the line that is already playing.
 */
internal class AnnouncerEngine(
    var settings: AnnouncerSettings,
    val preferences: PlayerPreferences = PlayerPreferences(),
) {
    val streaks: StreakTracker = StreakTracker(settings.multiKillWindowMs)
    private val queues = mutableMapOf<UUID, PlayerCueQueue>()
    private var sequence: Long = 0L

    fun playCues(
        cues: List<Cue>,
        audience: List<OnlinePlayer>,
        tokens: Map<String, String>,
        lethal: Boolean,
        ignoreMute: Boolean = false,
        forceImmediate: Boolean = false,
        priorityOverride: Int? = null,
        immediateOverride: Boolean? = null,
    ): List<Playback> {
        if (!settings.enabled || cues.isEmpty() || audience.isEmpty()) return emptyList()
        val ready = mutableListOf<Playback>()
        for (player in audience) {
            if (!ignoreMute && preferences.isMuted(player.id)) continue
            val pack = preferences.packOf(player.id) ?: settings.defaultPack
            val batch = mutableListOf<QueuedCue>()
            for (cue in cues) {
                val shown = present(settings, cue, emptyList(), tokens, lethal, pack) ?: continue
                val spec = settings.cue(cue)
                batch += QueuedCue(
                    playerId = player.id,
                    cue = cue,
                    priority = priorityOverride ?: spec.priority,
                    immediate = forceImmediate || (immediateOverride ?: !spec.queued),
                    sequence = sequence++,
                    holdMillis = shown.holdMillis,
                    presentation = shown,
                    ignoreMute = ignoreMute,
                )
            }
            if (batch.isEmpty()) continue
            val queue = queues.getOrPut(player.id) { PlayerCueQueue() }
            ready += queue.offer(batch).map { it.toPlayback() }
        }
        return ready
    }

    fun tick(now: Long): List<Playback> {
        if (!settings.enabled) return emptyList()
        val ready = mutableListOf<Playback>()
        val idle = mutableListOf<UUID>()
        for ((id, queue) in queues) {
            ready += queue.tick(now).map { it.toPlayback() }
            if (queue.isIdle()) idle += id
        }
        idle.forEach { queues.remove(it) }
        return ready
    }

    fun forget(id: UUID) {
        queues.remove(id)?.clear()
    }

    fun clearQueues() {
        queues.values.forEach { it.clear() }
        queues.clear()
    }

    private fun QueuedCue.toPlayback(): Playback = Playback(playerId, cue, presentation, ignoreMute)
}
