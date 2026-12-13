package com.example.arenaannouncer

import net.kyori.adventure.text.Component
import net.kyori.adventure.text.format.NamedTextColor
import net.kyori.adventure.text.format.TextDecoration

internal data class ResolvedSound(
    val key: String,
    val vanilla: Boolean,
    val volume: Float,
    val pitch: Float,
)

internal data class Presentation(
    val soundOnly: Boolean,
    val title: String,
    val subtitle: String,
    val actionbar: String,
    val titleColor: String,
    val subtitleColor: String,
    val actionbarColor: String,
    val subtitleBold: Boolean,
    val soundKey: String,
    val vanillaSound: Boolean,
    val volume: Float,
    val pitch: Float,
    val fadeInTicks: Int,
    val stayTicks: Int,
    val fadeOutTicks: Int,
    val priority: Int,
    val holdMillis: Long,
)

internal val PREVIEW_TOKENS: Map<String, String> = mapOf(
    "killer" to "Alex",
    "victim" to "Sam",
    "actor" to "Alex",
    "team" to "Red",
    "champion" to "Alex",
    "flag" to "Blue",
    "weapon" to "marker",
    "mode" to "ctf",
)

internal fun resolveSound(
    settings: AnnouncerSettings,
    cue: Cue,
    lethal: Boolean,
    playerPack: String = settings.defaultPack,
): ResolvedSound {
    val spec = settings.cue(cue)
    val pack = effectivePack(spec.pack, playerPack, settings.packs.keys)
    val pitch = if (cue == Cue.HIT && lethal) spec.lethalPitch else spec.pitch
    val custom = settings.packs[pack]?.get(cue)?.trim().orEmpty()
    if (pack == VANILLA_PACK || custom.isEmpty()) {
        return ResolvedSound(key = spec.vanillaSound, vanilla = true, volume = spec.volume, pitch = pitch)
    }
    return ResolvedSound(key = custom, vanilla = false, volume = spec.volume, pitch = pitch)
}

internal fun present(
    settings: AnnouncerSettings,
    cue: Cue,
    also: List<Cue>,
    tokens: Map<String, String>,
    lethal: Boolean,
    playerPack: String = settings.defaultPack,
): Presentation? {
    if (!settings.enabled) return null
    val spec = settings.cue(cue)
    if (!spec.enabled) return null
    val sound = resolveSound(settings, cue, lethal, playerPack)
    val extras = also.filter { settings.cue(it).enabled }
    val subtitle = if (extras.isEmpty()) {
        Subtitle(applyTokens(spec.subtitle, tokens), "gray", bold = false)
    } else {
        val line = extras.joinToString("  ") { applyTokens(settings.cue(it).title, tokens) }
        val name = tokens["killer"].orEmpty().ifBlank { tokens["actor"].orEmpty() }
        val text = if (name.isBlank()) line else "$line ($name)"
        Subtitle(text, settings.cue(extras.first()).color, bold = true)
    }
    val holdTicks = (settings.fadeInTicks + settings.stayTicks + settings.fadeOutTicks).coerceAtLeast(1)
    return Presentation(
        soundOnly = cue == Cue.HIT,
        title = applyTokens(spec.title, tokens),
        subtitle = subtitle.text,
        actionbar = applyTokens(spec.actionbar, tokens),
        titleColor = spec.color,
        subtitleColor = subtitle.color,
        actionbarColor = spec.color,
        subtitleBold = subtitle.bold,
        soundKey = sound.key,
        vanillaSound = sound.vanilla,
        volume = sound.volume,
        pitch = sound.pitch,
        fadeInTicks = settings.fadeInTicks,
        stayTicks = settings.stayTicks,
        fadeOutTicks = settings.fadeOutTicks,
        priority = spec.priority,
        holdMillis = holdTicks * MILLIS_PER_TICK,
    )
}

internal fun preview(
    settings: AnnouncerSettings,
    cue: Cue,
    lethal: Boolean,
    playerPack: String = settings.defaultPack,
): Presentation? =
    present(settings.withCueEnabled(cue), cue, emptyList(), PREVIEW_TOKENS, lethal, playerPack)

internal fun applyTokens(template: String, tokens: Map<String, String>): String {
    var result = template
    for ((key, value) in tokens) {
        result = result.replace("{$key}", value)
    }
    return result
}

internal fun displayName(name: String?, fallback: String): String =
    name?.takeIf { it.isNotBlank() } ?: fallback

internal fun titleComponent(text: String, colorName: String): Component =
    Component.text(text)
        .color(namedColor(colorName))
        .decorate(TextDecoration.BOLD)
        .decoration(TextDecoration.ITALIC, false)

internal fun subtitleComponent(text: String, colorName: String, bold: Boolean): Component {
    if (text.isBlank()) return Component.empty()
    val colored = Component.text(text)
        .color(namedColor(colorName))
        .decoration(TextDecoration.ITALIC, false)
    return if (bold) colored.decorate(TextDecoration.BOLD) else colored
}

internal fun actionbarComponent(text: String, colorName: String): Component =
    Component.text(text)
        .color(namedColor(colorName))
        .decoration(TextDecoration.ITALIC, false)

internal fun namedColor(name: String): NamedTextColor = when (name.trim().lowercase()) {
    "black" -> NamedTextColor.BLACK
    "dark_blue" -> NamedTextColor.DARK_BLUE
    "dark_green" -> NamedTextColor.DARK_GREEN
    "dark_aqua" -> NamedTextColor.DARK_AQUA
    "dark_red" -> NamedTextColor.DARK_RED
    "dark_purple" -> NamedTextColor.DARK_PURPLE
    "gold" -> NamedTextColor.GOLD
    "gray", "grey" -> NamedTextColor.GRAY
    "dark_gray", "dark_grey" -> NamedTextColor.DARK_GRAY
    "blue" -> NamedTextColor.BLUE
    "green" -> NamedTextColor.GREEN
    "aqua" -> NamedTextColor.AQUA
    "red" -> NamedTextColor.RED
    "light_purple" -> NamedTextColor.LIGHT_PURPLE
    "yellow" -> NamedTextColor.YELLOW
    "white" -> NamedTextColor.WHITE
    else -> NamedTextColor.WHITE
}

private const val MILLIS_PER_TICK: Long = 50L

private data class Subtitle(val text: String, val color: String, val bold: Boolean)
