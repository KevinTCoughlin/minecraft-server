package com.example.paintballannouncer

import org.bukkit.configuration.MemoryConfiguration
import org.bukkit.configuration.file.YamlConfiguration
import org.junit.jupiter.api.Test
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AnnouncerSettingsTest {

    @Test
    fun `empty config uses the bundled defaults`() {
        assertEquals(AnnouncerSettings.defaults, AnnouncerSettings.from(MemoryConfiguration()))
    }

    @Test
    fun `bundled config file matches the defaults`() {
        val text = checkNotNull(javaClass.classLoader.getResourceAsStream("config.yml"))
            .bufferedReader()
            .use { it.readText() }
        val config = YamlConfiguration.loadConfiguration(text.reader())

        assertEquals(AnnouncerSettings.defaults, AnnouncerSettings.from(config))
        assertTrue(AnnouncerSettings.defaults.enabled)
        assertEquals(SoundPack.VANILLA, AnnouncerSettings.defaults.soundPack)
        assertFalse(AnnouncerSettings.defaults.announceBotKills)
        assertEquals(5, AnnouncerSettings.defaults.fadeInTicks)
        assertEquals(30, AnnouncerSettings.defaults.stayTicks)
        assertEquals(8, AnnouncerSettings.defaults.fadeOutTicks)
        assertEquals("FIRST BLOOD!", AnnouncerSettings.defaults.cue(Cue.FIRST_BLOOD).title)
        assertEquals("announcer:quake.hit_beep", AnnouncerSettings.defaults.cue(Cue.HIT).customSound)
        assertEquals("announcer:source.round_start", AnnouncerSettings.defaults.cue(Cue.MATCH_START).customSound)
        assertEquals("announcer:ut.first_blood", AnnouncerSettings.defaults.cue(Cue.FIRST_BLOOD).customSound)
    }

    @Test
    fun `explicit values and an unknown sound pack are kept or ignored`() {
        val config = MemoryConfiguration()
        config.set("enabled", false)
        config.set("sound-pack", "CUSTOM")
        config.set("announce-bot-kills", true)
        config.set("titles.fade-in-ticks", 2)
        config.set("titles.stay-ticks", 40)
        config.set("titles.fade-out-ticks", 3)
        config.set("cues.first_blood.title", "First blood")
        config.set("cues.first_blood.enabled", false)
        config.set("cues.hit.pack", "custom")
        config.set("cues.hit.volume", 0.25)
        config.set("cues.godlike.color", "blue")

        val settings = AnnouncerSettings.from(config)

        assertFalse(settings.enabled)
        assertEquals(SoundPack.CUSTOM, settings.soundPack)
        assertTrue(settings.announceBotKills)
        assertEquals(2, settings.fadeInTicks)
        assertEquals(40, settings.stayTicks)
        assertEquals(3, settings.fadeOutTicks)
        assertEquals("First blood", settings.cue(Cue.FIRST_BLOOD).title)
        assertFalse(settings.cue(Cue.FIRST_BLOOD).enabled)
        assertEquals(PackChoice.CUSTOM, settings.cue(Cue.HIT).pack)
        assertEquals(0.25f, settings.cue(Cue.HIT).volume)
        assertEquals("blue", settings.cue(Cue.GODLIKE).color)
        assertEquals(AnnouncerSettings.defaults.cue(Cue.DOUBLE_KILL), settings.cue(Cue.DOUBLE_KILL))
    }

    @Test
    fun `an unknown sound pack falls back to vanilla and an unknown cue pack is inherited`() {
        val config = MemoryConfiguration()
        config.set("sound-pack", "orchestra")
        config.set("cues.hit.pack", "loud")

        val settings = AnnouncerSettings.from(config)

        assertEquals(SoundPack.VANILLA, settings.soundPack)
        assertEquals(PackChoice.INHERIT, settings.cue(Cue.HIT).pack)
    }

    @Test
    fun `volumes pitches and title times are clamped`() {
        val config = MemoryConfiguration()
        config.set("titles.fade-in-ticks", -4)
        config.set("titles.stay-ticks", 500)
        config.set("titles.fade-out-ticks", -1)
        config.set("cues.hit.volume", 9.0)
        config.set("cues.hit.pitch", 0.1)
        config.set("cues.hit.lethal-pitch", 3.0)
        config.set("cues.shutdown.pitch", Double.NaN)

        val settings = AnnouncerSettings.from(config)

        assertEquals(0, settings.fadeInTicks)
        assertEquals(200, settings.stayTicks)
        assertEquals(0, settings.fadeOutTicks)
        assertEquals(4.0f, settings.cue(Cue.HIT).volume)
        assertEquals(0.5f, settings.cue(Cue.HIT).pitch)
        assertEquals(2.0f, settings.cue(Cue.HIT).lethalPitch)
        assertEquals(AnnouncerSettings.defaults.cue(Cue.SHUTDOWN).pitch, settings.cue(Cue.SHUTDOWN).pitch)
    }

    @Test
    fun `plugin yaml wires the command alias permission and soft dependency`() {
        val yaml = File("src/main/resources/plugin.yml").readText()

        assertTrue(yaml.contains("name: PaintballAnnouncer"))
        assertTrue(yaml.contains("main: com.example.paintballannouncer.PaintballAnnouncerPlugin"))
        assertTrue(yaml.contains("api-version: \"\${apiVersion}\""))
        assertTrue(yaml.contains("aliases: [pba]"))
        assertTrue(yaml.contains("permission: paintballannouncer.admin"))
        assertTrue(yaml.contains("default: op"))
        assertTrue(yaml.contains("softdepend: [RPEPaintball]"))
        assertFalse(yaml.contains("\ndepend:"))
    }
}
