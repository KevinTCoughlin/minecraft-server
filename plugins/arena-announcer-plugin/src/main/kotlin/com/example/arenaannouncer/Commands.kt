package com.example.arenaannouncer

import net.kyori.adventure.text.Component

internal sealed interface CommandPlan {
    data object Reload : CommandPlan
    data object Mute : CommandPlan
    data object Usage : CommandPlan
    data class Pack(val name: String) : CommandPlan
    data class Preview(val cue: Cue, val lethal: Boolean) : CommandPlan
    data class Unknown(val name: String) : CommandPlan
}

internal sealed interface AnnounceTarget {
    data object Self : AnnounceTarget
    data object Everyone : AnnounceTarget
    data class Player(val name: String) : AnnounceTarget
    data class World(val name: String) : AnnounceTarget
}

internal sealed interface AnnouncePlan {
    data class Play(
        val cue: Cue,
        val lethal: Boolean,
        val target: AnnounceTarget,
        val tokens: Map<String, String>,
    ) : AnnouncePlan

    data class BadCue(val name: String) : AnnouncePlan
    data object Usage : AnnouncePlan
}

internal data class CueToken(val cue: Cue, val lethal: Boolean)

internal const val PERMISSION_USE: String = "arenaannouncer.use"
internal const val PERMISSION_ADMIN: String = "arenaannouncer.admin"
internal const val PERMISSION_TRIGGER: String = "arenaannouncer.trigger"

internal fun commandPlan(args: List<String>): CommandPlan {
    if (args.size == 1 && args[0].equals("reload", ignoreCase = true)) return CommandPlan.Reload
    if (args.size == 1 && args[0].equals("mute", ignoreCase = true)) return CommandPlan.Mute
    if (args.size == 2 && args[0].equals("pack", ignoreCase = true)) return CommandPlan.Pack(args[1])
    if (args.size == 2 && args[0].equals("test", ignoreCase = true)) {
        val token = parseCueToken(args[1]) ?: return CommandPlan.Unknown(args[1])
        return CommandPlan.Preview(token.cue, token.lethal)
    }
    return CommandPlan.Usage
}

internal fun announcePlan(args: List<String>): AnnouncePlan {
    if (args.isEmpty()) return AnnouncePlan.Usage
    val token = parseCueToken(args[0]) ?: return AnnouncePlan.BadCue(args[0])
    if (args.size == 1) return AnnouncePlan.Play(token.cue, token.lethal, AnnounceTarget.Self, emptyMap())
    val second = args[1]
    val tokensStart: Int
    val target: AnnounceTarget
    if (second.contains('=') && !second.startsWith("world:")) {
        target = AnnounceTarget.Self
        tokensStart = 1
    } else {
        target = parseTarget(second)
        tokensStart = 2
    }
    return AnnouncePlan.Play(token.cue, token.lethal, target, parseTokens(args.drop(tokensStart)))
}

internal fun parseCueToken(raw: String): CueToken? {
    val key = raw.trim().lowercase().replace('-', '_').replace(' ', '_')
    return when (key) {
        "hit_lethal", "lethal_hit", "lethal" -> CueToken(Cue.HIT, lethal = true)
        "flag_captured" -> CueToken(Cue.FLAG_CAPTURE, lethal = false)
        else -> Cue.byId(key)?.let { CueToken(it, lethal = false) }
    }
}

internal fun announcerCompletions(args: List<String>, packs: List<String>, admin: Boolean): List<String> {
    val actions = buildList {
        add("mute")
        add("pack")
        if (admin) {
            add("reload")
            add("test")
        }
    }
    if (args.size <= 1) {
        val prefix = args.firstOrNull().orEmpty().lowercase()
        return actions.filter { it.startsWith(prefix) }
    }
    if (args.size == 2 && args[0].equals("pack", ignoreCase = true)) {
        val prefix = args[1].lowercase()
        return packs.filter { it.startsWith(prefix) }
    }
    if (args.size == 2 && admin && args[0].equals("test", ignoreCase = true)) {
        val prefix = args[1].lowercase()
        return cueCompletionIds().filter { it.startsWith(prefix) }
    }
    return emptyList()
}

