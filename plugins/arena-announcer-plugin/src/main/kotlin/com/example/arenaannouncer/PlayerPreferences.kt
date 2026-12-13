package com.example.arenaannouncer

import org.bukkit.configuration.file.YamlConfiguration
import java.io.File
import java.util.UUID

/** Per-player pack and mute. Stored in the plugin folder so a reconnect keeps the choice. */
internal class PlayerPreferences {
    private val packs = linkedMapOf<UUID, String>()
    private val muted = linkedSetOf<UUID>()

    fun packOf(id: UUID): String? = packs[id]

    fun isMuted(id: UUID): Boolean = id in muted

    fun setPack(id: UUID, pack: String) {
        packs[id] = pack
    }

    fun setMuted(id: UUID, value: Boolean) {
        if (value) muted.add(id) else muted.remove(id)
    }

    fun load(file: File) {
        packs.clear()
        muted.clear()
        if (!file.isFile) return
        val config = YamlConfiguration.loadConfiguration(file)
        val section = config.getConfigurationSection("players") ?: return
        for (key in section.getKeys(false)) {
            val id = parseId(key) ?: continue
            val pack = section.getString("$key.pack")?.trim()?.lowercase().orEmpty()
            if (pack.isNotEmpty()) packs[id] = pack
            if (section.getBoolean("$key.muted")) muted.add(id)
        }
    }

    fun save(file: File) {
        val config = YamlConfiguration()
        for (id in (packs.keys + muted).toSortedSet(compareBy { it.toString() })) {
            packs[id]?.let { config.set("players.$id.pack", it) }
            if (id in muted) config.set("players.$id.muted", true)
        }
        file.parentFile?.mkdirs()
        config.save(file)
    }

    private fun parseId(raw: String): UUID? = try {
        UUID.fromString(raw)
    } catch (_: IllegalArgumentException) {
        null
    }
}
