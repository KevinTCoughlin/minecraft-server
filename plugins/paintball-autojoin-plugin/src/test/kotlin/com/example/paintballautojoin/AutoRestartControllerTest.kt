package com.example.paintballautojoin

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AutoRestartControllerTest {
    @Test
    fun `auto-restart starts after a match returns to the lobby with a player present`() {
        val harness = Harness()
        harness.playMatchThenLobby(humans = 1)

        harness.controller.poll()
        assertTrue(harness.controller.countdownActive)
        assertEquals(0, harness.starts.size)

        harness.scheduler.advance(199L)
        assertEquals(0, harness.starts.size)

        harness.scheduler.advance(1L)
        assertEquals(listOf("pb start lasertag"), harness.starts)
        assertFalse(harness.controller.countdownActive)
    }

    @Test
    fun `no restart when enabled is false`() {
        val harness = Harness(settings = AutoJoinSettings.defaults.copy(enabled = false))
        harness.playMatchThenLobby(humans = 1)

        harness.controller.poll()
        harness.scheduler.advance(200L)

        assertEquals(emptyList(), harness.starts)
        assertFalse(harness.controller.countdownActive)
    }

    @Test
    fun `no restart when auto-restart is false`() {
        val harness = Harness(settings = AutoJoinSettings.defaults.copy(autoRestart = false))
        harness.playMatchThenLobby(humans = 1)

        harness.controller.poll()
        harness.scheduler.advance(200L)

        assertEquals(emptyList(), harness.starts)
    }

    @Test
    fun `no restart while the arena is starting in-game or ending`() {
        for (phase in listOf(ArenaPhase.STARTING, ArenaPhase.IN_GAME, ArenaPhase.ENDING)) {
            val harness = Harness()
            harness.snapshot = ArenaSnapshot.ready(1).copy(phase = phase)
            harness.controller.poll()
            harness.scheduler.advance(200L)
            assertEquals(emptyList(), harness.starts, phase.name)
            assertFalse(harness.controller.countdownActive, phase.name)
        }
    }

    @Test
    fun `no restart when no human players are in the lobby`() {
        val harness = Harness()
        harness.snapshot = ArenaSnapshot.ready(1).copy(phase = ArenaPhase.IN_GAME)
        harness.controller.poll()
        harness.snapshot = ArenaSnapshot.ready(humanPlayers = 0)
        harness.controller.poll()
        harness.scheduler.advance(200L)

        assertEquals(emptyList(), harness.starts)
        assertFalse(harness.controller.matchSeen)
    }

    @Test
    fun `players leaving during the countdown cancel the start`() {
        val harness = Harness()
        harness.playMatchThenLobby(humans = 1)
        harness.controller.poll()
        assertTrue(harness.controller.countdownActive)

        harness.snapshot = ArenaSnapshot.ready(humanPlayers = 0)
        harness.controller.poll()
        harness.scheduler.advance(200L)

        assertEquals(emptyList(), harness.starts)
        assertFalse(harness.controller.countdownActive)
    }

    @Test
    fun `reload cancels a pending start and disable cancels it too`() {
        val reload = Harness()
        reload.playMatchThenLobby(humans = 1)
        reload.controller.poll()
        assertTrue(reload.controller.countdownActive)

        reload.settings = AutoJoinSettings.defaults.copy(autoRestart = false)
        reload.controller.onReload()
        reload.scheduler.advance(200L)
        assertEquals(emptyList(), reload.starts)
        assertFalse(reload.controller.countdownActive)

        val disable = Harness()
        disable.playMatchThenLobby(humans = 1)
        disable.controller.poll()
        disable.controller.cancelAll()
        disable.scheduler.advance(200L)
        assertEquals(emptyList(), disable.starts)
        assertFalse(disable.controller.countdownActive)
        assertFalse(disable.controller.matchSeen)
    }

    @Test
    fun `polling during the countdown does not schedule a second start`() {
        val harness = Harness()
        harness.playMatchThenLobby(humans = 1)

        harness.controller.poll()
        harness.controller.poll()
        harness.controller.poll()
        assertEquals(1, harness.scheduler.activeCount())

        harness.scheduler.advance(200L)
        assertEquals(listOf("pb start lasertag"), harness.starts)
        assertEquals(0, harness.scheduler.activeCount())
    }

    @Test
    fun `reload with auto-restart still on starts a fresh countdown`() {
        val harness = Harness()
        harness.playMatchThenLobby(humans = 1)
        harness.controller.poll()
        harness.scheduler.advance(50L)

        harness.controller.onReload()
        assertEquals(1, harness.scheduler.activeCount())
        harness.scheduler.advance(200L)

        assertEquals(listOf("pb start lasertag"), harness.starts)
    }

    private class Harness(
        settings: AutoJoinSettings = AutoJoinSettings.defaults,
    ) {
        var settings: AutoJoinSettings = settings
        var snapshot: ArenaSnapshot = ArenaSnapshot.ready(humanPlayers = 0)
        val starts = mutableListOf<String>()
        val scheduler = FakeDelayScheduler()
        val controller = AutoRestartController(
            settings = { this.settings },
            snapshot = { snapshot },
            scheduler = scheduler,
            startMatch = { command, _ -> starts += command },
        )

        fun playMatchThenLobby(humans: Int) {
            snapshot = ArenaSnapshot.ready(humans).copy(phase = ArenaPhase.IN_GAME)
            controller.poll()
            snapshot = ArenaSnapshot.ready(humans).copy(phase = ArenaPhase.ENDING)
            controller.poll()
            snapshot = ArenaSnapshot.ready(humans)
        }
    }
}

internal class FakeDelayScheduler : DelayScheduler {
    private data class Pending(
        val due: Long,
        val task: () -> Unit,
        var cancelled: Boolean = false,
    )

    private var now: Long = 0L
    private val pending = mutableListOf<Pending>()

    override fun runLater(delayTicks: Long, task: () -> Unit): ScheduledTask {
        val item = Pending(due = now + delayTicks, task = task)
        pending += item
        return ScheduledTask { item.cancelled = true }
    }

    fun advance(ticks: Long) {
        now += ticks
        val due = pending.filter { !it.cancelled && it.due <= now }
        pending.removeAll { it.cancelled || it.due <= now }
        due.forEach { it.task() }
    }

    fun activeCount(): Int = pending.count { !it.cancelled }
}
