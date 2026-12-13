package com.example.paintballannouncer

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AudienceAndHooksTest {

    @Test
    fun `callouts go to the arena world and a direct world wins over the remembered one`() {
        val online = listOf(WorldPlayer("Alex", "lasertag"), WorldPlayer("Sam", "parkour"))

        assertEquals(listOf(WorldPlayer("Alex", "lasertag")), playersInWorlds(setOf("lasertag"), online))
        assertEquals(emptyList(), playersInWorlds(emptySet(), online))
        assertEquals(setOf("arena"), resolveWorlds(setOf("arena"), setOf("remembered")))
        assertEquals(setOf("remembered"), resolveWorlds(emptySet(), setOf("remembered")))
        assertEquals(emptySet(), resolveWorlds(emptySet(), emptySet()))
    }

    @Test
    fun `arena worlds are remembered and an empty set does not wipe them`() {
        val worlds = ArenaWorlds()
        worlds.remember("lasertag", setOf("lasertag"))
        worlds.remember("lasertag", emptySet())

        assertEquals(setOf("lasertag"), worlds.recall("lasertag"))
        assertEquals(emptySet(), worlds.recall("missing"))

        worlds.forget("lasertag")
        assertEquals(emptySet(), worlds.recall("lasertag"))
    }

    @Test
    fun `hook messages stay friendly when paintball or its events are missing`() {
        val absent = hookMessage(HookResult(pluginPresent = false, registered = emptyList(), missing = emptyList()))
        val missingEvents = hookMessage(
            HookResult(pluginPresent = true, registered = emptyList(), missing = listOf("PaintballHitEvent")),
        )
        val partial = hookMessage(
            HookResult(
                pluginPresent = true,
                registered = listOf("PaintballHitEvent"),
                missing = listOf("PaintballFlagEvent"),
            ),
        )
        val ready = hookMessage(
            HookResult(
                pluginPresent = true,
                registered = PAINTBALL_EVENT_CLASSES.map { it.first },
                missing = emptyList(),
            ),
        )

        assertTrue(absent.contains("dormant"))
        assertTrue(absent.contains("RPEPaintball is not installed"))
        assertTrue(absent.contains("/pbannouncer test"))
        assertTrue(missingEvents.contains("game event hooks"))
        assertTrue(partial.contains("PaintballHitEvent"))
        assertTrue(partial.contains("PaintballFlagEvent"))
        assertTrue(ready.contains("PaintballHitEvent"))
        assertTrue(ready.contains("PaintballFlagEvent"))
        assertFalse(ready.contains("Not found"))
    }

    @Test
    fun `event class names match the paintball api package`() {
        assertEquals(
            listOf(
                "ai.resourcepack.addons.paintball.api.event.PaintballHitEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballKillEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballMatchStartEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballMatchEndEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballFlagEvent",
            ),
            PAINTBALL_EVENT_CLASSES.map { it.second },
        )
    }

    @Test
    fun `loadEvent uses the given loader and does not throw when the class is missing`() {
        val loader = javaClass.classLoader

        assertEquals(String::class.java, loadEvent(listOf(loader), "java.lang.String"))
        assertNull(loadEvent(listOf(loader), "ai.resourcepack.addons.paintball.api.event.PaintballHitEvent"))
        assertNull(loadEvent(emptyList(), "java.lang.String"))
    }
}
