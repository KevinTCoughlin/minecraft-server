package com.example.arenaannouncer

import org.bukkit.command.CommandSender
import org.bukkit.entity.Player
import org.bukkit.plugin.ServicePriority
import org.bukkit.plugin.java.JavaPlugin
import java.io.File

/**
 * Arena callouts for any minigame. Vanilla sounds work with no resource pack.
 * Named packs (`source`, `ut`, `quake`, or a pack added in config) share one
 * Java archive and one Bedrock mcpack, so `/announcer pack` does not ask the
 * client to reconnect. RPE Paintball, Geyser, and Garrote are soft dependencies.
 */
class ArenaAnnouncerPlugin : JavaPlugin(), AnnouncerHost, AnnouncerAPI {
    override val plugin: org.bukkit.plugin.Plugin
        get() = this
    internal lateinit var engine: AnnouncerEngine
        private set

    internal var packOffer: PackOffer? = null
        private set

    private val preferences = PlayerPreferences()
    private val embedded = EmbeddedPackServer()
    private val vanilla = VanillaPvPAdapter(this)
    private val externalAdapters = mutableListOf<AnnouncerAdapter>()
    private lateinit var packs: PackListener
    private var preferencesFile: File = File("players.yml")
    private var bedrockSubscribed = false

    override fun onEnable() {
        saveDefaultConfig()
        preferencesFile = File(dataFolder, "players.yml")
        preferences.load(preferencesFile)
        engine = AnnouncerEngine(AnnouncerSettings.from(config), preferences)
        engine.streaks.multiKillWindowMs = engine.settings.multiKillWindowMs

        val executor = AnnouncerCommand(this)
        for (name in listOf("announcer", "announce")) {
            val command = getCommand(name)
            if (command == null) {
                logger.warning("ArenaAnnouncer could not register /$name.")
            } else {
                command.setExecutor(executor)
                command.tabCompleter = executor
            }
        }

        server.servicesManager.register(AnnouncerAPI::class.java, this, this, ServicePriority.Normal)
        AnnouncerAPI.lookup = { server.servicesManager.load(AnnouncerAPI::class.java) }

        packs = PackListener(this)
        server.pluginManager.registerEvents(packs, this)
        refreshPacks()
        logAdapters()
        vanilla.sync()
        logger.info(vanillaPvpStatus(engine.settings.vanillaPvp))

        server.scheduler.runTaskTimer(this, Runnable { deliver(engine.tick(System.currentTimeMillis())) }, 1L, 1L)

        logger.info("${pluginMeta.name} v${pluginMeta.version} has been enabled!")
        logger.info(enabledStatus(engine.settings))
    }

    override fun onDisable() {
        embedded.stop()
        vanilla.detach()
        externalAdapters.forEach { adapter ->
            try {
                adapter.detach()
            } catch (ex: Exception) {
                logger.warning("Announcer adapter ${adapter.id} did not detach (${ex.javaClass.simpleName}).")
            }
        }
        externalAdapters.clear()
        AnnouncerAPI.lookup = null
        server.servicesManager.unregisterAll(this)
        logger.info("${pluginMeta.name} has been disabled!")
    }

    override fun trigger(cue: String, context: AnnouncerContext) {
        dispatch(cue, context, sender = null)
    }

    override fun play(cue: String, context: AnnouncerContext) {
        dispatch(cue, context, sender = null)
    }

    override fun recordKill(scope: String, killerId: String, victimId: String, nowMs: Long): KillRecord? {
        val facts = engine.streaks.onKill(scope, killerId, victimId, nowMs) ?: return null
        return KillRecord(
            firstBlood = facts.firstBlood,
            multiKill = facts.multiKill,
            killerStreak = facts.killerStreak,
            shutdown = facts.shutdown,
        )
    }

    internal fun reloadSettings() {
        reloadConfig()
        engine.settings = AnnouncerSettings.from(config)
        engine.streaks.multiKillWindowMs = engine.settings.multiKillWindowMs
        engine.streaks.reset()
        engine.clearQueues()
        refreshPacks()
        vanilla.sync()
    }

    internal fun toggleMute(player: Player): Boolean {
        val muted = !preferences.isMuted(player.uniqueId)
        preferences.setMuted(player.uniqueId, muted)
        preferences.save(preferencesFile)
        return muted
    }

    internal fun setPack(player: Player, pack: String) {
        preferences.setPack(player.uniqueId, pack)
        preferences.save(preferencesFile)
    }

    internal fun preview(player: Player, cue: Cue, lethal: Boolean) {
        val previous = engine.settings
        engine.settings = previous.withCueEnabled(cue)
        try {
            playFor(player, listOf(cue), PREVIEW_TOKENS, lethal, forceImmediate = true)
        } finally {
            engine.settings = previous
        }
    }

    internal fun announce(sender: CommandSender, plan: AnnouncePlan.Play): String {
        val context = when (val target = plan.target) {
            AnnounceTarget.Self -> AnnouncerContext(
                players = setOf((sender as Player).name),
                tokens = plan.tokens,
                lethal = plan.lethal,
            )
            AnnounceTarget.Everyone -> AnnouncerContext(everyone = true, tokens = plan.tokens, lethal = plan.lethal)
            is AnnounceTarget.Player -> AnnouncerContext(
                players = setOf(target.name),
                tokens = plan.tokens,
                lethal = plan.lethal,
            )
            is AnnounceTarget.World -> AnnouncerContext(
                worlds = setOf(target.name),
                tokens = plan.tokens,
                lethal = plan.lethal,
            )
        }
        val senderPlayer = (sender as? Player)?.let { OnlinePlayer(it.uniqueId, it.name, it.world.name) }
        dispatch(plan.cue.id, context, senderPlayer)
        return when (val target = plan.target) {
            AnnounceTarget.Self -> "you"
            AnnounceTarget.Everyone -> "everyone"
            is AnnounceTarget.Player -> target.name
            is AnnounceTarget.World -> target.name
        }
    }

