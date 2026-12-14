package com.example.paintballautojoin

import org.bukkit.plugin.java.JavaPlugin

/**
 * Logs players into the configured RPE Paintball arena.
 *
 * RPE Paintball and Multiverse-Core are soft dependencies: this plugin still
 * enables when they are absent, and the `/pb` and `/mv` commands no-op until
 * those plugins provide them.
 */
class PaintballAutoJoinPlugin : JavaPlugin() {

    internal var settings: AutoJoinSettings = AutoJoinSettings.defaults
        private set

    override fun onEnable() {
        saveDefaultConfig()
        reloadSettings()

        getCommand("paintballautojoin")?.setExecutor(AutoJoinCommand(this))
        server.pluginManager.registerEvents(AutoJoinListener(this), this)

        logger.info("${pluginMeta.name} v${pluginMeta.version} has been enabled!")
        logger.info(enabledStatus(settings))
        // RPEPaintball depends on RPEngine, and this plugin soft-depends on
        // RPEPaintball, so both are already enabled when they are installed.
        logPresence("RPEPaintball")
        logPresence("RPEngine")
    }

    private fun logPresence(name: String) {
        val found = server.pluginManager.getPlugin(name)
        logger.info(presenceMessage(name, found?.pluginMeta?.version, found?.isEnabled == true))
    }

    override fun onDisable() {
        logger.info("${pluginMeta.name} has been disabled!")
    }

    internal fun reloadSettings() {
        reloadConfig()
        settings = AutoJoinSettings.from(config)
    }
}
