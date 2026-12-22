package com.example.paintballautojoin

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AutoRestartPlannerTest {
    private val settings = AutoJoinSettings.defaults
    private val lobby = ArenaSnapshot.ready(humanPlayers = 1)

    @Test
    fun `a finished match back in the lobby with a player schedules a restart`() {
        assertEquals(
            RestartPlan.Schedule(200L),
            planRestart(settings, lobby, matchSeen = true, countdownActive = false, firing = false),
        )
        assertEquals(
            RestartPlan.Start("pb start lasertag"),
            planRestart(settings, lobby, matchSeen = true, countdownActive = false, firing = true),
        )
    }

    @Test
    fun `the lobby delay comes from config`() {
        val slower = settings.copy(restartDelayTicks = 40L, arena = "warehouse")

        assertEquals(
            RestartPlan.Schedule(40L),
            planRestart(slower, lobby, matchSeen = true, countdownActive = false, firing = false),
        )
        assertEquals(
            RestartPlan.Start("pb start warehouse"),
            planRestart(slower, lobby, matchSeen = true, countdownActive = false, firing = true),
        )
    }

    @Test
    fun `enabled false or auto-restart false does not restart`() {
        assertEquals(
            RestartPlan.Idle,
            planRestart(settings.copy(enabled = false), lobby, matchSeen = true, countdownActive = false, firing = false),
        )
        assertEquals(
            RestartPlan.Idle,
            planRestart(
                settings.copy(autoRestart = false),
                lobby,
                matchSeen = true,
                countdownActive = false,
                firing = false,
            ),
        )
        assertEquals(
            RestartPlan.Cancel,
            planRestart(settings.copy(enabled = false), lobby, matchSeen = true, countdownActive = true, firing = false),
        )
        assertEquals(
            RestartPlan.Cancel,
            planRestart(
                settings.copy(autoRestart = false),
                lobby,
                matchSeen = true,
                countdownActive = true,
                firing = false,
            ),
        )
    }

    @Test
    fun `starting in-game or ending does not restart`() {
        for (phase in listOf(ArenaPhase.STARTING, ArenaPhase.IN_GAME, ArenaPhase.ENDING)) {
            val busy = lobby.copy(phase = phase)
            assertEquals(
                RestartPlan.Idle,
                planRestart(settings, busy, matchSeen = true, countdownActive = false, firing = false),
                phase.name,
            )
            assertEquals(
                RestartPlan.Cancel,
                planRestart(settings, busy, matchSeen = true, countdownActive = true, firing = false),
                phase.name,
            )
            assertEquals(
                RestartPlan.Idle,
                planRestart(settings, busy, matchSeen = true, countdownActive = false, firing = true),
                phase.name,
            )
        }
    }

    @Test
    fun `no human players in the lobby does not restart`() {
        val empty = ArenaSnapshot.ready(humanPlayers = 0)

        assertEquals(
            RestartPlan.Idle,
            planRestart(settings, empty, matchSeen = true, countdownActive = false, firing = false),
        )
        assertEquals(
            RestartPlan.Cancel,
            planRestart(settings, empty, matchSeen = true, countdownActive = true, firing = false),
        )
        assertEquals(
            RestartPlan.Idle,
            planRestart(settings, empty, matchSeen = true, countdownActive = false, firing = true),
        )
    }

    @Test
    fun `a lobby that has not played a match yet is left alone`() {
        assertEquals(
            RestartPlan.Idle,
            planRestart(settings, lobby, matchSeen = false, countdownActive = false, firing = false),
        )
    }

    @Test
    fun `an unreadable arena does not restart`() {
        assertEquals(
            RestartPlan.Idle,
            planRestart(
                settings,
                ArenaSnapshot.unreadable,
                matchSeen = true,
                countdownActive = false,
                firing = false,
            ),
        )
    }

    @Test
    fun `a countdown already running is not scheduled again`() {
        assertEquals(
            RestartPlan.Keep,
            planRestart(settings, lobby, matchSeen = true, countdownActive = true, firing = false),
        )
    }

    @Test
    fun `seeing a match arms restart and an empty lobby clears it`() {
        assertTrue(nextMatchSeen(false, lobby.copy(phase = ArenaPhase.IN_GAME)))
        assertTrue(nextMatchSeen(false, lobby.copy(phase = ArenaPhase.ENDING)))
        assertTrue(nextMatchSeen(false, lobby.copy(phase = ArenaPhase.STARTING)))
        assertTrue(nextMatchSeen(true, lobby))
        assertFalse(nextMatchSeen(true, ArenaSnapshot.ready(humanPlayers = 0)))
        assertFalse(nextMatchSeen(false, lobby))
    }

    @Test
    fun `paintball phase names map onto lobby starting in-game and ending`() {
        assertEquals(ArenaPhase.READY, arenaPhaseOf("WAITING"))
        assertEquals(ArenaPhase.STARTING, arenaPhaseOf("FREEZE"))
        assertEquals(ArenaPhase.IN_GAME, arenaPhaseOf("LIVE"))
        assertEquals(ArenaPhase.ENDING, arenaPhaseOf("ENDED"))
        assertEquals(ArenaPhase.UNKNOWN, arenaPhaseOf("paused"))
        assertEquals(ArenaPhase.UNKNOWN, arenaPhaseOf(null))
    }
}
