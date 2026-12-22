package com.example.paintballautojoin

import org.bukkit.configuration.MemoryConfiguration
import org.bukkit.configuration.file.YamlConfiguration
import org.junit.jupiter.api.Test
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AutoJoinSettingsTest {

    @Test
    fun `empty config uses the bundled defaults`() {
        assertEquals(AutoJoinSettings.defaults, AutoJoinSettings.from(MemoryConfiguration()))
    }

    @Test
    fun `bundled config file matches the defaults`() {
        val text = checkNotNull(javaClass.classLoader.getResourceAsStream("config.yml"))
            .bufferedReader()
            .use { it.readText() }
        val config = YamlConfiguration.loadConfiguration(text.reader())

        assertEquals(AutoJoinSettings.defaults, AutoJoinSettings.from(config))
        assertTrue(AutoJoinSettings.defaults.enabled)
        assertTrue(AutoJoinSettings.defaults.autoStart)
        assertTrue(AutoJoinSettings.defaults.autoRestart)
        assertEquals("lasertag", AutoJoinSettings.defaults.arena)
        assertEquals("lasertag-test", AutoJoinSettings.defaults.world)
        assertEquals(70L, AutoJoinSettings.defaults.joinDelayTicks)
        assertEquals(20L, AutoJoinSettings.defaults.startDelayTicks)
        assertEquals(200L, AutoJoinSettings.defaults.restartDelayTicks)
    }

    @Test
    fun `an older config without auto-restart keys keeps the new defaults`() {
        val config = MemoryConfiguration()
        config.set("enabled", true)
        config.set("auto-start", true)
        config.set("arena", "lasertag")
        config.set("world", "lasertag-test")
        config.set("join-delay-ticks", 70L)
        config.set("start-delay-ticks", 20L)

        val settings = AutoJoinSettings.from(config)

        assertTrue(settings.autoRestart)
        assertEquals(200L, settings.restartDelayTicks)
        assertTrue(settings.autoStart)
        assertEquals("lasertag", settings.arena)
    }

    @Test
    fun `explicit values are kept`() {
        val config = MemoryConfiguration()
        config.set("enabled", false)
        config.set("auto-start", false)
        config.set("auto-restart", false)
        config.set("arena", "warehouse")
        config.set("world", "warehouse-world")
        config.set("join-delay-ticks", 120L)
        config.set("start-delay-ticks", 1L)
        config.set("restart-delay-ticks", 40L)

        assertEquals(
            AutoJoinSettings(
                enabled = false,
                autoStart = false,
                autoRestart = false,
                arena = "warehouse",
                world = "warehouse-world",
                joinDelayTicks = 120L,
                startDelayTicks = 1L,
                restartDelayTicks = 40L,
            ),
            AutoJoinSettings.from(config),
        )
    }

    @Test
    fun `delays below one tick are raised to one`() {
        val config = MemoryConfiguration()
        config.set("join-delay-ticks", 0L)
        config.set("start-delay-ticks", -5L)
        config.set("restart-delay-ticks", 0L)

        val settings = AutoJoinSettings.from(config)

        assertEquals(1L, settings.joinDelayTicks)
        assertEquals(1L, settings.startDelayTicks)
        assertEquals(1L, settings.restartDelayTicks)
    }

    @Test
    fun `blank arena and world stay blank`() {
        val config = MemoryConfiguration()
        config.set("arena", "")
        config.set("world", "")

        val settings = AutoJoinSettings.from(config)

        assertEquals("", settings.arena)
        assertEquals("", settings.world)
    }

    @Test
    fun `plugin yaml wires the command, permissions, and soft dependencies`() {
        val yaml = File("src/main/resources/plugin.yml").readText()

        assertTrue(yaml.contains("name: PaintballAutoJoin"))
        assertTrue(yaml.contains("main: com.example.paintballautojoin.PaintballAutoJoinPlugin"))
        assertTrue(yaml.contains("api-version: \"\${apiVersion}\""))
        assertTrue(yaml.contains("aliases: [pbaj]"))
        assertTrue(yaml.contains("permission: paintballautojoin.admin"))
        assertTrue(yaml.contains("default: op"))
        assertTrue(yaml.contains("paintballautojoin.skip:"))
        assertTrue(yaml.contains("default: false"))
        assertTrue(yaml.contains("softdepend: [RPEPaintball, Multiverse-Core]"))
        assertFalse(yaml.contains("\ndepend:"))
    }
}
