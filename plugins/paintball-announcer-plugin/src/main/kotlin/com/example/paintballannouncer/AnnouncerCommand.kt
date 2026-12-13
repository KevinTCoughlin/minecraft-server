package com.example.paintballannouncer

import org.bukkit.command.Command
import org.bukkit.command.CommandExecutor
import org.bukkit.command.CommandSender
import org.bukkit.command.TabCompleter
import org.bukkit.entity.Player

/**
 * `/pbannouncer` and `/pba`. `plugin.yml` requires `paintballannouncer.admin`
 * before Bukkit calls this executor.
 */
class AnnouncerCommand(private val plugin: PaintballAnnouncerPlugin) : CommandExecutor, TabCompleter {

    override fun onCommand(
        sender: CommandSender,
        command: Command,
        label: String,
        args: Array<out String>,
    ): Boolean {
        when (val plan = commandPlan(args.toList())) {
            CommandPlan.Reload -> {
                plugin.reloadSettings()
                sender.sendMessage(reloadedMessage(plugin.settings))
            }
            CommandPlan.Usage -> sender.sendMessage(usageMessage(label))
            is CommandPlan.Unknown -> sender.sendMessage(unknownCueMessage(plan.name))
            is CommandPlan.Preview -> playPreview(sender, plan)
        }
        return true
    }

    override fun onTabComplete(
        sender: CommandSender,
        command: Command,
        label: String,
        args: Array<out String>,
    ): List<String> = completions(args.toList())

    private fun playPreview(sender: CommandSender, plan: CommandPlan.Preview) {
        val player = sender as? Player
        if (player == null) {
            sender.sendMessage(playersOnlyMessage())
            return
        }
        val presentation = preview(plugin.settings, plan.cue, plan.lethal)
        if (presentation == null) {
            sender.sendMessage(usageMessage("pbannouncer"))
            return
        }
        playResolved(player, presentation)
        sender.sendMessage(previewMessage(plan.cue, plan.lethal))
    }
}
