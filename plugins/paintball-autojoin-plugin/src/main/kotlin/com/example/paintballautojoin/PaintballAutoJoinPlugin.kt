package com.example.paintballautojoin

import org.bukkit.plugin.java.JavaPlugin
import org.bukkit.scheduler.BukkitTask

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

    private var autoRestart: AutoRestartController? = null
    private var restartPoll: BukkitTask? = null
    private var loggedUnreadableArena = false

    override fun onEnable() {
        saveDefaultConfig()
        reloadConfig()
        settings = AutoJoinSettings.from(config)

        getCommand("paintballautojoin")?.setExecutor(AutoJoinCommand(this))
        server.pluginManager.registerEvents(AutoJoinListener(this), this)
        startAutoRestart()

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
        stopAutoRestart()
        logger.info("${pluginMeta.name} has been disabled!")
    }

    internal fun reloadSettings() {
        reloadConfig()
        settings = AutoJoinSettings.from(config)
        loggedUnreadableArena = false
        autoRestart?.onReload()
    }

    private fun startAutoRestart() {
        autoRestart = AutoRestartController(
            settings = { settings },
            snapshot = { currentArena() },
            scheduler = DelayScheduler { delayTicks, task ->
                val scheduled = server.scheduler.runTaskLater(this, Runnable { task() }, delayTicks)
                ScheduledTask { scheduled.cancel() }
            },
            startMatch = { command, snapshot -> startArena(command, snapshot) },
        )
        restartPoll = server.scheduler.runTaskTimer(
            this,
            Runnable { autoRestart?.poll() },
            RESTART_CHECK_TICKS,
            RESTART_CHECK_TICKS,
        )
    }

    private fun stopAutoRestart() {
        restartPoll?.cancel()
        restartPoll = null
        autoRestart?.cancelAll()
        autoRestart = null
    }

    private fun currentArena(): ArenaSnapshot {
        val paintball = server.pluginManager.getPlugin("RPEPaintball")
        val snapshot = if (paintball == null || !paintball.isEnabled) {
            ArenaSnapshot.unreadable
        } else {
            readArenaSnapshot(paintball, settings.arena)
        }
        if (!snapshot.readable && settings.enabled && settings.autoRestart && !loggedUnreadableArena) {
            loggedUnreadableArena = true
            logger.info("PaintballAutoJoin auto-restart is idle until RPEPaintball arena state can be read.")
        }
        return snapshot
    }

    private fun startArena(command: String, snapshot: ArenaSnapshot) {
        val starter = snapshot.starterId?.let { server.getPlayer(it) }
        if (starter != null && starter.isOnline) {
            val attachment = starter.addAttachment(this)
            try {
                attachment.setPermission(START_PERMISSION, true)
                starter.performCommand(command)
            } finally {
                starter.removeAttachment(attachment)
            }
        } else {
            server.dispatchCommand(server.consoleSender, command)
        }
        logger.info(restartedInfo(settings.arena))
    }
}