    internal fun playFor(
        player: Player,
        cues: List<Cue>,
        tokens: Map<String, String>,
        lethal: Boolean,
        forceImmediate: Boolean = false,
    ) {
        val online = OnlinePlayer(player.uniqueId, player.name, player.world.name)
        deliver(
            engine.playCues(
                cues = cues,
                audience = listOf(online),
                tokens = tokens,
                lethal = lethal,
                ignoreMute = forceImmediate,
                forceImmediate = forceImmediate,
            ),
        )
    }

    internal fun broadcast(
        cues: List<Cue>,
        worlds: Set<String>,
        tokens: Map<String, String>,
        lethal: Boolean = false,
    ) {
        val online = currentPlayers()
        val names = playersInWorlds(worlds, online.map { WorldPlayer(it.name, it.world) }).map { it.name }.toSet()
        deliver(
            engine.playCues(
                cues = cues,
                audience = online.filter { it.name in names },
                tokens = tokens,
                lethal = lethal,
            ),
        )
    }

    internal fun packDeliveryActive(): Boolean = packOffer != null

    internal fun onlineNames(): List<String> = server.onlinePlayers.map { it.name }

    internal fun worldNames(): List<String> = server.worlds.map { it.name }

    internal fun attachExternalAdapters() {
        val registrations = server.servicesManager.getRegistrations(AnnouncerAdapter::class.java)
        for (registered in registrations) {
            val adapter = registered.provider
            if (externalAdapters.any { it.id == adapter.id }) continue
            try {
                adapter.attach(this)
                externalAdapters += adapter
                logger.info("Attached announcer adapter ${adapter.id}.")
            } catch (ex: Exception) {
                logger.warning("Announcer adapter ${adapter.id} did not attach (${ex.javaClass.simpleName}).")
            }
        }
    }

    private fun dispatch(cueId: String, context: AnnouncerContext, sender: OnlinePlayer?) {
        val run = Runnable { dispatchNow(cueId, context, sender) }
        if (server.isPrimaryThread) run.run() else server.scheduler.runTask(this, run)
    }

    private fun dispatchNow(cueId: String, context: AnnouncerContext, sender: OnlinePlayer?) {
        val token = parseCueToken(cueId) ?: return
        val audience = audienceFor(context, currentPlayers(), sender)
        deliver(
            engine.playCues(
                cues = listOf(token.cue),
                audience = audience,
                tokens = context.tokens,
                lethal = token.lethal || context.lethal,
                priorityOverride = context.priority,
                immediateOverride = context.immediate,
            ),
        )
    }

    private fun deliver(plays: List<Playback>) {
        for (play in plays) {
            if (!play.ignoreMute && preferences.isMuted(play.playerId)) continue
            val player = server.getPlayer(play.playerId) ?: continue
            if (!player.isOnline) continue
            playResolved(player, play.presentation)
        }
    }

    private fun currentPlayers(): List<OnlinePlayer> =
        server.onlinePlayers.map { OnlinePlayer(it.uniqueId, it.name, it.world.name) }

    private fun refreshPacks() {
        embedded.stop()
        if (::packs.isInitialized) packs.clearOffered()
        val settings = engine.settings.resourcePack
        val file = resolvePackFile(dataFolder, settings.fileName, "announcer-java.zip")
        val hash = if (file.isFile) sha1Hex(file.readBytes()) else null
        val plan = planJavaPack(settings, hash)
        if (plan.startEmbedded) {
            try {
                val bound = embedded.start(settings.embeddedBind, settings.embeddedPort, file)
                logger.info("${plan.reason} Listening on ${settings.embeddedBind}:$bound.")
            } catch (ex: Exception) {
                logger.warning("Embedded pack server did not start (${ex.javaClass.simpleName}).")
                packOffer = null
                registerBedrock(settings)
                return
            }
        } else {
            logger.info(plan.reason)
        }
        packOffer = plan.offer
        registerBedrock(settings)
    }

    private fun registerBedrock(settings: ResourcePackSettings) {
        if (!settings.bedrockEnabled) {
            logger.info("Bedrock pack registration is off.")
            return
        }
        val file = resolvePackFile(dataFolder, settings.bedrockFileName, "announcer-bedrock.mcpack")
        if (!file.isFile) {
            logger.info(
                "Bedrock pack skipped: ${file.name} is not in the plugin folder. " +
                    "Vanilla sounds still play. Put the mcpack in place before the server starts.",
            )
            return
        }
        if (bedrockSubscribed) return
        bedrockSubscribed = true
        logger.info(registerGeyserPack(this, file.toPath(), logger))
    }

    private fun logAdapters() {
        if (!engine.settings.paintballEnabled) {
            logger.info("Paintball adapter is disabled in config.")
        } else {
            logger.info(paintballHookMessage(attachPaintball(this)))
        }
        if (!engine.settings.garroteEnabled) {
            logger.info("Garrote adapter is disabled in config.")
        } else {
            logger.info(garroteHookMessage(attachGarrote(this)))
        }
    }
}
