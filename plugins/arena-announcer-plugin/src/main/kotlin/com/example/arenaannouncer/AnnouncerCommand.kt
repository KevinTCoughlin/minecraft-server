package com.example.arenaannouncer

import org.bukkit.command.Command
import org.bukkit.command.CommandExecutor
import org.bukkit.command.CommandSender
import org.bukkit.command.TabCompleter
import org.bukkit.entity.Player

/** `/announcer` for players and admins, and `/announce` for command blocks and other games. */
class AnnouncerCommand(private val plugin: ArenaAnnouncerPlugin) : CommandExecutor, TabCompleter {

    override fun onCommand(
        sender: CommandSender,
        command: Command,
        label: String,
        args: Array<out String>,
    ): Boolean {
        if (command.name.equals("announce", ignoreCase = true)) {
            announce(sender, args.toList())
        } else {
            announcer(sender, label, args.toList())
        }
        return true
    }

    override fun onTabComplete(
        sender: CommandSender,
        command: Command,
        label: String,
        args: Array<out String>,
    ): List<String> {
        val typed = args.toList()
        return if (command.name.equals("announce", ignoreCase = true)) {
            if (!sender.hasPermission(PERMISSION_TRIGGER)) emptyList()
            else announceCompletions(typed, plugin.onlineNames(), plugin.worldNames())
        } else {
            announcerCompletions(typed, plugin.engine.settings.packNames(), sender.hasPermission(PERMISSION_ADMIN))
        }
    }

    private fun announcer(sender: CommandSender, label: String, args: List<String>) {
        when (val plan = commandPlan(args)) {
            CommandPlan.Reload -> {
                if (!sender.hasPermission(PERMISSION_ADMIN)) {
                    sender.sendMessage(noPermissionMessage())
                    return
                }
                plugin.reloadSettings()
                sender.sendMessage(reloadedMessage(plugin.engine.settings))
            }
            CommandPlan.Mute -> {
                val player = sender as? Player
                if (player == null) {
                    sender.sendMessage(playersOnlyMessage("mute the announcer"))
                    return
                }
                val muted = plugin.toggleMute(player)
                sender.sendMessage(mutedMessage(muted))
            }
            is CommandPlan.Pack -> {
                val player = sender as? Player
                if (player == null) {
                    sender.sendMessage(playersOnlyMessage("choose a sound pack"))
                    return
                }
                val known = plugin.engine.settings.packNames()
                val pack = canonicalPack(plan.name, plugin.engine.settings)
                if (pack == null) {
                    sender.sendMessage(unknownPackMessage(plan.name, known))
                    return
                }
                plugin.setPack(player, pack)
                sender.sendMessage(packSelectedMessage(pack, plugin.packDeliveryActive()))
            }
            is CommandPlan.Preview -> {
                if (!sender.hasPermission(PERMISSION_ADMIN)) {
                    sender.sendMessage(noPermissionMessage())
                    return
                }
                val player = sender as? Player
                if (player == null) {
                    sender.sendMessage(playersOnlyMessage("preview a cue"))
                    return
                }
                plugin.preview(player, plan.cue, plan.lethal)
                sender.sendMessage(previewMessage(plan.cue, plan.lethal))
            }
            is CommandPlan.Unknown -> sender.sendMessage(unknownCueMessage(plan.name))
            CommandPlan.Usage -> sender.sendMessage(usageMessage(label))
        }
    }

    private fun announce(sender: CommandSender, args: List<String>) {
        when (val plan = announcePlan(args)) {
            AnnouncePlan.Usage -> sender.sendMessage(announceUsageMessage())
            is AnnouncePlan.BadCue -> sender.sendMessage(unknownCueMessage(plan.name))
            is AnnouncePlan.Play -> {
                if (plan.target is AnnounceTarget.Self && sender !is Player) {
                    sender.sendMessage(consoleTargetMessage())
                    return
                }
                val who = plugin.announce(sender, plan)
                sender.sendMessage(announcedMessage(plan.cue, who))
            }
        }
    }
}
