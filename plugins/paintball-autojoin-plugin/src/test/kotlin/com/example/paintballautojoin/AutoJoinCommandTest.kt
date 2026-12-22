package com.example.paintballautojoin

import net.kyori.adventure.text.serializer.legacy.LegacyComponentSerializer
import org.junit.jupiter.api.Test
import kotlin.test.assertEquals

class AutoJoinCommandTest {
    private val legacy = LegacyComponentSerializer.legacySection()

    @Test
    fun `reload is accepted in any case`() {
        assertEquals(CommandAction.Reload, commandAction(arrayOf("reload")))
        assertEquals(CommandAction.Reload, commandAction(arrayOf("Reload")))
        assertEquals(CommandAction.Reload, commandAction(arrayOf("RELOAD")))
    }

    @Test
    fun `anything other than a single reload prints usage`() {
        assertEquals(CommandAction.Usage, commandAction(emptyArray()))
        assertEquals(CommandAction.Usage, commandAction(arrayOf("reload", "now")))
        assertEquals(CommandAction.Usage, commandAction(arrayOf("status")))
        assertEquals(CommandAction.Usage, commandAction(arrayOf(" reload")))
    }

    @Test
    fun `reload message reports the new enabled and auto-start values`() {
        val on = AutoJoinSettings.defaults
        val off = on.copy(enabled = false, autoStart = false, autoRestart = false)

        assertEquals(
            "PaintballAutoJoin reloaded: enabled=true auto-start=true auto-restart=true",
            legacy.serialize(reloadedMessage(on)),
        )
        assertEquals(
            "PaintballAutoJoin reloaded: enabled=false auto-start=false auto-restart=false",
            legacy.serialize(reloadedMessage(off)),
        )
    }

    @Test
    fun `usage names the label the player typed`() {
        assertEquals(
            "/pbaj reload  (edit plugins/PaintballAutoJoin/config.yml first)",
            legacy.serialize(usageMessage("pbaj")),
        )
        assertEquals(
            "/paintballautojoin reload  (edit plugins/PaintballAutoJoin/config.yml first)",
            legacy.serialize(usageMessage("paintballautojoin")),
        )
    }

    @Test
    fun `enable log keeps the prototype text`() {
        assertEquals(
            "PaintballAutoJoin enabled=true arena=lasertag world=lasertag-test joinDelay=70t",
            enabledStatus(AutoJoinSettings.defaults),
        )
    }

    @Test
    fun `presence log names an enabled plugin and a missing one`() {
        assertEquals("RPEPaintball v0.5.2 is installed.", presenceMessage("RPEPaintball", "0.5.2", true))
        assertEquals("RPEngine v0.3.6 is installed.", presenceMessage("RPEngine", "0.3.6", true))
        assertEquals("RPEPaintball is not installed.", presenceMessage("RPEPaintball", null, false))
        assertEquals(
            "RPEngine v0.3.6 is installed but not enabled.",
            presenceMessage("RPEngine", "0.3.6", false),
        )
    }
}
