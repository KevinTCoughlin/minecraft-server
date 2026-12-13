package com.example.paintballannouncer

import org.bukkit.configuration.Configuration

/** Which clip a cue plays. [INHERIT] follows [AnnouncerSettings.soundPack]. */
internal enum class PackChoice {
    INHERIT,
    VANILLA,
    CUSTOM,
}

/** Vanilla Minecraft sounds, or namespaced keys from a resource pack. */
internal enum class SoundPack {
    VANILLA,
    CUSTOM,
}

internal data class CueSpec(
    val enabled: Boolean,
    val title: String,
    val subtitle: String,
    val vanillaSound: String,
    val customSound: String,
    val pack: PackChoice,
    val volume: Float,
    val pitch: Float,
    val lethalPitch: Float,
    val color: String,
)

internal data class AnnouncerSettings(
    val enabled: Boolean,
    val soundPack: SoundPack,
    val announceBotKills: Boolean,
    val fadeInTicks: Int,
    val stayTicks: Int,
    val fadeOutTicks: Int,
    val cues: Map<Cue, CueSpec>,
) {
    fun cue(cue: Cue): CueSpec = cues[cue] ?: defaultSpec(cue)

    fun withCue(cue: Cue, spec: CueSpec): AnnouncerSettings = copy(cues = cues + (cue to spec))

    /** Preview ignores a disabled master switch and a disabled cue. */
    fun withCueEnabled(cue: Cue): AnnouncerSettings =
        copy(enabled = true).withCue(cue, this.cue(cue).copy(enabled = true))

    companion object {
        const val DEFAULT_FADE_IN_TICKS: Int = 5
        const val DEFAULT_STAY_TICKS: Int = 30
        const val DEFAULT_FADE_OUT_TICKS: Int = 8

        val defaults: AnnouncerSettings = AnnouncerSettings(
            enabled = true,
            soundPack = SoundPack.VANILLA,
            announceBotKills = false,
            fadeInTicks = DEFAULT_FADE_IN_TICKS,
            stayTicks = DEFAULT_STAY_TICKS,
            fadeOutTicks = DEFAULT_FADE_OUT_TICKS,
            cues = Cue.entries.associateWith { defaultSpec(it) },
        )

        fun from(config: Configuration): AnnouncerSettings = AnnouncerSettings(
            enabled = config.getBoolean("enabled", true),
            soundPack = parseSoundPack(config.getString("sound-pack")),
            announceBotKills = config.getBoolean("announce-bot-kills", false),
            fadeInTicks = clampTicks(config.getInt("titles.fade-in-ticks", DEFAULT_FADE_IN_TICKS)),
            stayTicks = clampTicks(config.getInt("titles.stay-ticks", DEFAULT_STAY_TICKS)),
            fadeOutTicks = clampTicks(config.getInt("titles.fade-out-ticks", DEFAULT_FADE_OUT_TICKS)),
            cues = Cue.entries.associateWith { cue -> readCue(config, cue) },
        )

        private fun readCue(config: Configuration, cue: Cue): CueSpec {
            val base = defaultSpec(cue)
            val root = "cues.${cue.id}"
            return base.copy(
                enabled = config.getBoolean("$root.enabled", base.enabled),
                title = config.getString("$root.title", base.title) ?: base.title,
                subtitle = config.getString("$root.subtitle", base.subtitle) ?: base.subtitle,
                vanillaSound = config.getString("$root.sound", base.vanillaSound) ?: base.vanillaSound,
                customSound = config.getString("$root.custom-sound", base.customSound) ?: base.customSound,
                pack = parsePackChoice(config.getString("$root.pack")),
                volume = clampVolume(config.getDouble("$root.volume", base.volume.toDouble()), base.volume),
                pitch = clampPitch(config.getDouble("$root.pitch", base.pitch.toDouble()), base.pitch),
                lethalPitch = clampPitch(
                    config.getDouble("$root.lethal-pitch", base.lethalPitch.toDouble()),
                    base.lethalPitch,
                ),
                color = config.getString("$root.color", base.color) ?: base.color,
            )
        }
    }
}

