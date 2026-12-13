@file:Suppress("unused")

package com.example.paintballannouncer

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class EventSnapsTest {

    @Test
    fun `missing getters do not throw and use safe defaults`() {
        val empty = EmptyEvent()

        val hit = readHit(empty)
        assertFalse(hit.lethal)
        assertFalse(hit.shooter.bot)
        assertNull(hit.shooter.name)
        assertEquals("", hit.arenaId)

        val kill = readKill(empty)
        assertFalse(kill.firstBlood)
        assertEquals(0, kill.multiKill)
        assertEquals(0, kill.killerStreak)
        assertFalse(kill.shutdown)

        val end = readMatchEnd(empty)
        assertFalse(end.abandoned)
        assertTrue(end.draw)
        assertNull(end.winnerLabel)
        assertNull(end.champion)

        val flag = readFlag(empty)
        assertNull(flag.action)
        assertNull(flag.actor)
        assertFalse(flag.actorBot)
    }

    @Test
    fun `a getter that throws is ignored`() {
        val boom = BoomEvent()

        val hit = readHit(boom)
        val kill = readKill(boom)

        assertFalse(hit.lethal)
        assertFalse(hit.shooter.bot)
        assertFalse(kill.firstBlood)
        assertEquals(0, kill.multiKill)
    }

    @Test
    fun `hit falls back to the shooter participant and a source weapon`() {
        val hit = readHit(NestedHit())

        assertTrue(hit.shooter.bot)
        assertEquals("TinCan", hit.shooter.name)
        assertTrue(hit.lethal)
        assertEquals("mine", hit.weapon)
        assertEquals("lasertag", hit.arenaId)

        val source = readHit(SourceHit())
        assertEquals("marker", source.weapon)
        assertFalse(source.shooter.bot)
        assertEquals("Alex", source.shooter.name)
        assertFalse(source.lethal)
    }

    @Test
    fun `kill accepts alternate getter names`() {
        val kill = readKill(StreakKill())

        assertFalse(kill.firstBlood)
        assertEquals(4, kill.multiKill)
        assertEquals(10, kill.killerStreak)
        assertTrue(kill.shutdown)
        assertTrue(kill.killer.bot)
        assertEquals("TinCan", kill.killer.name)
        assertFalse(kill.victim.bot)
        assertEquals("Sam", kill.victim.name)
    }

    @Test
    fun `alternate kill getters still select a multi-kill for a human victim`() {
        val kill = readKill(StreakKill())
        val callout = selectKill(
            KillFacts(
                firstBlood = kill.firstBlood,
                multiKill = kill.multiKill,
                killerStreak = kill.killerStreak,
                shutdown = kill.shutdown,
                killerBot = kill.killer.bot,
                victimBot = kill.victim.bot,
            ),
            AnnouncerSettings.defaults,
        )

        assertEquals(Cue.MULTI_KILL, callout?.primary)
        assertEquals(listOf(Cue.SHUTDOWN, Cue.UNSTOPPABLE), callout?.also)
    }

    @Test
    fun `match end accepts getWinningTeam and getParticipants`() {
        val end = readMatchEnd(EndByWinningTeam())

        assertEquals("Red", end.winnerLabel)
        assertFalse(end.draw)
        assertFalse(end.abandoned)
        assertNull(end.champion)
        assertEquals(listOf(PersonSnap(bot = false, name = "Alex", player = null)), end.people)
        assertEquals("warehouse", end.arenaId)
    }

    @Test
    fun `an explicit draw and an abandoned match are distinct`() {
        assertTrue(readMatchEnd(DrawEnd()).draw)
        assertFalse(readMatchEnd(DrawEnd()).abandoned)

        val abandoned = readMatchEnd(AbandonedEnd())
        assertTrue(abandoned.abandoned)
        assertEquals("Red", abandoned.winnerLabel)
        assertNull(
            selectMatchEnd(
                MatchEndFacts(abandoned = abandoned.abandoned, winner = true, champion = false),
                AnnouncerSettings.defaults,
            ),
        )
    }

    @Test
    fun `a flag timeout has no actor and a pickup reads the flag team`() {
        val timeout = readFlag(TimeoutReturn())
        assertEquals(FlagAction.RETURN, timeout.action)
        assertNull(timeout.actor)
        assertFalse(timeout.actorBot)
        assertEquals("Red", timeout.flagLabel)
        assertEquals("Lasertag", timeout.arenaId)

        val pickup = readFlag(FlagPickup())
        assertEquals(FlagAction.PICKUP, pickup.action)
        assertEquals("Alex", pickup.actor?.name)
        assertFalse(pickup.actorBot)
        assertEquals("Blue", pickup.flagLabel)
        assertEquals(
            Cue.FLAG_TAKEN,
            selectFlag(pickup.action, actorPresent = pickup.actor != null, actorBot = pickup.actorBot, AnnouncerSettings.defaults),
        )
    }

    @Test
    fun `team display is preferred over the enum name`() {
        assertEquals("Red", labelOf(RedTeam()))
        assertEquals("mine", labelOf(FakeWeapon.MINE))
        assertEquals("ctf", modeLabel(ModeEvent()))
    }
}

