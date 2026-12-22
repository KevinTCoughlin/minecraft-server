package com.example.paintballautojoin

import java.util.UUID

/**
 * RPE Paintball's public status names, mapped from `Game.Phase`:
 * WAITING is Ready, FREEZE is Starting, LIVE is In Game, ENDED is Ending.
 */
internal enum class ArenaPhase {
    READY,
    STARTING,
    IN_GAME,
    ENDING,
    UNKNOWN,
}

/**
 * One poll of the configured arena. [readable] is false when RPE Paintball is
 * missing or its game objects cannot be read. [humanPlayers] excludes bots.
 * [starterId] is an online person still in the arena, used to run `/pb start`.
 */
internal data class ArenaSnapshot(
    val readable: Boolean,
    val phase: ArenaPhase,
    val humanPlayers: Int,
    val starterId: UUID?,
) {
    companion object {
        val unreadable: ArenaSnapshot = ArenaSnapshot(
            readable = false,
            phase = ArenaPhase.UNKNOWN,
            humanPlayers = 0,
            starterId = null,
        )

        fun ready(humanPlayers: Int, starterId: UUID? = null): ArenaSnapshot = ArenaSnapshot(
            readable = true,
            phase = ArenaPhase.READY,
            humanPlayers = humanPlayers,
            starterId = starterId,
        )
    }
}

internal fun arenaPhaseOf(raw: Any?): ArenaPhase {
    val name = when (raw) {
        is Enum<*> -> raw.name
        is String -> raw
        else -> raw?.toString()
    }?.trim()?.uppercase() ?: return ArenaPhase.UNKNOWN
    return when (name) {
        "WAITING", "READY" -> ArenaPhase.READY
        "FREEZE", "STARTING" -> ArenaPhase.STARTING
        "LIVE", "IN_GAME", "IN GAME", "INGAME" -> ArenaPhase.IN_GAME
        "ENDED", "ENDING" -> ArenaPhase.ENDING
        else -> ArenaPhase.UNKNOWN
    }
}

/** A match is underway or the end scoreboard is still up. */
internal fun ArenaPhase.inMatch(): Boolean =
    this == ArenaPhase.STARTING || this == ArenaPhase.IN_GAME || this == ArenaPhase.ENDING
