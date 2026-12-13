package com.example.arenaannouncer

import org.bukkit.configuration.Configuration

internal const val VANILLA_PACK: String = "vanilla"

internal val BUILTIN_PACKS: List<String> = listOf("source", "ut", "quake")

/** Which pack a cue uses. [Inherit] follows the player's pack, then `default-pack`. */
internal sealed interface PackChoice {
    data object Inherit : PackChoice
    data object Vanilla : PackChoice
    data class Named(val name: String) : PackChoice
}

internal enum class VanillaPvPMode {
    DISABLED,
    ALLOWLIST,
}

internal data class VanillaPvPSettings(
    val mode: VanillaPvPMode,
    val worlds: Set<String>,
) {
    fun allows(world: String): Boolean = mode == VanillaPvPMode.ALLOWLIST && world in worlds
}

internal data class ResourcePackSettings(
    val enabled: Boolean,
    val url: String,
    val sha1: String,
    val required: Boolean,
    val prompt: String,
    val fileName: String,
    val embeddedEnabled: Boolean,
    val embeddedBind: String,
    val embeddedPort: Int,
    val embeddedPublicUrl: String,
    val bedrockEnabled: Boolean,
    val bedrockFileName: String,
)

internal data class CueSpec(
    val enabled: Boolean,
    val title: String,
    val subtitle: String,
    val actionbar: String,
    val vanillaSound: String,
    val pack: PackChoice,
    val volume: Float,
    val pitch: Float,
    val lethalPitch: Float,
    val color: String,
    val queued: Boolean,
    val priority: Int,
)

internal data class AnnouncerSettings(
    val enabled: Boolean,
    val defaultPack: String,
    val announceBotKills: Boolean,
    val fadeInTicks: Int,
    val stayTicks: Int,
    val fadeOutTicks: Int,
    val multiKillWindowMs: Long,
    val cues: Map<Cue, CueSpec>,
    val packs: Map<String, Map<Cue, String>>,
    val vanillaPvp: VanillaPvPSettings,
    val paintballEnabled: Boolean,
    val garroteEnabled: Boolean,
    val resourcePack: ResourcePackSettings,
) {
    fun cue(cue: Cue): CueSpec = cues[cue] ?: defaultSpec(cue)

    fun withCue(cue: Cue, spec: CueSpec): AnnouncerSettings = copy(cues = cues + (cue to spec))

    /** Preview ignores a disabled master switch and a disabled cue. */
    fun withCueEnabled(cue: Cue): AnnouncerSettings =
        copy(enabled = true).withCue(cue, this.cue(cue).copy(enabled = true))

    fun packNames(): List<String> = listOf(VANILLA_PACK) + packs.keys.sorted()

    companion object {
        const val DEFAULT_FADE_IN_TICKS: Int = 5
        const val DEFAULT_STAY_TICKS: Int = 30
        const val DEFAULT_FADE_OUT_TICKS: Int = 8
        const val DEFAULT_MULTI_KILL_WINDOW_MS: Long = 4_000
        const val DEFAULT_EMBEDDED_PORT: Int = 8163

        val defaults: AnnouncerSettings = AnnouncerSettings(
            enabled = true,
            defaultPack = VANILLA_PACK,
            announceBotKills = false,
            fadeInTicks = DEFAULT_FADE_IN_TICKS,
            stayTicks = DEFAULT_STAY_TICKS,
            fadeOutTicks = DEFAULT_FADE_OUT_TICKS,
            multiKillWindowMs = DEFAULT_MULTI_KILL_WINDOW_MS,
            cues = Cue.entries.associateWith { defaultSpec(it) },
            packs = builtinPackSounds(),
            vanillaPvp = VanillaPvPSettings(VanillaPvPMode.DISABLED, emptySet()),
            paintballEnabled = true,
            garroteEnabled = true,
            resourcePack = defaultResourcePack(),
        )

        fun from(config: Configuration): AnnouncerSettings = AnnouncerSettings(
            enabled = config.getBoolean("enabled", true),
            defaultPack = normalizePack(config.getString("default-pack"), readPackNames(config)),
            announceBotKills = config.getBoolean("announce-bot-kills", false),
            fadeInTicks = clampTicks(config.getInt("titles.fade-in-ticks", DEFAULT_FADE_IN_TICKS)),
            stayTicks = clampTicks(config.getInt("titles.stay-ticks", DEFAULT_STAY_TICKS)),
            fadeOutTicks = clampTicks(config.getInt("titles.fade-out-ticks", DEFAULT_FADE_OUT_TICKS)),
            multiKillWindowMs = clampWindow(config.getLong("multi-kill-window-ms", DEFAULT_MULTI_KILL_WINDOW_MS)),
            cues = Cue.entries.associateWith { cue -> readCue(config, cue) },
            packs = readPacks(config),
            vanillaPvp = readVanilla(config),
            paintballEnabled = config.getBoolean("adapters.paintball.enabled", true),
            garroteEnabled = config.getBoolean("adapters.garrote.enabled", true),
            resourcePack = readResourcePack(config),
        )
    }
}

