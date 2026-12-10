package com.example.blackjack.game

import org.junit.jupiter.api.Test
import java.util.UUID
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class GameEndRecordingTest {

    /** A shoe that deals [seq] first: player, dealer hole, player, dealer up, then draws. */
    private fun stacked(seq: List<Card>): Deck = Deck(1, 0.1) { cards ->
        val rest = cards.filter { it !in seq }
        cards.clear()
        cards.addAll(rest)
        cards.addAll(seq.reversed())
    }

    private fun c(rank: Rank, suit: Suit = Suit.SPADES) = Card(rank, suit)

    @Test
    fun `every hand of a split is recorded`() {
        // 8,8 against 10/7: split, hand one draws 2 (10, loses), hand two draws K (18, wins).
        val deal = listOf(
            c(Rank.EIGHT), c(Rank.TEN), c(Rank.EIGHT, Suit.HEARTS), c(Rank.SEVEN, Suit.CLUBS),
            c(Rank.KING, Suit.DIAMONDS), c(Rank.TWO, Suit.DIAMONDS),
        )
        val manager = GameManager(GameConfig()) { stacked(deal) }
        val player = UUID.randomUUID()
        val session = manager.startGame(player)
        assertTrue(session.split())
        session.stand()
        session.stand()
        assertTrue(session.isFinished)

        val end = assertNotNull(manager.endGame(player))
        assertEquals(2, end.results.size)
        val stats = manager.getStats(player)
        assertEquals(1, stats.wins)
        assertEquals(1, stats.losses)
    }

    @Test
    fun `abandoning a hand in progress counts as a loss`() {
        // 10,6 against 10/7: no natural, so the hand is still the player's.
        val deal = listOf(c(Rank.TEN), c(Rank.TEN, Suit.HEARTS), c(Rank.SIX), c(Rank.SEVEN, Suit.CLUBS))
        val manager = GameManager(GameConfig()) { stacked(deal) }
        val player = UUID.randomUUID()
        manager.getStats(player).recordResult(GameResult.PLAYER_WIN)

        assertFalse(manager.startGame(player).isFinished)
        assertNull(manager.endGame(player))
        assertEquals(1, manager.getStats(player).losses)
        assertEquals(0, manager.getStats(player).currentWinStreak)

        assertFalse(manager.startGame(player).isFinished)
        assertTrue(manager.cancelGame(player))
        assertEquals(2, manager.getStats(player).losses)
    }

    @Test
    fun `split aces may be split again when resplitting is allowed`() {
        val config = GameConfig(allowResplitAces = true, allowHitSplitAces = false, allowInsurance = false)
        val deal = listOf(
            c(Rank.ACE), c(Rank.TEN), c(Rank.ACE, Suit.HEARTS), c(Rank.SEVEN, Suit.CLUBS),
            c(Rank.FIVE, Suit.DIAMONDS), c(Rank.ACE, Suit.DIAMONDS),
        )
        val session = GameSession(UUID.randomUUID(), config, stacked(deal))

        assertTrue(session.split())
        assertTrue(session.isPlayerTurn)
        assertTrue(session.canSplit())
        assertTrue(session.split())
        assertEquals(3, session.playerHands.size)
    }
}
