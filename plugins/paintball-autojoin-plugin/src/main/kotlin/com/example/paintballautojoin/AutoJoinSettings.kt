package com.example.paintballautojoin

import org.bukkit.configuration.Configuration
import kotlin.math.max

/**
 * Values read from `config.yml`. Missing keys use the same defaults as the
 * bundled file. Delays below one tick are raised to one tick.
 */
internal data class AutoJoinSettings(
    val enabled: Boolean,
    val autoStart: Boolean,
    val autoRestart: Boolean,
    val arena: String,
    val world: String,
    val joinDelayTicks: Long,
    val startDelayTicks: Long,
    val restartDelayTicks: Long,
) {
    companion object {
        const val DEFAULT_ENABLED: Boolean = true
        const val DEFAULT_AUTO_START: Boolean = true
        const val DEFAULT_AUTO_RESTART: Boolean = true
        const val DEFAULT_ARENA: String = "lasertag"
        const val DEFAULT_WORLD: String = "lasertag-test"
        const val DEFAULT_JOIN_DELAY_TICKS: Long = 70L
        const val DEFAULT_START_DELAY_TICKS: Long = 20L
        const val DEFAULT_RESTART_DELAY_TICKS: Long = 200L
        const val MIN_DELAY_TICKS: Long = 1L

        val defaults: AutoJoinSettings = AutoJoinSettings(
            enabled = DEFAULT_ENABLED,
            autoStart = DEFAULT_AUTO_START,
            autoRestart = DEFAULT_AUTO_RESTART,
            arena = DEFAULT_ARENA,
            world = DEFAULT_WORLD,
            joinDelayTicks = DEFAULT_JOIN_DELAY_TICKS,
            startDelayTicks = DEFAULT_START_DELAY_TICKS,
            restartDelayTicks = DEFAULT_RESTART_DELAY_TICKS,
        )

        fun from(config: Configuration): AutoJoinSettings = AutoJoinSettings(
            enabled = config.getBoolean("enabled", DEFAULT_ENABLED),
            autoStart = config.getBoolean("auto-start", DEFAULT_AUTO_START),
            autoRestart = config.getBoolean("auto-restart", DEFAULT_AUTO_RESTART),
            arena = config.getString("arena", DEFAULT_ARENA) ?: DEFAULT_ARENA,
            world = config.getString("world", DEFAULT_WORLD) ?: DEFAULT_WORLD,
            joinDelayTicks = delayTicks(config, "join-delay-ticks", DEFAULT_JOIN_DELAY_TICKS),
            startDelayTicks = delayTicks(config, "start-delay-ticks", DEFAULT_START_DELAY_TICKS),
            restartDelayTicks = delayTicks(config, "restart-delay-ticks", DEFAULT_RESTART_DELAY_TICKS),
        )

        private fun delayTicks(config: Configuration, key: String, default: Long): Long =
            max(MIN_DELAY_TICKS, config.getLong(key, default))
    }
}
