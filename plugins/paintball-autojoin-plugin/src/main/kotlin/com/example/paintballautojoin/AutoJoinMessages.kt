package com.example.paintballautojoin

import net.kyori.adventure.text.Component

/** Players with this permission are left where they logged in. */
internal const val SKIP_PERMISSION: String = "paintballautojoin.skip"

/**
 * Granted only for the `/pb start` call. RPE Paintball treats "a match is
 * already on" as a successful no-op, so starting again is safe.
 */
internal const val START_PERMISSION: String = "paintball.start"

/** Ticks to wait after `/mv tp` before trying `/pb join` again. */
internal const val FALLBACK_RETRY_TICKS: Long = 20L

/** How often auto-restart reads the arena. One second is enough to catch Ending. */
internal const val RESTART_CHECK_TICKS: Long = 20L

internal fun enabledStatus(settings: AutoJoinSettings): String =
    "PaintballAutoJoin enabled=${settings.enabled} arena=${settings.arena} world=${settings.world} joinDelay=${settings.joinDelayTicks}t"

/**
 * What to log when a soft dependency is already loaded.
 * [version] is null when the plugin is absent. A plugin that loaded and then
 * disabled itself is not treated as ready.
 */
internal fun presenceMessage(name: String, version: String?, enabled: Boolean): String = when {
    version.isNullOrEmpty() -> "$name is not installed."
    !enabled -> "$name v$version is installed but not enabled."
    else -> "$name v$version is installed."
}

internal fun reloadedMessage(settings: AutoJoinSettings): Component =
    Component.text(
        "PaintballAutoJoin reloaded: enabled=${settings.enabled} auto-start=${settings.autoStart} auto-restart=${settings.autoRestart}",
    )

internal fun usageMessage(label: String): Component =
    Component.text("/$label reload  (edit plugins/PaintballAutoJoin/config.yml first)")

internal fun worldMissingWarning(world: String, playerName: String): String =
    "World $world is not loaded; not auto-joining $playerName"

internal fun fallbackWarning(playerName: String, world: String): String =
    "$playerName not in $world after /pb join; using /mv tp then retrying"

internal fun giveUpWarning(playerName: String, world: String): String =
    "$playerName still not in $world; giving up"

internal fun joinedInfo(playerName: String, arena: String): String =
    "Auto-joined $playerName to $arena"

internal fun restartedInfo(arena: String): String =
    "Auto-restarted $arena"