internal fun builtinPackSounds(): Map<String, Map<Cue, String>> =
    BUILTIN_PACKS.associateWith { pack -> derivedPackSounds(pack) }

internal fun derivedPackSounds(pack: String): Map<Cue, String> =
    Cue.entries.associateWith { cue -> "announcer:$pack.${cue.id}" }

internal fun defaultSpec(cue: Cue): CueSpec = when (cue) {
    Cue.HIT -> spec(
        title = "",
        subtitle = "",
        actionbar = "✕",
        sound = "ENTITY_ARROW_HIT_PLAYER",
        volume = 0.5f,
        pitch = 1.5f,
        lethalPitch = 2.0f,
        color = "white",
        queued = false,
        priority = cue.defaultPriority(),
    )
    Cue.FIRST_BLOOD -> voice(
        cue,
        title = "FIRST BLOOD!",
        subtitle = "{killer}",
        sound = "ENTITY_PLAYER_LEVELUP",
        pitch = 0.75f,
        color = "red",
    )
    Cue.DOUBLE_KILL -> voice(
        cue,
        title = "DOUBLE KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.TRIPLE_KILL -> voice(
        cue,
        title = "TRIPLE KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        pitch = 1.25f,
        color = "yellow",
    )
    Cue.MULTI_KILL -> voice(
        cue,
        title = "MULTI KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        pitch = 1.5f,
        color = "green",
    )
    Cue.ULTRA_KILL -> voice(
        cue,
        title = "ULTRA KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        pitch = 1.75f,
        color = "aqua",
    )
    Cue.MONSTER_KILL -> voice(
        cue,
        title = "MONSTER KILL!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BELL",
        pitch = 2.0f,
        color = "light_purple",
    )
    Cue.KILLING_SPREE -> voice(
        cue,
        title = "KILLING SPREE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.RAMPAGE -> voice(
        cue,
        title = "RAMPAGE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 1.25f,
        color = "gold",
    )
    Cue.DOMINATING -> voice(
        cue,
        title = "DOMINATING!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 1.5f,
        color = "red",
    )
    Cue.UNSTOPPABLE -> voice(
        cue,
        title = "UNSTOPPABLE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 1.75f,
        color = "dark_red",
    )
    Cue.GODLIKE -> voice(
        cue,
        title = "GODLIKE!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 2.0f,
        color = "light_purple",
    )
    Cue.SHUTDOWN -> voice(
        cue,
        title = "SHUTDOWN!",
        subtitle = "{killer}",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        pitch = 0.5f,
        color = "dark_red",
    )
    Cue.MATCH_START -> voice(
        cue,
        title = "GO! GO! GO!",
        subtitle = "FIGHT!",
        sound = "BLOCK_BELL_USE",
        pitch = 1.25f,
        color = "green",
    )
    Cue.MATCH_VICTORY -> voice(
        cue,
        title = "{team} WINS!",
        subtitle = "VICTORY!",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        pitch = 1.0f,
        color = "gold",
    )
    Cue.MATCH_CHAMPION -> voice(
        cue,
        title = "{champion} WINS!",
        subtitle = "CHAMPION!",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        pitch = 1.25f,
        color = "gold",
    )
    Cue.MATCH_DRAW -> voice(
        cue,
        title = "DRAW!",
        subtitle = "Even match!",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        pitch = 0.75f,
        color = "yellow",
    )
    Cue.FLAG_TAKEN -> voice(
        cue,
        title = "FLAG TAKEN!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_BIT",
        pitch = 1.5f,
        color = "aqua",
    )
    Cue.FLAG_DROPPED -> voice(
        cue,
        title = "FLAG DROPPED!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_BASS",
        pitch = 0.75f,
        color = "gray",
    )
    Cue.FLAG_RETURNED -> voice(
        cue,
        title = "FLAG RETURNED!",
        subtitle = "{actor}",
        sound = "BLOCK_NOTE_BLOCK_CHIME",
        pitch = 1.25f,
        color = "green",
    )
    Cue.FLAG_CAPTURE -> voice(
        cue,
        title = "FLAG CAPTURED!",
        subtitle = "{actor}",
        sound = "UI_TOAST_CHALLENGE_COMPLETE",
        pitch = 1.5f,
        color = "gold",
    )
}

