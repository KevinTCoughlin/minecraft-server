package com.example.paintballannouncer

import net.kyori.adventure.text.format.NamedTextColor
import net.kyori.adventure.text.format.TextDecoration
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer
import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PresentationTest {
    private val plain = PlainTextComponentSerializer.plainText()
    private val settings = AnnouncerSettings.defaults

    @Test
    fun `vanilla pack uses the vanilla key and custom pack uses the custom key`() {
        val vanilla = resolveSound(settings, Cue.FIRST_BLOOD, lethal = false)
        val custom = resolveSound(settings.copy(soundPack = SoundPack.CUSTOM), Cue.FIRST_BLOOD, lethal = false)

        assertEquals(SoundPack.VANILLA, vanilla.pack)
        assertEquals("ENTITY_PLAYER_LEVELUP", vanilla.key)
        assertEquals(SoundPack.CUSTOM, custom.pack)
        assertEquals("announcer:ut.first_blood", custom.key)
    }

    @Test
    fun `a blank custom key falls back to the vanilla sound`() {
        val spec = defaultSpec(Cue.FIRST_BLOOD).copy(customSound = "  ")
        val custom = settings.copy(soundPack = SoundPack.CUSTOM).withCue(Cue.FIRST_BLOOD, spec)

        val resolved = resolveSound(custom, Cue.FIRST_BLOOD, lethal = false)

        assertEquals(SoundPack.VANILLA, resolved.pack)
        assertEquals("ENTITY_PLAYER_LEVELUP", resolved.key)
    }

    @Test
    fun `a cue pack overrides the global pack`() {
        val customHit = settings.withCue(Cue.HIT, settings.cue(Cue.HIT).copy(pack = PackChoice.CUSTOM))
        val vanillaStart = settings.copy(soundPack = SoundPack.CUSTOM)
            .withCue(Cue.MATCH_START, settings.cue(Cue.MATCH_START).copy(pack = PackChoice.VANILLA))

        assertEquals("announcer:quake.hit_beep", resolveSound(customHit, Cue.HIT, lethal = false).key)
        assertEquals(SoundPack.CUSTOM, resolveSound(customHit, Cue.HIT, lethal = false).pack)
        assertEquals("BLOCK_BELL_USE", resolveSound(vanillaStart, Cue.MATCH_START, lethal = false).key)
        assertEquals(SoundPack.VANILLA, resolveSound(vanillaStart, Cue.MATCH_START, lethal = false).pack)
    }

    @Test
    fun `a blank or unknown vanilla sound name does not throw`() {
        assertNull(vanillaSound("  "))
        assertNull(vanillaSound("NOT_A_SOUND"))
    }

    @Test
    fun `a lethal hit raises the pitch and other cues ignore that flag`() {
        val hit = resolveSound(settings, Cue.HIT, lethal = false)
        val lethal = resolveSound(settings, Cue.HIT, lethal = true)
        val start = resolveSound(settings, Cue.MATCH_START, lethal = true)

        assertEquals(1.5f, hit.pitch)
        assertEquals(2.0f, lethal.pitch)
        assertEquals(0.5f, hit.volume)
        assertEquals(resolveSound(settings, Cue.MATCH_START, lethal = false).pitch, start.pitch)
    }

    @Test
    fun `tokens fill the title and an unknown token is left alone`() {
        assertEquals("Red WINS!", applyTokens("{team} WINS!", mapOf("team" to "Red")))
        assertEquals("Hi {nope}", applyTokens("Hi {nope}", mapOf("killer" to "Alex")))
    }

    @Test
    fun `a kill title keeps multi-kill priority and puts the other callouts underneath`() {
        val callout = checkNotNull(
            selectKill(
                KillFacts(
                    firstBlood = false,
                    multiKill = 2,
                    killerStreak = 3,
                    shutdown = true,
                    killerBot = false,
                    victimBot = false,
                ),
                settings,
            ),
        )
        val shown = present(
            settings,
            callout.primary,
            callout.also,
            mapOf("killer" to "Alex", "victim" to "Sam"),
            lethal = false,
        )

        assertNotNull(shown)
        assertEquals("DOUBLE KILL!", shown.title)
        assertEquals("gold", shown.titleColor)
        assertTrue(shown.subtitle.contains("SHUTDOWN!"))
        assertTrue(shown.subtitle.contains("KILLING SPREE!"))
        assertTrue(shown.subtitle.contains("Alex"))
        assertFalse(shown.soundOnly)
        assertEquals(5, shown.fadeInTicks)
        assertEquals(30, shown.stayTicks)
        assertEquals(8, shown.fadeOutTicks)
    }

    @Test
    fun `double kill title is gold and the name sits in the subtitle`() {
        val shown = present(
            settings,
            Cue.DOUBLE_KILL,
            emptyList(),
            mapOf("killer" to "Alex"),
            lethal = false,
        )

        assertNotNull(shown)
        assertEquals("DOUBLE KILL!", shown.title)
        assertEquals("gold", shown.titleColor)
        assertEquals("Alex", shown.subtitle)
        assertEquals("gray", shown.subtitleColor)
        assertFalse(shown.subtitleBold)
        val title = titleComponent(shown.title, shown.titleColor)
        assertEquals("DOUBLE KILL!", plain.serialize(title))
        assertEquals(NamedTextColor.GOLD, title.color())
        assertTrue(title.hasDecoration(TextDecoration.BOLD))
        assertFalse(title.hasDecoration(TextDecoration.ITALIC))
    }

    @Test
    fun `match lines use the team champion and start copy`() {
        val start = present(settings, Cue.MATCH_START, emptyList(), emptyMap(), lethal = false)
        val victory = present(settings, Cue.MATCH_VICTORY, emptyList(), mapOf("team" to "Red"), lethal = false)
        val champion = present(settings, Cue.MATCH_CHAMPION, emptyList(), mapOf("champion" to "Alex"), lethal = false)
        val draw = present(settings, Cue.MATCH_DRAW, emptyList(), emptyMap(), lethal = false)

        assertEquals("GO! GO! GO!", start?.title)
        assertEquals("FIGHT!", start?.subtitle)
        assertEquals("Red WINS!", victory?.title)
        assertEquals("VICTORY!", victory?.subtitle)
        assertEquals("Alex WINS!", champion?.title)
        assertEquals("CHAMPION!", champion?.subtitle)
        assertEquals("DRAW!", draw?.title)
        assertEquals("Even match!", draw?.subtitle)
    }

    @Test
    fun `a hit preview is sound only and a disabled cue can still be previewed`() {
        val off = settings.copy(enabled = false)
            .withCue(Cue.FIRST_BLOOD, settings.cue(Cue.FIRST_BLOOD).copy(enabled = false))
        val hit = preview(off, Cue.HIT, lethal = true)
        val blood = preview(off, Cue.FIRST_BLOOD, lethal = false)

        assertNotNull(hit)
        assertTrue(hit.soundOnly)
        assertEquals(2.0f, hit.pitch)
        assertEquals("ENTITY_ARROW_HIT_PLAYER", hit.soundKey)
        assertNotNull(blood)
        assertEquals("FIRST BLOOD!", blood.title)
        assertEquals("Alex", blood.subtitle)
        assertNull(present(off, Cue.FIRST_BLOOD, emptyList(), PREVIEW_TOKENS, lethal = false))
    }

    @Test
    fun `an unknown color falls back to white`() {
        assertEquals(NamedTextColor.WHITE, namedColor("sparkle"))
        assertEquals(NamedTextColor.LIGHT_PURPLE, namedColor("light_purple"))
    }
}
