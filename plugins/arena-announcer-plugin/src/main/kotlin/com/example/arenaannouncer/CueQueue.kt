package com.example.arenaannouncer

import java.util.UUID

/**
 * One line waiting on a player. [immediate] cues (hit beeps, hitmarkers, previews)
 * are returned to the caller and never occupy [PlayerCueQueue].
 */
internal data class QueuedCue(
    val playerId: UUID,
    val cue: Cue,
    val priority: Int,
    val immediate: Boolean,
    val sequence: Long,
    val holdMillis: Long,
    val presentation: Presentation,
    val ignoreMute: Boolean,
)

/**
 * Voice cues wait here so a first blood, a flag capture, and a double kill
 * each get their own title. The line already playing is not replaced.
 * Among the lines that are waiting, the higher [QueuedCue.priority] plays next,
 * and equal priorities keep queue order.
 */
internal class PlayerCueQueue {
    private val waiting = mutableListOf<QueuedCue>()
    private var active = false
    private var activeUntil: Long = 0L

    fun offer(cues: List<QueuedCue>): List<QueuedCue> {
        val immediate = mutableListOf<QueuedCue>()
        for (cue in cues) {
            if (cue.immediate) immediate += cue else waiting += cue
        }
        return immediate
    }

    fun tick(now: Long): List<QueuedCue> {
        if (active && now < activeUntil) return emptyList()
        active = false
        return startNext(now)
    }

    fun clear() {
        waiting.clear()
        active = false
        activeUntil = 0L
    }

    fun isIdle(): Boolean = !active && waiting.isEmpty()

    private fun startNext(now: Long): List<QueuedCue> {
        val next = waiting.minWithOrNull(compareByDescending<QueuedCue> { it.priority }.thenBy { it.sequence })
            ?: return emptyList()
        waiting.remove(next)
        active = true
        activeUntil = now + next.holdMillis.coerceAtLeast(1L)
        return listOf(next)
    }
}