internal fun defaultSpec(cue: Cue): CueSpec = when (cue) {
    Cue.HIT -> spec(
        title = "",
        subtitle = "",
        sound = "ENTITY_ARROW_HIT_PLAYER",
        custom = "announcer:quake.hit_beep",
        volume = 0.5f,
        pitch = 1.5f,
        lethalPitch = 2.0f,
        color = "white",
    )
    Cue.FIRST_BLOOD -> spec(
        title = "FIRST BLOOD!",
        subtitle = "{killer}",
        sound = "ENTITY_PLAYER_LEVELUP",
        custom = "announcer:ut.first_blood",
        pitch = 0.75f,
        color = "red",
    )
    Cue.DOUBLE_KILL -> spec(
        title = "DOUBLE KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        custom = "announcer:ut.double_kill",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.TRIPLE_KILL -> spec(
        title = "TRIPLE KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        custom = "announcer:ut.triple_kill",
        pitch = 1.25f,
        color = "yellow",
    )
    Cue.MULTI_KILL -> spec(
        title = "MULTI KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        custom = "announcer:ut.multi_kill",
        pitch = 1.5f,
        color = "green",
    )
    Cue.ULTRA_KILL -> spec(
        title = "ULTRA KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        custom = "announcer:ut.ultra_kill",
        pitch = 1.75f,
        color = "aqua",
    )
    Cue.MONSTER_KILL -> spec(
        title = "MONSTER KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        custom = "announcer:ut.monster_kill",
        pitch = 2.0f,
        color = "light_purple",
    )
    Cue.KILLING_SPREE -> spec(
        title = "KILLING SPREE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.killing_spree",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.RAMPAGE -> spec(
        title = "RAMPAGE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.rampage",
        pitch = 1.25f,
        color = "gold",
    )
    Cue.DOMINATING -> spec(
        title = "DOMINATING!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.dominating",
        pitch = 1.5f,
        color = "red",
    )
    Cue.UNSTOPPABLE -> spec(
        title = "UNSTOPPABLE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.unstoppable",
        pitch = 1.75f,
        color = "dark_red",
    )
    Cue.GODLIKE -> spec(
        title = "GODLIKE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.godlike",
        pitch = 2.0f,
        color = "light_purple",
    )
    Cue.SHUTDOWN -> spec(
        title = "SHUTDOWN!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        custom = "announcer:ut.shutdown",
        pitch = 0.5f,
        color = "dark_red",
    )
    Cue.MATCH_START -> spec(
        title = "GO! GO! GO!",
        subtitle = "FIGHT!",
        sound = "BLOCK_BELL_USE",
        custom = "announcer:source.round_start",
        pitch = 1.25f,
        color = "green",
    )
    Cue.MATCH_VICTORY -> spec(
        title = "{team} WINS!",
        subtitle = "VICTORY!",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        custom = "announcer:ut.victory",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.MATCH_CHAMPION -> spec(
        title = "{champion} WINS!",
        subtitle = "CHAMPION!",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        custom = "announcer:ut.champion",
        pitch = 1.25f,
        color = "gold",
    )
    Cue.MATCH_DRAW -> spec(
        title = "DRAW!",
        subtitle = "Even match!",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        custom = "announcer:ut.draw",
        pitch = 0.75f,
        color = "yellow",
    )
    Cue.FLAG_TAKEN -> spec(
        title = "FLAG TAKEN!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_BIT",
        custom = "announcer:ut.flag_taken",
        pitch = 1.5f,
        color = "aqua",
    )
    Cue.FLAG_DROPPED -> spec(
        title = "FLAG DROPPED!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        custom = "announcer:ut.flag_dropped",
        pitch = 0.75f,
        color = "gray",
    )
    Cue.FLAG_RETURNED -> spec(
        title = "FLAG RETURNED!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        custom = "announcer:ut.flag_returned",
        pitch = 1.25f,
        color = "green",
    )
    Cue.FLAG_CAPTURE -> spec(
        title = "FLAG CAPTURED!",
        subtitle = "{actor}",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        custom = "announcer:ut.flag_captured",
        pitch = 1.5f,
        color = "gold",
    )
}

internal fun parseSoundPack(raw: String?): SoundPack = when (raw?.trim()?.lowercase()) {
    "custom" -> SoundPack.CUSTOM
    else -> SoundPack.VANILLA
}

internal fun parsePackChoice(raw: String?): PackChoice = when (raw?.trim()?.lowercase()) {
    "vanilla" -> PackChoice.VANILLA
    "custom" -> PackChoice.CUSTOM
    else -> PackChoice.INHERIT
}

internal fun clampTicks(value: Int): Int = value.coerceIn(0, 200)

internal fun clampVolume(value: Double, fallback: Float): Float = clampFloat(value, fallback, 0.0f, 4.0f)

internal fun clampPitch(value: Double, fallback: Float): Float = clampFloat(value, fallback, 0.5f, 2.0f)

private fun spec(
    title: String,
    subtitle: String,
    sound: String,
    custom: String,
    pitch: Float,
    color: String,
    volume: Float = 1.0f,
    lethalPitch: Float = pitch,
): CueSpec = CueSpec(
    enabled = true,
    title = title,
    subtitle = subtitle,
    vanillaSound = sound,
    customSound = custom,
    pack = PackChoice.INHERIT,
    volume = volume,
    pitch = pitch,
    lethalPitch = lethalPitch,
    color = color,
)

private fun clampFloat(value: Double, fallback: Float, min: Float, max: Float): Float {
    if (!value.isFinite()) return fallback
    return value.toFloat().coerceIn(min, max)
}