internal fun canonicalPack(raw: String, settings: AnnouncerSettings): String? {
    val key = raw.trim().lowercase()
    return settings.packNames().firstOrNull { it == key }
}

internal fun effectivePack(choice: PackChoice, playerPack: String, known: Set<String>): String = when (choice) {
    PackChoice.Inherit -> knownPack(playerPack, known)
    PackChoice.Vanilla -> VANILLA_PACK
    is PackChoice.Named -> knownPack(choice.name, known)
}

internal fun parsePackChoice(raw: String?): PackChoice {
    val name = raw?.trim()?.lowercase().orEmpty()
    return when (name) {
        "", "inherit" -> PackChoice.Inherit
        "vanilla" -> PackChoice.Vanilla
        else -> PackChoice.Named(name)
    }
}

internal fun clampTicks(value: Int): Int = value.coerceIn(0, 200)

internal fun clampVolume(value: Double, fallback: Float): Float = clampFloat(value, fallback, 0.0f, 4.0f)

internal fun clampPitch(value: Double, fallback: Float): Float = clampFloat(value, fallback, 0.5f, 2.0f)

private fun readCue(config: Configuration, cue: Cue): CueSpec {
    val base = defaultSpec(cue)
    val root = "cues.${cue.id}"
    return base.copy(
        enabled = config.getBoolean("$root.enabled", base.enabled),
        title = config.getString("$root.title", base.title) ?: base.title,
        subtitle = config.getString("$root.subtitle", base.subtitle) ?: base.subtitle,
        actionbar = config.getString("$root.actionbar", base.actionbar) ?: base.actionbar,
        vanillaSound = config.getString("$root.sound", base.vanillaSound) ?: base.vanillaSound,
        pack = parsePackChoice(config.getString("$root.pack")),
        volume = clampVolume(config.getDouble("$root.volume", base.volume.toDouble()), base.volume),
        pitch = clampPitch(config.getDouble("$root.pitch", base.pitch.toDouble()), base.pitch),
        lethalPitch = clampPitch(
            config.getDouble("$root.lethal-pitch", base.lethalPitch.toDouble()),
            base.lethalPitch,
        ),
        color = config.getString("$root.color", base.color) ?: base.color,
        queued = config.getBoolean("$root.queued", base.queued),
        priority = clampPriority(config.getInt("$root.priority", base.priority)),
    )
}

private fun readPacks(config: Configuration): Map<String, Map<Cue, String>> {
    val section = config.getConfigurationSection("packs")
    val names = (BUILTIN_PACKS + (section?.getKeys(false)?.map { it.lowercase() } ?: emptyList()))
        .filter { it != VANILLA_PACK }
        .distinct()
    return names.associateWith { name ->
        val overrides = section?.getConfigurationSection(name)
        Cue.entries.associateWith { cue ->
            val raw = overrides?.getString(cue.id)?.trim().orEmpty()
            if (raw.isEmpty()) "announcer:$name.${cue.id}" else raw
        }
    }
}

private fun readPackNames(config: Configuration): Set<String> {
    val section = config.getConfigurationSection("packs")
    val extra = section?.getKeys(false)?.map { it.lowercase() } ?: emptyList()
    return (BUILTIN_PACKS + extra).filter { it != VANILLA_PACK }.toSet()
}

