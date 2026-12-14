package com.example.arenaannouncer

import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.util.UUID
import kotlin.random.Random
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class AnnouncerPropertyTest {
    private val settings = AnnouncerSettings.defaults
    private val presentation = checkNotNull(present(settings, Cue.FIRST_BLOOD, emptyList(), emptyMap(), false))

    @Test
    fun `queue plays each queued cue once, one at a time, highest priority first`() {
        repeat(2_000) { seed ->
            val rnd = Random(seed)
            val q = PlayerCueQueue()
            val id = UUID.randomUUID()
            var seq = 0L
            var now = 0L
            val offered = mutableListOf<QueuedCue>()
            val played = mutableListOf<Pair<Long, QueuedCue>>()
            var activeUntil = Long.MIN_VALUE
            repeat(rnd.nextInt(1, 40)) {
                val batch = List(rnd.nextInt(0, 4)) {
                    QueuedCue(id, Cue.entries.random(rnd), rnd.nextInt(0, 5), rnd.nextInt(4) == 0, seq++,
                        rnd.nextLong(0, 300), presentation, false)
                }
                val immediate = q.offer(batch)
                assertEquals(batch.filter { it.immediate }, immediate)
                offered += batch.filterNot { it.immediate }
                now += rnd.nextLong(0, 200)
                val out = q.tick(now)
                assertTrue(out.size <= 1)
                for (c in out) {
                    if (now < activeUntil) fail("seed $seed: started ${c.cue} at $now before $activeUntil")
                    val waiting = offered.filter { o -> played.none { it.second === o } && o !== c && o.sequence < seq }
                    val better = waiting.filter { it.priority > c.priority || (it.priority == c.priority && it.sequence < c.sequence) }
                    if (better.isNotEmpty()) fail("seed $seed: ${c} played before $better")
                    played += now to c
                    activeUntil = now + c.holdMillis.coerceAtLeast(1)
                }
            }
            while (!q.isIdle()) {
                now += 1_000
                q.tick(now).forEach { played += now to it }
            }
            assertEquals(offered.toSet(), played.map { it.second }.toSet())
            assertEquals(offered.size, played.size)
        }
    }

    @Test
    fun `streak tracker matches a model`() {
        repeat(500) { seed ->
            val rnd = Random(seed)
            val t = StreakTracker(multiKillWindowMs = rnd.nextLong(0, 5_000), shutdownAt = rnd.nextInt(1, 5))
            val streak = mutableMapOf<String, Int>()
            val multi = mutableMapOf<String, Int>()
            val last = mutableMapOf<String, Long>()
            val scopes = mutableSetOf<String>()
            var now = 0L
            repeat(100) {
                now += rnd.nextLong(0, 3_000)
                val k = "p${rnd.nextInt(4)}"
                val v = "p${rnd.nextInt(4)}"
                val scope = "w${rnd.nextInt(2)}"
                val facts = t.onKill(scope, k, v, now)
                if (k == v) { assertEquals(null, facts); return@repeat }
                val vs = streak[v] ?: 0
                streak[v] = 0; multi[v] = 0
                val within = last[k]?.let { now - it <= t.multiKillWindowMs } ?: false
                multi[k] = if (within) (multi[k] ?: 0) + 1 else 1
                streak[k] = (streak[k] ?: 0) + 1
                last[k] = now
                assertEquals(KillFacts(scopes.add(scope), multi[k]!!, streak[k]!!, vs >= t.shutdownAt, false, false), facts)
            }
        }
    }

    @Test
    fun `command parsing never throws`() {
        val words = listOf("", " ", "=", "a=b", "=x", "world:", "world:arena", "world:a=b", "@a", "@s", "@p", "*",
            "hit", "HIT-LETHAL", "flag captured", "first_blood", "reload", "mute", "pack", "test", "ut", "killer=",
            "killer=Alex", "{killer}", "x".repeat(300))
        repeat(20_000) { seed ->
            val rnd = Random(seed)
            val args = List(rnd.nextInt(0, 6)) { words.random(rnd) }
            commandPlan(args)
            val plan = announcePlan(args)
            if (plan is AnnouncePlan.Play) {
                val shown = present(settings.withCueEnabled(plan.cue), plan.cue, Cue.entries.shuffled(rnd).take(3), plan.tokens, plan.lethal)
                checkNotNull(shown)
            }
            announcerCompletions(args, settings.packNames(), rnd.nextBoolean())
            announceCompletions(args, listOf("Alex", "Sam"), listOf("arena"))
        }
        for (cue in Cue.entries) assertEquals(cue, parseCueToken(cue.id)?.cue)
    }

    @Test
    fun `preferences survive a save and load`(@TempDir dir: File) {
        repeat(200) { seed ->
            val rnd = Random(seed)
            val prefs = PlayerPreferences()
            val ids = List(rnd.nextInt(0, 8)) { UUID(rnd.nextLong(), rnd.nextLong()) }
            for (id in ids) {
                if (rnd.nextBoolean()) prefs.setPack(id, settings.packNames().random(rnd))
                if (rnd.nextBoolean()) prefs.setMuted(id, rnd.nextBoolean())
            }
            val file = File(dir, "p$seed.yml")
            prefs.save(file)
            val back = PlayerPreferences().also { it.load(file) }
            for (id in ids) {
                assertEquals(prefs.packOf(id), back.packOf(id))
                assertEquals(prefs.isMuted(id), back.isMuted(id))
            }
        }
    }
}
