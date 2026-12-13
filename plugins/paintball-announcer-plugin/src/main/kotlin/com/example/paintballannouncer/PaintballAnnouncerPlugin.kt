package com.example.paintballannouncer

import org.bukkit.plugin.java.JavaPlugin

/**
 * Unreal Tournament, Quake, and Source callouts for RPE Paintball.
 *
 * RPE Paintball is a soft dependency. The plugin still enables when it is
 * absent, logs that the announcer is dormant, and keeps `/pbannouncer test`
 * available. Event classes are loaded from that plugin at runtime, so this
 * jar does not need the paintball sources to compile.
 */
class PaintballAnnouncerPlugin : JavaPlugin() {

    internal var settings: AnnouncerSettings = AnnouncerSettings.defaults
        private set

    override fun onEnable() {
        saveDefaultConfig()
        reloadSettings()

        val command = getCommand("pbannouncer")
        if (command == null) {
            logger.warning("PaintballAnnouncer could not register /pbannouncer.")
        } else {
            val executor = AnnouncerCommand(this)
            command.setExecutor(executor)
            command.tabCompleter = executor
        }

        logger.info("${pluginMeta.name} v${pluginMeta.version} has been enabled!")
        logger.info(enabledStatus(settings))
        val hooked = try {
            registerPaintballEvents(this, logger)
        } catch (ex: Exception) {
            logger.warning(
                "PaintballAnnouncer is dormant: the paintball events could not be hooked " +
                    "(${ex.javaClass.simpleName}).",
            )
            null
        }
        if (hooked != null) logger.info(hookMessage(hooked))
    }

    override fun onDisable() {
        logger.info("${pluginMeta.name} has been disabled!")
    }

    internal fun reloadSettings() {
        reloadConfig()
        settings = AnnouncerSettings.from(config)
    }
}