private fun readVanilla(config: Configuration): VanillaPvPSettings {
    val mode = when (config.getString("adapters.vanilla-pvp.mode")?.trim()?.lowercase()) {
        "allowlist", "allow", "worlds" -> VanillaPvPMode.ALLOWLIST
        else -> VanillaPvPMode.DISABLED
    }
    val worlds = config.getStringList("adapters.vanilla-pvp.worlds")
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .toSet()
    return VanillaPvPSettings(mode, worlds)
}

private fun readResourcePack(config: Configuration): ResourcePackSettings {
    val base = defaultResourcePack()
    return base.copy(
        enabled = config.getBoolean("resource-pack.enabled", base.enabled),
        url = config.getString("resource-pack.url", base.url)?.trim() ?: base.url,
        sha1 = config.getString("resource-pack.sha1", base.sha1)?.trim()?.lowercase() ?: base.sha1,
        required = config.getBoolean("resource-pack.required", base.required),
        prompt = config.getString("resource-pack.prompt", base.prompt) ?: base.prompt,
        fileName = config.getString("resource-pack.file", base.fileName)?.trim().orEmpty().ifEmpty { base.fileName },
        embeddedEnabled = config.getBoolean("resource-pack.embedded.enabled", base.embeddedEnabled),
        embeddedBind = config.getString("resource-pack.embedded.bind", base.embeddedBind)?.trim()
            ?.ifEmpty { base.embeddedBind } ?: base.embeddedBind,
        embeddedPort = clampPort(config.getInt("resource-pack.embedded.port", base.embeddedPort)),
        embeddedPublicUrl = config.getString("resource-pack.embedded.public-url", base.embeddedPublicUrl)?.trim()
            ?: base.embeddedPublicUrl,
        bedrockEnabled = config.getBoolean("resource-pack.bedrock.enabled", base.bedrockEnabled),
        bedrockFileName = config.getString("resource-pack.bedrock.file", base.bedrockFileName)?.trim().orEmpty()
            .ifEmpty { base.bedrockFileName },
    )
}

private fun defaultResourcePack(): ResourcePackSettings = ResourcePackSettings(
    enabled = false,
    url = "",
    sha1 = "",
    required = false,
    prompt = "Arena announcer sounds",
    fileName = "announcer-java.zip",
    embeddedEnabled = false,
    embeddedBind = "127.0.0.1",
    embeddedPort = AnnouncerSettings.DEFAULT_EMBEDDED_PORT,
    embeddedPublicUrl = "",
    bedrockEnabled = true,
    bedrockFileName = "announcer-bedrock.mcpack",
)

private fun voice(
    cue: Cue,
    title: String,
    subtitle: String,
    sound: String,
    pitch: Float,
    color: String,
): CueSpec = spec(
    title = title,
    subtitle = subtitle,
    actionbar = "",
    sound = sound,
    volume = 1.0f,
    pitch = pitch,
    lethalPitch = pitch,
    color = color,
    queued = true,
    priority = cue.defaultPriority(),
)

private fun spec(
    title: String,
    subtitle: String,
    actionbar: String,
    sound: String,
    volume: Float,
    pitch: Float,
    lethalPitch: Float,
    color: String,
    queued: Boolean,
    priority: Int,
): CueSpec = CueSpec(
    enabled = true,
    title = title,
    subtitle = subtitle,
    actionbar = actionbar,
    vanillaSound = sound,
    pack = PackChoice.Inherit,
    volume = volume,
    pitch = pitch,
    lethalPitch = lethalPitch,
    color = color,
    queued = queued,
    priority = priority,
)

private fun normalizePack(raw: String?, known: Set<String>): String = knownPack(raw, known)

private fun knownPack(raw: String?, known: Set<String>): String {
    val name = raw?.trim()?.lowercase().orEmpty()
    if (name == VANILLA_PACK) return VANILLA_PACK
    if (name in known) return name
    return VANILLA_PACK
}

private fun clampWindow(value: Long): Long = value.coerceIn(0L, 60_000L)

private fun clampPriority(value: Int): Int = value.coerceIn(0, 1_000)

private fun clampPort(value: Int): Int = if (value in 1..65535) value else AnnouncerSettings.DEFAULT_EMBEDDED_PORT

private fun clampFloat(value: Double, fallback: Float, min: Float, max: Float): Float {
    if (!value.isFinite()) return fallback
    return value.toFloat().coerceIn(min, max)
}
