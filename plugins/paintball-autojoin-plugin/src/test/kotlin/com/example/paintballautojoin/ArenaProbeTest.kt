package com.example.paintballautojoin

import org.junit.jupiter.api.Test
import java.util.UUID
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ArenaProbeTest {
    private val steve = UUID.fromString("00000000-0000-0000-0000-000000000001")

    @Test
    fun `a missing plugin is unreadable`() {
        val snapshot = readArenaSnapshot(null, "lasertag")

        assertFalse(snapshot.readable)
        assertEquals(ArenaPhase.UNKNOWN, snapshot.phase)
    }

    @Test
    fun `an arena nobody has joined is ready and empty`() {
        val snapshot = readArenaSnapshot(FakePaintball(game = null), "lasertag")

        assertTrue(snapshot.readable)
        assertEquals(ArenaPhase.READY, snapshot.phase)
        assertEquals(0, snapshot.humanPlayers)
        assertNull(snapshot.starterId)
    }

    @Test
    fun `waiting with a person is ready and names that player`() {
        val game = FakeGame(
            phase = FakePhase.WAITING,
            people = listOf(FakePerson(bot = false, player = FakePlayer(steve))),
        )

        val snapshot = readArenaSnapshot(FakePaintball(game), "lasertag")

        assertEquals(ArenaPhase.READY, snapshot.phase)
        assertEquals(1, snapshot.humanPlayers)
        assertEquals(steve, snapshot.starterId)
    }

    @Test
    fun `freeze live and ended map to starting in-game and ending`() {
        assertEquals(
            ArenaPhase.STARTING,
            readArenaSnapshot(FakePaintball(FakeGame(FakePhase.FREEZE, humans = 1)), "lasertag").phase,
        )
        assertEquals(
            ArenaPhase.IN_GAME,
            readArenaSnapshot(FakePaintball(FakeGame(FakePhase.LIVE, humans = 1)), "lasertag").phase,
        )
        assertEquals(
            ArenaPhase.ENDING,
            readArenaSnapshot(FakePaintball(FakeGame(FakePhase.ENDED, humans = 1)), "lasertag").phase,
        )
    }

    @Test
    fun `bots are not counted as human players`() {
        val game = FakeGame(
            phase = FakePhase.WAITING,
            people = listOf(
                FakePerson(bot = true, player = null),
                FakePerson(bot = true, player = null),
            ),
        )

        val snapshot = readArenaSnapshot(FakePaintball(game), "lasertag")

        assertEquals(0, snapshot.humanPlayers)
        assertNull(snapshot.starterId)
    }

    private class FakePaintball(private val game: FakeGame?) {
        fun games(): FakeGames = FakeGames(game)
    }

    private class FakeGames(private val game: FakeGame?) {
        fun existing(arenaId: String): FakeGame? = if (arenaId == "lasertag") game else null
    }

    private enum class FakePhase { WAITING, FREEZE, LIVE, ENDED }

    private class FakeGame(
        private val phase: FakePhase,
        private val people: List<FakePerson>,
    ) {
        constructor(phase: FakePhase, humans: Int) : this(
            phase,
            List(humans) { FakePerson(bot = false, player = FakePlayer(UUID.randomUUID())) },
        )

        fun phase(): FakePhase = phase

        fun size(): Int = people.count { !it.isBot() }

        fun active(): List<FakePerson> = people
    }

    private class FakePerson(private val bot: Boolean, private val player: FakePlayer?) {
        fun isBot(): Boolean = bot

        fun player(): FakePlayer? = player
    }

    private class FakePlayer(private val id: UUID) {
        fun getUniqueId(): UUID = id
    }
}