internal fun announceCompletions(args: List<String>, names: List<String>, worlds: List<String>): List<String> {
    if (args.size <= 1) {
        val prefix = args.firstOrNull().orEmpty().lowercase()
        return cueCompletionIds().filter { it.startsWith(prefix) }
    }
    if (args.size == 2 && !args[1].contains('=')) {
        val prefix = args[1].lowercase()
        val targets = listOf("@a", "@s") + worlds.map { "world:$it" } + names
        return targets.distinct().filter { it.lowercase().startsWith(prefix) }
    }
    return emptyList()
}

internal fun needsAdmin(plan: CommandPlan): Boolean = plan is CommandPlan.Reload || plan is CommandPlan.Preview

internal fun enabledStatus(settings: AnnouncerSettings): String =
    "ArenaAnnouncer ${statusSuffix(settings)}"

internal fun reloadedMessage(settings: AnnouncerSettings): Component =
    Component.text("ArenaAnnouncer reloaded: ${statusSuffix(settings)}")

internal fun usageMessage(label: String): Component =
    Component.text("/$label mute  |  /$label pack <name>  |  /$label test <cue>  |  /$label reload")

internal fun announceUsageMessage(): Component =
    Component.text("/announce <cue> [player|@a|@s|world:<world>] [key=value...]")

internal fun unknownCueMessage(name: String): Component =
    Component.text(
        "Unknown cue '$name'. Try first_blood, double_kill, monster_kill, godlike, hit, match_start, flag_capture.",
    )

internal fun previewMessage(cue: Cue, lethal: Boolean): Component {
    val name = if (cue == Cue.HIT && lethal) "hit_lethal" else cue.id
    return Component.text("Playing $name.")
}

internal fun playersOnlyMessage(action: String): Component =
    Component.text("Only a player can $action.")

internal fun noPermissionMessage(): Component =
    Component.text("You don't have permission to do that.")

internal fun mutedMessage(muted: Boolean): Component =
    Component.text(if (muted) "Announcer muted." else "Announcer unmuted.")

internal fun packSelectedMessage(pack: String, deliveryOn: Boolean): Component {
    val extra = if (deliveryOn || pack == VANILLA_PACK) {
        ""
    } else {
        " Custom clips play when the announcer pack is on your client."
    }
    return Component.text("Sound pack set to $pack.$extra")
}

internal fun unknownPackMessage(name: String, known: List<String>): Component =
    Component.text("Unknown pack '$name'. Packs: ${known.joinToString(", ")}.")

internal fun announcedMessage(cue: Cue, who: String): Component =
    Component.text("Announced ${cue.id} to $who.")

internal fun consoleTargetMessage(): Component =
    Component.text("From the console, name a player, @a, or world:<world>.")

private fun statusSuffix(settings: AnnouncerSettings): String =
    "enabled=${settings.enabled} default-pack=${settings.defaultPack} " +
        "announce-bot-kills=${settings.announceBotKills}"

private fun cueCompletionIds(): List<String> = Cue.entries.map { it.id } + "hit_lethal"

private fun parseTarget(raw: String): AnnounceTarget {
    val text = raw.trim()
    return when {
        text.equals("@a", ignoreCase = true) || text == "*" -> AnnounceTarget.Everyone
        text.equals("@s", ignoreCase = true) -> AnnounceTarget.Self
        text.startsWith("world:") -> {
            val world = text.substringAfter("world:").trim()
            if (world.isEmpty()) AnnounceTarget.Self else AnnounceTarget.World(world)
        }
        else -> AnnounceTarget.Player(text)
    }
}

private fun parseTokens(args: List<String>): Map<String, String> {
    val tokens = linkedMapOf<String, String>()
    for (arg in args) {
        val split = arg.indexOf('=')
        if (split <= 0) continue
        val key = arg.substring(0, split).trim()
        if (key.isEmpty()) continue
        tokens[key] = arg.substring(split + 1)
    }
    return tokens
}
