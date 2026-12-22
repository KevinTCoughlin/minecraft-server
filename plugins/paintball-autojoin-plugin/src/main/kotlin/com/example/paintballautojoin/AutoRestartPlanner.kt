package com.example.paintballautojoin

internal sealed interface RestartPlan {
    data object Idle : RestartPlan
    data object Keep : RestartPlan
    data object Cancel : RestartPlan
    data class Schedule(val delayTicks: Long) : RestartPlan
    data class Start(val command: String) : RestartPlan
}

/**
 * After a match, wait until the arena is Ready in the lobby with at least one
 * person still there, then start the next round. Starting, in-game, and ending
 * (the scoreboard) never start a match. A lobby that has not played a match
 * yet is left to login auto-start, so `auto-start: false` still waits for an op.
 */
internal fun planRestart(
    settings: AutoJoinSettings,
    snapshot: ArenaSnapshot,
    matchSeen: Boolean,
    countdownActive: Boolean,
    firing: Boolean,
): RestartPlan {
    if (!settings.enabled || !settings.autoRestart || !snapshot.readable) {
        return if (countdownActive) RestartPlan.Cancel else RestartPlan.Idle
    }
    if (snapshot.phase != ArenaPhase.READY || snapshot.humanPlayers < 1 || !matchSeen) {
        return if (countdownActive) RestartPlan.Cancel else RestartPlan.Idle
    }
    if (firing) {
        return RestartPlan.Start(command = "pb start ${settings.arena}")
    }
    if (countdownActive) return RestartPlan.Keep
    return RestartPlan.Schedule(settings.restartDelayTicks)
}

/**
 * Remember that a match ran so the next Ready lobby can auto-restart. An empty
 * Ready lobby forgets that, so the next join is a fresh session.
 */
internal fun nextMatchSeen(previous: Boolean, snapshot: ArenaSnapshot): Boolean {
    if (!snapshot.readable) return previous
    if (snapshot.phase.inMatch()) return true
    if (snapshot.phase == ArenaPhase.READY && snapshot.humanPlayers < 1) return false
    return previous
}