private class EmptyEvent

private class BoomEvent {
    fun isLethal(): Boolean = error("nope")

    fun getMultiKill(): Int = error("nope")

    fun isFirstBlood(): Boolean = error("nope")

    @Suppress("unused")
    fun getShooter(): Any = error("nope")
}

private class BotShooter {
    fun isBot(): Boolean = true

    fun getName(): String = "TinCan"

    fun getPlayer(): Any? = null
}

private enum class FakeWeapon { MINE, MARKER }

private class NestedHit {
    fun getShooter(): BotShooter = BotShooter()

    fun isLethal(): Boolean = true

    fun getWeapon(): FakeWeapon = FakeWeapon.MINE

    fun getArenaId(): String = "lasertag"
}

private class SourceHit {
    fun getSource(): FakeWeapon = FakeWeapon.MARKER

    fun isShooterBot(): Boolean = false

    fun getShooterName(): String = "Alex"

    fun isLethal(): Boolean = false
}

private class StreakKill {
    fun getStreak(): Int = 10

    fun getMultiKillCount(): Int = 4

    fun getFirstBlood(): Boolean = false

    fun getShutdown(): Boolean = true

    fun getKiller(): BotShooter = BotShooter()

    fun isVictimBot(): Boolean = false

    fun getVictimName(): String = "Sam"
}

private class RedTeam {
    fun display(): String = "Red"
}

private class NamedPerson {
    fun isBot(): Boolean = false

    fun getName(): String = "Alex"
}

private class EndByWinningTeam {
    fun getWinningTeam(): RedTeam = RedTeam()

    fun isAbandoned(): Boolean = false

    fun getParticipants(): List<NamedPerson> = listOf(NamedPerson())

    fun getArenaId(): String = "warehouse"
}

private class DrawEnd {
    fun isDraw(): Boolean = true

    fun isAbandoned(): Boolean = false
}

private class AbandonedEnd {
    fun isAbandoned(): Boolean = true

    fun getWinner(): RedTeam = RedTeam()
}

private enum class FakeAction { PICKUP, DROP, CAPTURE, RETURN }

private class TimeoutReturn {
    fun getAction(): FakeAction = FakeAction.RETURN

    fun getActor(): Any? = null

    fun isActorBot(): Boolean = false

    fun getFlagTeam(): RedTeam = RedTeam()

    fun getArenaName(): String = "Lasertag"
}

private class Actor {
    fun isBot(): Boolean = false

    fun getName(): String = "Alex"

    fun getPlayer(): Any? = null
}

private class BlueTeam {
    fun display(): String = "Blue"
}

private class FlagPickup {
    fun getAction(): FakeAction = FakeAction.PICKUP

    fun getActor(): Actor = Actor()

    fun getFlagTeam(): BlueTeam = BlueTeam()
}

private enum class FakeMode { CTF }

private class ModeEvent {
    fun getMode(): FakeMode = FakeMode.CTF
}
