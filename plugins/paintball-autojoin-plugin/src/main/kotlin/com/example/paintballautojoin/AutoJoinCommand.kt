package com.example.paintballautojoin

import org.bukkit.command.Command
import org.bukkit.command.CommandExecutor
import org.bukkit.command.CommandSender

/**
 * `/paintballautojoin` and `/pbaj`. `plugin.yml` requires `paintballautojoin.admin`
 * before Bukkit calls this executor.
 */
class AutoJoinCommand(private val plugin: PaintballAutoJoinPlugin) : CommandExecutor {

    override fun onCommand(
        sender: CommandSender,
        command: Command,
        label: String,
        args: Array<out String>,
    ): Boolean {
        when (commandAction(args)) {
            CommandAction.Reload -> {
                plugin.reloadSettings()
                sender.sendMessage(reloadedMessage(plugin.settings))
            }
            CommandAction.Usage -> sender.sendMessage(usageMessage(label))
        }
        return true
    }
}
