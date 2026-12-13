package com.example.paintballannouncer

import net.kyori.adventure.text.Component

internal sealed interface CommandPlan {
    data object Reload : CommandPlan
    data object Usage : CommandPlan
    data class Preview(val cue: Cue, val lethal: Boolean) : CommandPlan
    data class Unknown(val name: String) : CommandPlan
}

internal data class CueToken(val cue: Cue, val lethal: Boolean)

internal fun commandPlan(args: List<String>): CommandPlan {
    if (args.size == 1 && args[0].equals("reload", ignoreCase = true)) return CommandPlan.Reload
    if (args.size == 2 && args[0].equals("test", ignoreCase = true)) {
        val token = parseCueToken(args[1]) ?: return CommandPlan.Unknown(args[1])
        return CommandPlan.Preview(token.cue, token.lethal)
    }
    return CommandPlan.Usage
}

internal fun parseCueToken(raw: String): CueToken? {
    val key = raw.trim().lowercase().replace('-', '_').replace(' ', '_')
    return when (key) {
        "hit_lethal", "lethal_hit", "lethal" -> CueToken(Cue.HIT, lethal = true)
        "flag_captured" -> CueToken(Cue.FLAG_CAPTURE, lethal = false)
        else -> Cue.byId(key)?.let { CueToken(it, lethal = false) }
    }
}

internal fun completions(args: List<String>): List<String> {
    if (args.size <= 1) {
        val prefix = args.firstOrNull().orEmpty().lowercase()
        return listOf("reload", "test").filter { it.startsWith(prefix) }
    }
    if (args.size == 2 && args[0].equals("test", ignoreCase = true)) {
        val prefix = args[1].lowercase()
        return (Cue.entries.map { it.id } + "hit_lethal").filter { it.startsWith(prefix) }
    }
    return emptyList()
}

internal fun enabledStatus(settings: AnnouncerSettings): String =
    "PaintballAnnouncer ${statusSuffix(settings)}"

internal fun reloadedMessage(settings: AnnouncerSettings): Component =
    Component.text("PaintballAnnouncer reloaded: ${statusSuffix(settings)}")

internal fun usageMessage(label: String): Component =
    Component.text("/$label reload  |  /$label test <cue>  (plugins/PaintballAnnouncer/config.yml)")

internal fun unknownCueMessage(name: String): Component =
    Component.text(
        "Unknown cue '$name'. Try first_blood, double_kill, monster_kill, godlike, hit, match_start, flag_capture.",
    )

internal fun previewMessage(cue: Cue, lethal: Boolean): Component {
    val name = if (cue == Cue.HIT && lethal) "hit_lethal" else cue.id
    return Component.text("Playing $name.")
}

internal fun playersOnlyMessage(): Component =
    Component.text("Only a player can preview a cue.")

private fun statusSuffix(settings: AnnouncerSettings): String {
    val pack = when (settings.soundPack) {
        SoundPack.VANILLA -> "vanilla"
        SoundPack.CUSTOM -> "custom"
    }
    return "enabled=${settings.enabled} sound-pack=$pack announce-bot-kills=${settings.announceBotKills}"
}

internal data class HookResult(
    val pluginPresent: Boolean,
    val registered: List<String>,
    val missing: List<String>,
)

internal fun hookMessage(result: HookResult): String = when {
    !result.pluginPresent ->
        "PaintballAnnouncer is dormant: RPEPaintball is not installed. " +
            "Callouts stay off until that plugin is present. /pbannouncer test still previews a cue."
    result.registered.isEmpty() ->
        "PaintballAnnouncer is dormant: RPEPaintball is installed, but " +
            "ai.resourcepack.addons.paintball.api.event is missing. Update RPEPaintball to a build " +
            "with the game event hooks. /pbannouncer test still previews a cue."
    result.missing.isEmpty() ->
        "PaintballAnnouncer is listening for ${result.registered.joinToString(", ")}."
    else ->
        "PaintballAnnouncer is listening for ${result.registered.joinToString(", ")}. " +
            "Not found: ${result.missing.joinToString(", ")}."
}
