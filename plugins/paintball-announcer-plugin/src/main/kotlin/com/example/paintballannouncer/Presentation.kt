package com.example.paintballannouncer

import net.kyori.adventure.text.Component
import net.kyori.adventure.text.format.NamedTextColor
import net.kyori.adventure.text.format.TextDecoration

internal data class ResolvedSound(
    val key: String,
    val pack: SoundPack,
    val volume: Float,
    val pitch: Float,
)

internal data class Presentation(
    val soundOnly: Boolean,
    val title: String,
    val subtitle: String,
    val titleColor: String,
    val subtitleColor: String,
    val subtitleBold: Boolean,
    val soundKey: String,
    val soundPack: SoundPack,
    val volume: Float,
    val pitch: Float,
    val fadeInTicks: Int,
    val stayTicks: Int,
    val fadeOutTicks: Int,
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

internal fun resolveSound(settings: AnnouncerSettings, cue: Cue, lethal: Boolean): ResolvedSound {
    val spec = settings.cue(cue)
    val requested = when (spec.pack) {
        PackChoice.VANILLA -> SoundPack.VANILLA
        PackChoice.CUSTOM -> SoundPack.CUSTOM
        PackChoice.INHERIT -> settings.soundPack
    }
    val custom = spec.customSound.trim()
    val pack = if (requested == SoundPack.CUSTOM && custom.isNotEmpty()) SoundPack.CUSTOM else SoundPack.VANILLA
    val key = if (pack == SoundPack.CUSTOM) custom else spec.vanillaSound
    val pitch = if (cue == Cue.HIT && lethal) spec.lethalPitch else spec.pitch
    return ResolvedSound(key = key, pack = pack, volume = spec.volume, pitch = pitch)
}

internal fun present(
    settings: AnnouncerSettings,
    cue: Cue,
    also: List<Cue>,
    tokens: Map<String, String>,
    lethal: Boolean,
): Presentation? {
    if (!settings.enabled) return null
    val spec = settings.cue(cue)
    if (!spec.enabled) return null
    val sound = resolveSound(settings, cue, lethal)
    val extras = also.filter { settings.cue(it).enabled }
    val subtitle = if (extras.isEmpty()) {
        Subtitle(applyTokens(spec.subtitle, tokens), "gray", bold = false)
    } else {
        val line = extras.joinToString("  ") { applyTokens(settings.cue(it).title, tokens) }
        val name = tokens["killer"].orEmpty().ifBlank { tokens["actor"].orEmpty() }
        val text = if (name.isBlank()) line else "$line ($name)"
        Subtitle(text, settings.cue(extras.first()).color, bold = true)
    }
    return Presentation(
        soundOnly = cue == Cue.HIT,
        title = applyTokens(spec.title, tokens),
        subtitle = subtitle.text,
        titleColor = spec.color,
        subtitleColor = subtitle.color,
        subtitleBold = subtitle.bold,
        soundKey = sound.key,
        soundPack = sound.pack,
        volume = sound.volume,
        pitch = sound.pitch,
        fadeInTicks = settings.fadeInTicks,
        stayTicks = settings.stayTicks,
        fadeOutTicks = settings.fadeOutTicks,
    )
}

internal fun preview(settings: AnnouncerSettings, cue: Cue, lethal: Boolean): Presentation? =
    present(settings.withCueEnabled(cue), cue, emptyList(), PREVIEW_TOKENS, lethal)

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

private data class Subtitle(val text: String, val color: String, val bold: Boolean)
