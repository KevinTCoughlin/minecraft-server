package com.example.arenaannouncer

/**
 * Per-player streak and multi-kill window. Adapters that already know the
 * facts (RPE Paintball sends them on the event) do not have to use this.
 * Vanilla PvP does: the first kill in a scope is first blood, a quick chain
 * climbs the multi-kill rung, and ending a spree of [shutdownAt] or more is a shutdown.
 */
internal class StreakTracker(
    var multiKillWindowMs: Long = DEFAULT_WINDOW_MS,
    var shutdownAt: Int = DEFAULT_SHUTDOWN_AT,
) {
    private data class State(
        var streak: Int = 0,
        var multi: Int = 0,
        var lastKillAt: Long = Long.MIN_VALUE,
    )

    private val players = mutableMapOf<String, State>()
    private val firstBlood = mutableSetOf<String>()

    fun reset() {
        players.clear()
        firstBlood.clear()
    }

    fun onKill(scope: String, killerId: String, victimId: String, nowMs: Long): KillFacts? {
        if (killerId.isBlank() || victimId.isBlank() || killerId == victimId) return null
        val victim = players.getOrPut(victimId) { State() }
        val victimStreak = victim.streak
        victim.streak = 0
        victim.multi = 0

        val killer = players.getOrPut(killerId) { State() }
        val within = killer.lastKillAt != Long.MIN_VALUE && nowMs - killer.lastKillAt <= multiKillWindowMs
        killer.multi = if (within) killer.multi + 1 else 1
        killer.streak += 1
        killer.lastKillAt = nowMs
        return KillFacts(
            firstBlood = firstBlood.add(scope),
            multiKill = killer.multi,
            killerStreak = killer.streak,
            shutdown = victimStreak >= shutdownAt,
            killerBot = false,
            victimBot = false,
        )
    }

    private companion object {
        const val DEFAULT_WINDOW_MS: Long = 4_000
        const val DEFAULT_SHUTDOWN_AT: Int = 3
    }
}
