package com.example.paintballannouncer

import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer
import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AnnouncerCommandTest {
    private val plain = PlainTextComponentSerializer.plainText()

    @Test
    fun `reload is accepted in any case`() {
        assertEquals(CommandPlan.Reload, commandPlan(listOf("reload")))
        assertEquals(CommandPlan.Reload, commandPlan(listOf("Reload")))
        assertEquals(CommandPlan.Reload, commandPlan(listOf("RELOAD")))
    }

    @Test
    fun `test resolves cue ids aliases and a lethal hit`() {
        assertEquals(CommandPlan.Preview(Cue.FIRST_BLOOD, lethal = false), commandPlan(listOf("test", "first_blood")))
        assertEquals(CommandPlan.Preview(Cue.DOUBLE_KILL, lethal = false), commandPlan(listOf("test", "Double-Kill")))
        assertEquals(CommandPlan.Preview(Cue.MONSTER_KILL, lethal = false), commandPlan(listOf("test", "monster_kill")))
        assertEquals(CommandPlan.Preview(Cue.GODLIKE, lethal = false), commandPlan(listOf("test", "godlike")))
        assertEquals(CommandPlan.Preview(Cue.HIT, lethal = false), commandPlan(listOf("test", "hit")))
        assertEquals(CommandPlan.Preview(Cue.HIT, lethal = true), commandPlan(listOf("test", "hit_lethal")))
        assertEquals(CommandPlan.Preview(Cue.MATCH_START, lethal = false), commandPlan(listOf("test", "match_start")))
        assertEquals(CommandPlan.Preview(Cue.FLAG_CAPTURE, lethal = false), commandPlan(listOf("test", "flag_capture")))
        assertEquals(CommandPlan.Preview(Cue.FLAG_CAPTURE, lethal = false), commandPlan(listOf("test", "flag_captured")))
    }

    @Test
    fun `an unknown cue and a bare command are not a reload`() {
        assertEquals(CommandPlan.Unknown("nope"), commandPlan(listOf("test", "nope")))
        assertEquals(CommandPlan.Usage, commandPlan(emptyList()))
        assertEquals(CommandPlan.Usage, commandPlan(listOf("test")))
        assertEquals(CommandPlan.Usage, commandPlan(listOf("reload", "now")))
        assertEquals(CommandPlan.Usage, commandPlan(listOf("status")))
    }

    @Test
    fun `tab completion offers reload test and cue ids`() {
        assertEquals(listOf("reload", "test"), completions(listOf("")))
        assertEquals(listOf("reload"), completions(listOf("rel")))
        assertTrue(completions(listOf("test", "")).contains("first_blood"))
        assertTrue(completions(listOf("test", "")).contains("hit_lethal"))
        assertEquals(listOf("first_blood"), completions(listOf("test", "first")))
        assertEquals(listOf("flag_capture"), completions(listOf("test", "flag_c")))
        assertEquals(emptyList(), completions(listOf("test", "first_blood", "extra")))
    }

    @Test
    fun `messages name the command the player typed`() {
        assertEquals(
            "PaintballAnnouncer reloaded: enabled=true sound-pack=vanilla announce-bot-kills=false",
            plain.serialize(reloadedMessage(AnnouncerSettings.defaults)),
        )
        assertEquals(
            "PaintballAnnouncer enabled=true sound-pack=vanilla announce-bot-kills=false",
            enabledStatus(AnnouncerSettings.defaults),
        )
        assertEquals(
            "/pba reload  |  /pba test <cue>  (plugins/PaintballAnnouncer/config.yml)",
            plain.serialize(usageMessage("pba")),
        )
        assertEquals("Playing first_blood.", plain.serialize(previewMessage(Cue.FIRST_BLOOD, lethal = false)))
        assertEquals("Playing hit_lethal.", plain.serialize(previewMessage(Cue.HIT, lethal = true)))
        assertEquals(
            "Unknown cue 'nope'. Try first_blood, double_kill, monster_kill, godlike, hit, match_start, flag_capture.",
            plain.serialize(unknownCueMessage("nope")),
        )
        assertEquals("Only a player can preview a cue.", plain.serialize(playersOnlyMessage()))
    }
}
