package com.example.paintballannouncer

import net.kyori.adventure.title.Title
import org.bukkit.Sound
import org.bukkit.entity.Player
import java.time.Duration

/**
 * Resolves a built-in sound by its Bukkit field name, such as
 * `ENTITY_ARROW_HIT_PLAYER`. [Sound.valueOf] is deprecated. An unknown name
 * returns null, and playback then uses the raw key.
 */
internal fun vanillaSound(name: String): Sound? {
    val trimmed = name.trim()
    if (trimmed.isEmpty()) return null
    return try {
        val field = Sound::class.java.getField(trimmed)
        field.get(null) as? Sound
    } catch (_: ReflectiveOperationException) {
        null
    } catch (_: LinkageError) {
        null
    }
}

internal fun worldNameOf(player: Any?): String? {
    val online = player as? Player ?: return null
    return online.world.name
}

internal fun playResolved(player: Player, presentation: Presentation) {
    val location = player.location
    when (presentation.soundPack) {
        SoundPack.CUSTOM ->
            player.playSound(location, presentation.soundKey, presentation.volume, presentation.pitch)
        SoundPack.VANILLA -> {
            val sound = vanillaSound(presentation.soundKey)
            if (sound != null) {
                player.playSound(location, sound, presentation.volume, presentation.pitch)
            } else {
                player.playSound(location, presentation.soundKey, presentation.volume, presentation.pitch)
            }
        }
    }
    if (presentation.soundOnly || presentation.title.isBlank()) return
    val times = Title.Times.times(
        Duration.ofMillis(presentation.fadeInTicks.coerceAtLeast(0) * MILLIS_PER_TICK),
        Duration.ofMillis(presentation.stayTicks.coerceAtLeast(0) * MILLIS_PER_TICK),
        Duration.ofMillis(presentation.fadeOutTicks.coerceAtLeast(0) * MILLIS_PER_TICK),
    )
    player.showTitle(
        Title.title(
            titleComponent(presentation.title, presentation.titleColor),
            subtitleComponent(presentation.subtitle, presentation.subtitleColor, presentation.subtitleBold),
            times,
        ),
    )
}

private const val MILLIS_PER_TICK: Long = 50L
