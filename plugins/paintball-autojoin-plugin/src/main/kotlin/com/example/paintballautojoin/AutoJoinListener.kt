package com.example.paintballautojoin

import org.bukkit.entity.Player
import org.bukkit.event.EventHandler
import org.bukkit.event.Listener
import org.bukkit.event.player.PlayerJoinEvent
import java.util.UUID

/**
 * On login, wait for Geyser and RP Engine to finish loading the resource pack,
 * run `/pb join`, then `/pb start` when auto-start is on.
 *
 * Only [PlayerJoinEvent] is handled, so `/pb leave` and `/mv tp` stay put.
 */
class AutoJoinListener(private val plugin: PaintballAutoJoinPlugin) : Listener {

    @EventHandler
    fun onPlayerJoin(event: PlayerJoinEvent) {
        val plan = planLogin(plugin.settings, event.player.hasPermission(SKIP_PERMISSION))
        if (plan is LoginPlan.ScheduleJoin) {
            val playerId = event.player.uniqueId
            plugin.server.scheduler.runTaskLater(
                plugin,
                Runnable { step1(playerId, firstTry = true) },
                plan.delayTicks,
            )
        }
    }

    private fun step1(playerId: UUID, firstTry: Boolean) {
        val player = plugin.server.getPlayer(playerId)
        when (val plan = planStep1(plugin.settings, player.toView())) {
            Step1Plan.Abort -> Unit
            is Step1Plan.MissingWorld -> plugin.logger.warning(plan.warning)
            is Step1Plan.Join -> {
                if (player == null) return
                player.performCommand(plan.command)
                plugin.server.scheduler.runTaskLater(
                    plugin,
                    Runnable { step2(playerId, firstTry) },
                    plan.checkDelayTicks,
                )
            }
        }
    }

    private fun step2(playerId: UUID, firstTry: Boolean) {
        val player = plugin.server.getPlayer(playerId)
        when (val plan = planStep2(plugin.settings, player.toView(), firstTry)) {
            Step2Plan.Abort -> Unit
            is Step2Plan.Fallback -> {
                plugin.logger.warning(plan.warning)
                plugin.server.dispatchCommand(plugin.server.consoleSender, plan.consoleCommand)
                plugin.server.scheduler.runTaskLater(
                    plugin,
                    Runnable { step1(playerId, firstTry = false) },
                    plan.retryDelayTicks,
                )
            }
            is Step2Plan.GiveUp -> plugin.logger.warning(plan.warning)
            Step2Plan.JoinedWithoutStart -> Unit
            is Step2Plan.Start -> {
                if (player == null) return
                val attachment = player.addAttachment(plugin)
                try {
                    attachment.setPermission(plan.temporaryPermission, true)
                    player.performCommand(plan.command)
                } finally {
                    player.removeAttachment(attachment)
                }
                plugin.logger.info(plan.info)
            }
        }
    }

    private fun Player?.toView(): PlayerView? {
        val player = this ?: return null
        return PlayerView(
            online = player.isOnline,
            name = player.name,
            arenaWorldLoaded = plugin.server.getWorld(plugin.settings.world) != null,
            currentWorld = player.world.name,
        )
    }
}
