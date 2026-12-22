package com.example.paintballautojoin

/**
 * A player snapshot the planner can decide on without a server. [arenaWorldLoaded]
 * is whether the configured arena world is loaded, not the player's current world.
 */
internal data class PlayerView(
    val online: Boolean,
    val name: String,
    val arenaWorldLoaded: Boolean,
    val currentWorld: String,
)

internal sealed interface LoginPlan {
    data object Ignore : LoginPlan
    data class ScheduleJoin(val delayTicks: Long) : LoginPlan
}

internal sealed interface Step1Plan {
    data object Abort : Step1Plan
    data class MissingWorld(val warning: String) : Step1Plan
    data class Join(val command: String, val checkDelayTicks: Long) : Step1Plan
}

internal sealed interface Step2Plan {
    data object Abort : Step2Plan
    data class Fallback(
        val warning: String,
        val consoleCommand: String,
        val retryDelayTicks: Long,
    ) : Step2Plan
    data class GiveUp(val warning: String) : Step2Plan
    data object JoinedWithoutStart : Step2Plan
    data class Start(
        val command: String,
        val temporaryPermission: String,
        val info: String,
    ) : Step2Plan
}

internal sealed interface CommandAction {
    data object Reload : CommandAction
    data object Usage : CommandAction
}

/**
 * Login joins the arena. Auto-restart after a match is planned separately.
 * Leaving a match or teleporting to another world does not schedule another join.
 */
internal fun planLogin(settings: AutoJoinSettings, hasSkipPermission: Boolean): LoginPlan {
    if (!settings.enabled || hasSkipPermission) return LoginPlan.Ignore
    return LoginPlan.ScheduleJoin(settings.joinDelayTicks)
}

internal fun planStep1(settings: AutoJoinSettings, player: PlayerView?): Step1Plan {
    if (player == null || !player.online || !settings.enabled) return Step1Plan.Abort
    if (!player.arenaWorldLoaded) {
        return Step1Plan.MissingWorld(worldMissingWarning(settings.world, player.name))
    }
    return Step1Plan.Join(
        command = "pb join ${settings.arena}",
        checkDelayTicks = settings.startDelayTicks,
    )
}

internal fun planStep2(settings: AutoJoinSettings, player: PlayerView?, firstTry: Boolean): Step2Plan {
    if (player == null || !player.online || !settings.enabled) return Step2Plan.Abort
    if (player.currentWorld != settings.world) {
        return if (firstTry) {
            Step2Plan.Fallback(
                warning = fallbackWarning(player.name, settings.world),
                consoleCommand = "mv tp ${player.name} ${settings.world}",
                retryDelayTicks = FALLBACK_RETRY_TICKS,
            )
        } else {
            Step2Plan.GiveUp(giveUpWarning(player.name, settings.world))
        }
    }
    if (!settings.autoStart) return Step2Plan.JoinedWithoutStart
    return Step2Plan.Start(
        command = "pb start ${settings.arena}",
        temporaryPermission = START_PERMISSION,
        info = joinedInfo(player.name, settings.arena),
    )
}

/** `/pbaj reload` reloads config. Anything else prints usage. Both return true to Bukkit. */
internal fun commandAction(args: Array<out String>): CommandAction {
    if (args.size == 1 && args[0].equals("reload", ignoreCase = true)) {
        return CommandAction.Reload
    }
    return CommandAction.Usage
}
