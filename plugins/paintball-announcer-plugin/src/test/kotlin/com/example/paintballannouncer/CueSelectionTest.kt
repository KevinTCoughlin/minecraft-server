package com.example.paintballannouncer

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CueSelectionTest {

    private val settings = AnnouncerSettings.defaults

    @Test
    fun `hit beep is skipped for a bot shooter`() {
        assertFalse(selectHit(shooterBot = true, settings))
        assertFalse(selectHit(shooterBot = true, settings.copy(announceBotKills = true)))
    }

    @Test
    fun `hit beep plays for a human shooter`() {
        assertTrue(selectHit(shooterBot = false, settings))
    }

    @Test
    fun `disabled hit cue stays quiet`() {
        val off = settings.withCue(Cue.HIT, settings.cue(Cue.HIT).copy(enabled = false))
        assertFalse(selectHit(shooterBot = false, off))
    }

    @Test
    fun `first blood is the title even when other rungs are set`() {
        val callout = selectKill(kill(firstBlood = true, multiKill = 6, streak = 15, shutdown = true), settings)

        assertEquals(Cue.FIRST_BLOOD, callout?.primary)
        assertEquals(listOf(Cue.MONSTER_KILL, Cue.SHUTDOWN, Cue.GODLIKE), callout?.also)
    }

    @Test
    fun `multi-kill is the title ahead of shutdown and a streak`() {
        val callout = selectKill(kill(multiKill = 2, streak = 3, shutdown = true), settings)

        assertEquals(Cue.DOUBLE_KILL, callout?.primary)
        assertEquals(listOf(Cue.SHUTDOWN, Cue.KILLING_SPREE), callout?.also)
    }

    @Test
    fun `multi-kill rungs do not stack`() {
        assertEquals(Cue.DOUBLE_KILL, multiCue(2))
        assertEquals(Cue.TRIPLE_KILL, multiCue(3))
        assertEquals(Cue.MULTI_KILL, multiCue(4))
        assertEquals(Cue.ULTRA_KILL, multiCue(5))
        assertEquals(Cue.MONSTER_KILL, multiCue(6))
        assertEquals(Cue.MONSTER_KILL, multiCue(9))
        assertNull(multiCue(1))
        assertNull(multiCue(0))
    }

    @Test
    fun `streak titles fire only on the threshold`() {
        assertNull(streakCue(2))
        assertEquals(Cue.KILLING_SPREE, streakCue(3))
        assertNull(streakCue(4))
        assertEquals(Cue.RAMPAGE, streakCue(5))
        assertNull(streakCue(6))
        assertEquals(Cue.DOMINATING, streakCue(7))
        assertNull(streakCue(8))
        assertNull(streakCue(9))
        assertEquals(Cue.UNSTOPPABLE, streakCue(10))
        assertNull(streakCue(11))
        assertNull(streakCue(14))
        assertEquals(Cue.GODLIKE, streakCue(15))
        assertNull(streakCue(16))
    }

    @Test
    fun `shutdown is the title when there is no multi-kill`() {
        val callout = selectKill(kill(streak = 5, shutdown = true), settings)

        assertEquals(Cue.SHUTDOWN, callout?.primary)
        assertEquals(listOf(Cue.RAMPAGE), callout?.also)
    }

    @Test
    fun `a streak with no other rung is the title`() {
        assertEquals(Cue.GODLIKE, selectKill(kill(streak = 15), settings)?.primary)
    }

    @Test
    fun `an ordinary kill is quiet`() {
        assertNull(selectKill(kill(multiKill = 1, streak = 4), settings))
        assertNull(selectKill(kill(), settings))
    }

    @Test
    fun `a disabled multi-kill falls through to shutdown`() {
        val off = settings.withCue(Cue.DOUBLE_KILL, settings.cue(Cue.DOUBLE_KILL).copy(enabled = false))
        val callout = selectKill(kill(multiKill = 2, shutdown = true), off)

        assertEquals(Cue.SHUTDOWN, callout?.primary)
    }

    @Test
    fun `bot versus bot stays quiet unless bot callouts are on`() {
        val bots = kill(firstBlood = true, killerBot = true, victimBot = true)

        assertNull(selectKill(bots, settings))
        assertEquals(Cue.FIRST_BLOOD, selectKill(bots, settings.copy(announceBotKills = true))?.primary)
    }

    @Test
    fun `a human victim or killer is announced`() {
        assertEquals(
            Cue.FIRST_BLOOD,
            selectKill(kill(firstBlood = true, killerBot = true, victimBot = false), settings)?.primary,
        )
        assertEquals(
            Cue.FIRST_BLOOD,
            selectKill(kill(firstBlood = true, killerBot = false, victimBot = true), settings)?.primary,
        )
    }

    @Test
    fun `the master switch silences kills hits flags and matches`() {
        val off = settings.copy(enabled = false)

        assertFalse(selectHit(shooterBot = false, off))
        assertNull(selectKill(kill(firstBlood = true), off))
        assertNull(selectMatchStart(off))
        assertNull(selectMatchEnd(MatchEndFacts(abandoned = false, winner = true, champion = false), off))
        assertNull(selectFlag(FlagAction.CAPTURE, actorPresent = true, actorBot = false, off))
    }

    @Test
    fun `flag actions map to their callouts`() {
        assertEquals(Cue.FLAG_TAKEN, selectFlag(FlagAction.PICKUP, actorPresent = true, actorBot = false, settings))
        assertEquals(Cue.FLAG_DROPPED, selectFlag(FlagAction.DROP, actorPresent = true, actorBot = false, settings))
        assertEquals(Cue.FLAG_RETURNED, selectFlag(FlagAction.RETURN, actorPresent = true, actorBot = false, settings))
        assertEquals(Cue.FLAG_CAPTURE, selectFlag(FlagAction.CAPTURE, actorPresent = true, actorBot = false, settings))
    }

    @Test
    fun `a timed-out flag return is announced and a bot pickup is not`() {
        assertEquals(
            Cue.FLAG_RETURNED,
            selectFlag(FlagAction.RETURN, actorPresent = false, actorBot = false, settings),
        )
        assertNull(selectFlag(FlagAction.PICKUP, actorPresent = true, actorBot = true, settings))
        assertEquals(
            Cue.FLAG_TAKEN,
            selectFlag(FlagAction.PICKUP, actorPresent = true, actorBot = true, settings.copy(announceBotKills = true)),
        )
        assertNull(selectFlag(action = null, actorPresent = true, actorBot = false, settings))
    }

    @Test
    fun `match start and match end pick one cue`() {
        assertEquals(Cue.MATCH_START, selectMatchStart(settings))
        assertEquals(
            Cue.MATCH_VICTORY,
            selectMatchEnd(MatchEndFacts(abandoned = false, winner = true, champion = true), settings),
        )
        assertEquals(
            Cue.MATCH_CHAMPION,
            selectMatchEnd(MatchEndFacts(abandoned = false, winner = false, champion = true), settings),
        )
        assertEquals(
            Cue.MATCH_DRAW,
            selectMatchEnd(MatchEndFacts(abandoned = false, winner = false, champion = false), settings),
        )
    }

    @Test
    fun `an abandoned match stays quiet even if a winner is set`() {
        assertNull(selectMatchEnd(MatchEndFacts(abandoned = true, winner = true, champion = false), settings))
    }

    @Test
    fun `a disabled victory cue does not become a draw`() {
        val off = settings.withCue(Cue.MATCH_VICTORY, settings.cue(Cue.MATCH_VICTORY).copy(enabled = false))

        assertNull(selectMatchEnd(MatchEndFacts(abandoned = false, winner = true, champion = false), off))
    }

    private fun kill(
        firstBlood: Boolean = false,
        multiKill: Int = 1,
        streak: Int = 1,
        shutdown: Boolean = false,
        killerBot: Boolean = false,
        victimBot: Boolean = false,
    ): KillFacts = KillFacts(
        firstBlood = firstBlood,
        multiKill = multiKill,
        killerStreak = streak,
        shutdown = shutdown,
        killerBot = killerBot,
        victimBot = victimBot,
    )
}
