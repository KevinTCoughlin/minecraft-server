package com.example.arenaannouncer

import net.kyori.adventure.text.format.NamedTextColor
import net.kyori.adventure.text.format.TextDecoration
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer
import org.bukkit.configuration.MemoryConfiguration
import org.bukkit.configuration.file.YamlConfiguration
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.nio.file.Files
import java.nio.file.Path
import java.util.UUID
import java.util.zip.ZipInputStream
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AnnouncerBehaviorTest {
    private val plain = PlainTextComponentSerializer.plainText()
    private val settings = AnnouncerSettings.defaults

    @Test
    fun `empty config and the bundled file match the defaults`() {
        assertEquals(settings, AnnouncerSettings.from(MemoryConfiguration()))
        val text = checkNotNull(javaClass.classLoader.getResourceAsStream("config.yml"))
            .bufferedReader()
            .use { it.readText() }
        assertEquals(settings, AnnouncerSettings.from(YamlConfiguration.loadConfiguration(text.reader())))
        assertEquals("announcer:ut.first_blood", settings.packs.getValue("ut").getValue(Cue.FIRST_BLOOD))
        assertEquals("announcer:source.match_start", settings.packs.getValue("source").getValue(Cue.MATCH_START))
        assertEquals("announcer:quake.hit", settings.packs.getValue("quake").getValue(Cue.HIT))
        assertFalse(settings.cue(Cue.HIT).queued)
        assertTrue(settings.cue(Cue.FIRST_BLOOD).queued)
        assertEquals(VanillaPvPMode.DISABLED, settings.vanillaPvp.mode)
    }

    @Test
    fun `packs priorities and the vanilla allowlist are configurable`() {
        val config = MemoryConfiguration()
        config.set("default-pack", "UT")
        config.set("multi-kill-window-ms", 99_999)
        config.set("cues.hit.pack", "quake")
        config.set("cues.first_blood.priority", 12)
        config.set("cues.first_blood.queued", false)
        config.set("packs.halo.first_blood", "announcer:halo.first_blood")
        config.set("adapters.vanilla-pvp.mode", "allowlist")
        config.set("adapters.vanilla-pvp.worlds", listOf("pvp", " "))
        config.set("adapters.paintball.enabled", false)
        config.set("resource-pack.enabled", true)
        config.set("resource-pack.url", "https://example.com/announcer.zip")
        config.set("resource-pack.sha1", "ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD")

        val loaded = AnnouncerSettings.from(config)

        assertEquals("ut", loaded.defaultPack)
        assertEquals(60_000L, loaded.multiKillWindowMs)
        assertEquals(PackChoice.Named("quake"), loaded.cue(Cue.HIT).pack)
        assertEquals(12, loaded.cue(Cue.FIRST_BLOOD).priority)
        assertFalse(loaded.cue(Cue.FIRST_BLOOD).queued)
        assertEquals("announcer:halo.first_blood", loaded.packs.getValue("halo").getValue(Cue.FIRST_BLOOD))
        assertEquals("announcer:halo.hit", loaded.packs.getValue("halo").getValue(Cue.HIT))
        assertTrue(loaded.vanillaPvp.allows("pvp"))
        assertFalse(loaded.vanillaPvp.allows("world"))
        assertFalse(loaded.paintballEnabled)
        assertTrue(loaded.resourcePack.enabled)
        assertEquals("abcdefabcdefabcdefabcdefabcdefabcdefabcd", loaded.resourcePack.sha1)
        assertEquals("announcer:ut.double_kill", resolveSound(loaded, Cue.DOUBLE_KILL, lethal = false).key)
        assertFalse(resolveSound(loaded, Cue.DOUBLE_KILL, lethal = false).vanilla)
        assertEquals("announcer:quake.hit", resolveSound(loaded, Cue.HIT, lethal = false).key)
    }

    @Test
    fun `an unknown pack and a blank custom key fall back to vanilla`() {
        val config = MemoryConfiguration()
        config.set("default-pack", "orchestra")
        config.set("cues.hit.pack", "loud")
        val loaded = AnnouncerSettings.from(config)
        assertEquals(VANILLA_PACK, loaded.defaultPack)
        assertEquals(PackChoice.Named("loud"), loaded.cue(Cue.HIT).pack)
        assertTrue(resolveSound(loaded, Cue.HIT, lethal = false).vanilla)
        assertEquals("ENTITY_ARROW_HIT_PLAYER", resolveSound(loaded, Cue.HIT, lethal = false).key)

        val blank = loaded.copy(
            packs = loaded.packs + ("ut" to loaded.packs.getValue("ut") + (Cue.FIRST_BLOOD to "  ")),
        )
        val resolved = resolveSound(blank, Cue.FIRST_BLOOD, lethal = false, playerPack = "ut")
        assertTrue(resolved.vanilla)
        assertEquals("ENTITY_PLAYER_LEVELUP", resolved.key)
    }

    @Test
    fun `volumes pitches and title times are clamped`() {
        val config = MemoryConfiguration()
        config.set("titles.fade-in-ticks", -4)
        config.set("titles.stay-ticks", 500)
        config.set("titles.fade-out-ticks", -1)
        config.set("cues.hit.volume", 9.0)
        config.set("cues.hit.pitch", 0.1)
        config.set("cues.hit.lethal-pitch", 3.0)
        config.set("cues.shutdown.pitch", Double.NaN)

        val loaded = AnnouncerSettings.from(config)

        assertEquals(0, loaded.fadeInTicks)
        assertEquals(200, loaded.stayTicks)
        assertEquals(0, loaded.fadeOutTicks)
        assertEquals(4.0f, loaded.cue(Cue.HIT).volume)
        assertEquals(0.5f, loaded.cue(Cue.HIT).pitch)
        assertEquals(2.0f, loaded.cue(Cue.HIT).lethalPitch)
        assertEquals(settings.cue(Cue.SHUTDOWN).pitch, loaded.cue(Cue.SHUTDOWN).pitch)
    }

    @Test
    fun `a lethal hit raises the pitch and the hitmarker bypasses the title`() {
        val hit = resolveSound(settings, Cue.HIT, lethal = false)
        val lethal = resolveSound(settings, Cue.HIT, lethal = true)
        assertEquals(1.5f, hit.pitch)
        assertEquals(2.0f, lethal.pitch)
        val shown = present(settings, Cue.HIT, emptyList(), emptyMap(), lethal = true)
        assertNotNull(shown)
        assertTrue(shown.soundOnly)
        assertEquals("✕", shown.actionbar)
        assertEquals(2.0f, shown.pitch)
    }

    @Test
    fun `a kill title can still stack the other callouts underneath`() {
        val callout = checkNotNull(selectKill(kill(multiKill = 2, streak = 3, shutdown = true), settings))
        val shown = present(
            settings,
            callout.primary,
            callout.also,
            mapOf("killer" to "Alex", "victim" to "Sam"),
            lethal = false,
        )
        assertNotNull(shown)
        assertEquals("DOUBLE KILL!", shown.title)
        assertEquals("gold", shown.titleColor)
        assertTrue(shown.subtitle.contains("SHUTDOWN!"))
        assertTrue(shown.subtitle.contains("KILLING SPREE!"))
        assertTrue(shown.subtitle.contains("Alex"))
        val title = titleComponent(shown.title, shown.titleColor)
        assertEquals(NamedTextColor.GOLD, title.color())
        assertTrue(title.hasDecoration(TextDecoration.BOLD))
        assertFalse(title.hasDecoration(TextDecoration.ITALIC))
    }

    @Test
    fun `tokens and match lines keep their copy`() {
        assertEquals("Red WINS!", applyTokens("{team} WINS!", mapOf("team" to "Red")))
        assertEquals("Hi {nope}", applyTokens("Hi {nope}", mapOf("killer" to "Alex")))
        assertEquals("GO! GO! GO!", present(settings, Cue.MATCH_START, emptyList(), emptyMap(), false)?.title)
        assertEquals("FIGHT!", present(settings, Cue.MATCH_START, emptyList(), emptyMap(), false)?.subtitle)
        assertEquals("Red WINS!", present(settings, Cue.MATCH_VICTORY, emptyList(), mapOf("team" to "Red"), false)?.title)
        assertNull(vanillaSound("  "))
        assertNull(vanillaSound("NOT_A_SOUND"))
        assertEquals(NamedTextColor.WHITE, namedColor("sparkle"))
    }

    @Test
    fun `plugin yaml is soft dependencies only and has no RPEngine`() {
        val yaml = File("src/main/resources/plugin.yml").readText()
        assertTrue(yaml.contains("name: ArenaAnnouncer"))
        assertTrue(yaml.contains("main: com.example.arenaannouncer.ArenaAnnouncerPlugin"))
        assertTrue(yaml.contains("api-version: \"\${apiVersion}\""))
        assertTrue(yaml.contains("aliases: [aa]"))
        assertTrue(yaml.contains("arenaannouncer.use"))
        assertTrue(yaml.contains("arenaannouncer.admin"))
        assertTrue(yaml.contains("arenaannouncer.trigger"))
        assertTrue(yaml.contains("softdepend: [RPEPaintball, Geyser-Spigot, Garrote]"))
        assertFalse(yaml.contains("RPEngine"))
        assertFalse(yaml.contains("\ndepend:"))
    }

    @Test
    fun `commands cover mute pack test reload and announce`() {
        assertEquals(CommandPlan.Mute, commandPlan(listOf("mute")))
        assertEquals(CommandPlan.Reload, commandPlan(listOf("RELOAD")))
        assertEquals(CommandPlan.Pack("ut"), commandPlan(listOf("pack", "ut")))
        assertEquals(CommandPlan.Preview(Cue.HIT, lethal = true), commandPlan(listOf("test", "hit_lethal")))
        assertEquals(CommandPlan.Preview(Cue.FLAG_CAPTURE, lethal = false), commandPlan(listOf("test", "flag_captured")))
        assertEquals(CommandPlan.Unknown("nope"), commandPlan(listOf("test", "nope")))
        assertEquals(CommandPlan.Usage, commandPlan(emptyList()))
        assertTrue(needsAdmin(CommandPlan.Reload))
        assertFalse(needsAdmin(CommandPlan.Mute))
        assertEquals(listOf("mute", "pack"), announcerCompletions(listOf(""), listOf("ut"), admin = false))
        assertTrue(announcerCompletions(listOf(""), listOf("ut"), admin = true).contains("test"))
        assertEquals(listOf("ut"), announcerCompletions(listOf("pack", "u"), listOf("ut", "vanilla"), admin = false))

        val played = announcePlan(listOf("first_blood", "Alex", "killer=Alex", "team=Red"))
        val play = played as AnnouncePlan.Play
        assertEquals(Cue.FIRST_BLOOD, play.cue)
        assertEquals(AnnounceTarget.Player("Alex"), play.target)
        assertEquals("Alex", play.tokens["killer"])
        assertEquals(AnnounceTarget.Everyone, (announcePlan(listOf("double_kill", "@a")) as AnnouncePlan.Play).target)
        assertEquals(
            AnnounceTarget.World("lasertag"),
            (announcePlan(listOf("flag_capture", "world:lasertag")) as AnnouncePlan.Play).target,
        )
        assertEquals(AnnouncePlan.Usage, announcePlan(emptyList()))
        assertEquals("ArenaAnnouncer reloaded: enabled=true default-pack=vanilla announce-bot-kills=false", plain.serialize(reloadedMessage(settings)))
        assertEquals("Announcer muted.", plain.serialize(mutedMessage(true)))
        assertEquals("Sound pack set to ut.", plain.serialize(packSelectedMessage("ut", deliveryOn = true)))
        assertTrue(plain.serialize(packSelectedMessage("ut", deliveryOn = false)).contains("announcer pack"))
    }

    @Test
    fun `overlapping cues play in priority order and a hit does not wait`() {
        val alex = UUID.fromString("00000000-0000-0000-0000-000000000001")
        val queue = PlayerCueQueue()
        val now = 1_000L
        val offered = queue.offer(
            listOf(
                queued(alex, Cue.DOUBLE_KILL, 1, now),
                queued(alex, Cue.FLAG_CAPTURE, 2, now),
                queued(alex, Cue.FIRST_BLOOD, 3, now),
                queued(alex, Cue.HIT, 4, now, immediate = true),
            ),
        )
        assertEquals(listOf(Cue.HIT), offered.map { it.cue })
        assertEquals(listOf(Cue.FIRST_BLOOD), queue.tick(now).map { it.cue })
        assertTrue(queue.tick(now + 500).isEmpty())
        assertEquals(listOf(Cue.FLAG_CAPTURE), queue.tick(now + 2_150).map { it.cue })
        assertEquals(listOf(Cue.DOUBLE_KILL), queue.tick(now + 4_300).map { it.cue })
        assertTrue(queue.tick(now + 7_000).isEmpty())
    }

    @Test
    fun `a cue that is already playing is not replaced`() {
        val alex = UUID.fromString("00000000-0000-0000-0000-000000000001")
        val queue = PlayerCueQueue()
        queue.offer(listOf(queued(alex, Cue.DOUBLE_KILL, 1, 0)))
        assertEquals(Cue.DOUBLE_KILL, queue.tick(0).single().cue)
        queue.offer(listOf(queued(alex, Cue.FIRST_BLOOD, 2, 0)))
        assertTrue(queue.tick(100).isEmpty())
        assertEquals(Cue.FIRST_BLOOD, queue.tick(2_150).single().cue)
    }

    @Test
    fun `the engine keeps a queue per player and honors mute and pack`() {
        val engine = AnnouncerEngine(settings)
        val alexId = UUID.fromString("00000000-0000-0000-0000-00000000000a")
        val samId = UUID.fromString("00000000-0000-0000-0000-00000000000b")
        val alex = OnlinePlayer(alexId, "Alex", "arena")
        val sam = OnlinePlayer(samId, "Sam", "arena")
        engine.preferences.setPack(alexId, "source")
        engine.preferences.setMuted(samId, true)

        val immediate = engine.playCues(
            listOf(Cue.HIT, Cue.FIRST_BLOOD, Cue.DOUBLE_KILL),
            listOf(alex, sam),
            mapOf("killer" to "Alex"),
            lethal = true,
        )
        assertEquals(listOf(alexId), immediate.map { it.playerId }.distinct())
        assertEquals(Cue.HIT, immediate.single().cue)
        assertEquals("announcer:source.hit", immediate.single().presentation.soundKey)
        assertTrue(immediate.single().presentation.vanillaSound.not())

        val started = engine.tick(0)
        assertEquals(Cue.FIRST_BLOOD, started.single().cue)
        assertEquals("announcer:source.first_blood", started.single().presentation.soundKey)
        assertEquals(Cue.DOUBLE_KILL, engine.tick(started.single().presentation.holdMillis).single().cue)

        engine.preferences.setPack(alexId, "vanilla")
        val vanilla = engine.playCues(listOf(Cue.MATCH_START), listOf(alex), emptyMap(), lethal = false, forceImmediate = true)
        assertEquals("BLOCK_BELL_USE", vanilla.single().presentation.soundKey)
        assertTrue(vanilla.single().presentation.vanillaSound)
    }

    @Test
    fun `two players do not share a voice queue`() {
        val engine = AnnouncerEngine(settings)
        val alex = OnlinePlayer(UUID.randomUUID(), "Alex", "arena")
        val sam = OnlinePlayer(UUID.randomUUID(), "Sam", "arena")
        engine.playCues(listOf(Cue.FIRST_BLOOD), listOf(alex), emptyMap(), lethal = false)
        val samNow = engine.playCues(
            listOf(Cue.DOUBLE_KILL),
            listOf(sam),
            emptyMap(),
            lethal = false,
            forceImmediate = true,
        )
        assertEquals(Cue.DOUBLE_KILL, samNow.single().cue)
        assertEquals(alex.id, engine.tick(0).single().playerId)
    }

    @Test
    fun `vanilla pvp streaks shutdown and first blood are tracked per scope`() {
        val tracker = StreakTracker(multiKillWindowMs = 1_000)
        val first = checkNotNull(tracker.onKill("pvp", "alex", "sam", 0))
        assertTrue(first.firstBlood)
        assertEquals(1, first.multiKill)
        assertEquals(1, first.killerStreak)
        assertFalse(first.shutdown)
        assertNull(tracker.onKill("pvp", "alex", "alex", 10))

        val second = checkNotNull(tracker.onKill("pvp", "alex", "sam", 500))
        assertFalse(second.firstBlood)
        assertEquals(2, second.multiKill)
        assertEquals(Cue.DOUBLE_KILL, multiCue(second.multiKill))

        val later = checkNotNull(tracker.onKill("pvp", "alex", "sam", 2_000))
        assertEquals(1, later.multiKill)
        assertEquals(3, later.killerStreak)
        assertEquals(Cue.KILLING_SPREE, streakCue(later.killerStreak))

        val shutdown = checkNotNull(tracker.onKill("pvp", "sam", "alex", 2_100))
        assertTrue(shutdown.shutdown)
        assertTrue(checkNotNull(tracker.onKill("lobby", "sam", "alex", 3_000)).firstBlood)

        assertFalse(VanillaPvPSettings(VanillaPvPMode.DISABLED, setOf("pvp")).allows("pvp"))
        assertFalse(VanillaPvPSettings(VanillaPvPMode.ALLOWLIST, emptySet()).allows("pvp"))
        assertTrue(VanillaPvPSettings(VanillaPvPMode.ALLOWLIST, setOf("pvp")).allows("pvp"))
    }

    @Test
    fun `java pack delivery prefers an external url and can serve a local zip`(
        @TempDir dir: Path,
    ) {
        val external = planJavaPack(
            settings.resourcePack.copy(
                enabled = true,
                url = "https://cdn.example/announcer.zip",
                sha1 = "a".repeat(40),
            ),
            fileSha1 = null,
        )
        assertEquals("https://cdn.example/announcer.zip", external.offer?.url)
        assertFalse(external.startEmbedded)

        val missingHash = planJavaPack(
            settings.resourcePack.copy(enabled = true, url = "https://cdn.example/announcer.zip"),
            fileSha1 = null,
        )
        assertNull(missingHash.offer)

        val zip = dir.resolve("announcer-java.zip")
        Files.write(zip, byteArrayOf(1, 2, 3, 4))
        val hash = sha1Hex(Files.readAllBytes(zip))
        val embedded = planJavaPack(
            settings.resourcePack.copy(enabled = true, embeddedEnabled = true, embeddedBind = "127.0.0.1", embeddedPort = 8163),
            hash,
        )
        assertEquals("http://127.0.0.1:8163/announcer.zip", embedded.offer?.url)
        assertTrue(embedded.startEmbedded)
        assertNull(
            planJavaPack(
                settings.resourcePack.copy(enabled = true, embeddedEnabled = true, embeddedBind = "0.0.0.0"),
                hash,
            ).offer,
        )
        assertEquals(
            "http://play.example:8163/announcer.zip",
            embeddedClientUrl("0.0.0.0", 8163, "http://play.example:8163/announcer.zip"),
        )

        val server = EmbeddedPackServer()
        try {
            val port = server.start("127.0.0.1", 0, zip.toFile())
            val body = java.net.URI("http://127.0.0.1:$port/announcer.zip").toURL().readBytes()
            assertTrue(body.contentEquals(byteArrayOf(1, 2, 3, 4)))
        } finally {
            server.stop()
        }
        assertEquals("a9993e364706816aba3e25717850c26c9cd0d89d", sha1Hex("abc".toByteArray()))
    }

    @Test
    fun `the pack builder writes a java zip and a bedrock mcpack`(
        @TempDir dir: Path,
    ) {
        val packs = dir.resolve("packs")
        val fixture = Path.of("src/test/resources/fixtures")
        Files.walk(fixture).use { paths ->
            paths.forEach { source ->
                val relative = fixture.relativize(source)
                val target = packs.resolve(relative.toString())
                if (Files.isDirectory(source)) {
                    Files.createDirectories(target)
                } else {
                    Files.createDirectories(target.parent)
                    Files.copy(source, target)
                }
            }
        }
        val out = dir.resolve("out")
        val built = checkNotNull(SoundPackBuilder.build(packs, out))
        val again = checkNotNull(SoundPackBuilder.build(packs, dir.resolve("out-2")))
        assertEquals(built.javaSha1, again.javaSha1)
        assertEquals(built.bedrockSha1, again.bedrockSha1)
        assertEquals(sha1Hex(Files.readAllBytes(built.javaZip)), built.javaSha1)
        assertTrue(Files.readString(out.resolve("announcer-java.zip.sha1")).startsWith(built.javaSha1))

        val javaNames = zipNames(built.javaZip)
        assertTrue(javaNames.contains("pack.mcmeta"))
        assertTrue(javaNames.contains("assets/announcer/sounds.json"))
        assertTrue(javaNames.contains("assets/announcer/sounds/source/first_blood.ogg"))
        assertTrue(javaNames.contains("assets/announcer/sounds/ut/double_kill.ogg"))
        assertTrue(javaNames.contains("assets/announcer/sounds/quake/hit.ogg"))
        assertFalse(javaNames.any { it.contains("readme") })
        val sounds = zipText(built.javaZip, "assets/announcer/sounds.json")
        assertTrue(sounds.contains("\"source.first_blood\""))
        assertTrue(sounds.contains("\"announcer:source/first_blood\""))
        assertTrue(zipText(built.javaZip, "pack.mcmeta").contains("\"max_format\": [999, 0]"))

        val bedrockNames = zipNames(built.bedrockPack)
        assertTrue(bedrockNames.contains("manifest.json"))
        assertTrue(bedrockNames.contains("sounds/sound_definitions.json"))
        assertTrue(bedrockNames.contains("sounds/quake/hit.ogg"))
        val definitions = zipText(built.bedrockPack, "sounds/sound_definitions.json")
        assertTrue(definitions.contains("\"announcer:source.first_blood\""))
        assertTrue(definitions.contains("\"sounds/source/first_blood\""))
        assertTrue(zipText(built.bedrockPack, "manifest.json").contains("Arena Announcer"))
        assertNull(SoundPackBuilder.build(dir.resolve("missing"), out))
    }

    @Test
    fun `preferences round trip and the static api reaches the registered service`(
        @TempDir dir: Path,
    ) {
        val prefs = PlayerPreferences()
        val id = UUID.fromString("00000000-0000-0000-0000-0000000000c0")
        prefs.setPack(id, "quake")
        prefs.setMuted(id, true)
        val file = dir.resolve("players.yml").toFile()
        prefs.save(file)
        val loaded = PlayerPreferences()
        loaded.load(file)
        assertEquals("quake", loaded.packOf(id))
        assertTrue(loaded.isMuted(id))
        loaded.setMuted(id, false)
        loaded.save(file)
        val again = PlayerPreferences()
        again.load(file)
        assertFalse(again.isMuted(id))

        var seen: String? = null
        AnnouncerAPI.lookup = {
            AnnouncerAPI { cue, _ -> seen = cue }
        }
        try {
            AnnouncerAPI.trigger("first_blood", AnnouncerContext.player("Alex", mapOf("killer" to "Alex")))
        } finally {
            AnnouncerAPI.lookup = null
        }
        assertEquals("first_blood", seen)
    }

    @Test
    fun `hook messages stay quiet when paintball geyser or garrote is absent`() {
        val absent = paintballHookMessage(HookResult(false, emptyList(), emptyList()))
        assertTrue(absent.contains("dormant"))
        assertTrue(absent.contains("RPEPaintball is not installed"))
        assertTrue(absent.contains("/announcer test"))
        val garrote = garroteHookMessage(HookResult(true, emptyList(), listOf("GarroteKillEvent")))
        assertTrue(garrote.contains("AnnouncerAPI.trigger"))
        assertTrue(garrote.contains("AnnouncerAdapter"))
        assertTrue(vanillaPvpStatus(VanillaPvPSettings(VanillaPvPMode.DISABLED, emptySet())).contains("off"))
        assertEquals(
            listOf(
                "ai.resourcepack.addons.paintball.api.event.PaintballHitEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballKillEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballMatchStartEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballMatchEndEvent",
                "ai.resourcepack.addons.paintball.api.event.PaintballFlagEvent",
            ),
            PAINTBALL_EVENT_CLASSES.map { it.second },
        )
        assertNull(loadEvent(listOf(javaClass.classLoader), PAINTBALL_EVENT_CLASSES.first().second))
        assertEquals(String::class.java, loadEvent(listOf(javaClass.classLoader), "java.lang.String"))
        val online = listOf(WorldPlayer("Alex", "lasertag"), WorldPlayer("Sam", "parkour"))
        assertEquals(listOf(WorldPlayer("Alex", "lasertag")), playersInWorlds(setOf("lasertag"), online))
        val worlds = ArenaWorlds()
        worlds.remember("lasertag", setOf("lasertag"))
        worlds.remember("lasertag", emptySet())
        assertEquals(setOf("lasertag"), worlds.recall("lasertag"))
    }

    @Test
    fun `audience resolution follows the context`() {
        val alex = OnlinePlayer(UUID.randomUUID(), "Alex", "arena")
        val sam = OnlinePlayer(UUID.randomUUID(), "Sam", "lobby")
        val online = listOf(alex, sam)
        assertEquals(online, audienceFor(AnnouncerContext.everyone(), online, null))
        assertEquals(listOf(sam), audienceFor(AnnouncerContext.world("lobby"), online, alex))
        assertEquals(listOf(alex), audienceFor(AnnouncerContext.player("alex"), online, null))
        assertEquals(listOf(sam), audienceFor(AnnouncerContext(), online, sam))
        assertTrue(audienceFor(AnnouncerContext(), online, null).isEmpty())
    }

    private fun kill(
        firstBlood: Boolean = false,
        multiKill: Int = 1,
        streak: Int = 1,
        shutdown: Boolean = false,
        killerBot: Boolean = false,
        victimBot: Boolean = false,
    ): KillFacts = KillFacts(firstBlood, multiKill, streak, shutdown, killerBot, victimBot)

    private fun queued(
        player: UUID,
        cue: Cue,
        sequence: Long,
        now: Long,
        immediate: Boolean = false,
    ): QueuedCue {
        val shown = checkNotNull(present(settings, cue, emptyList(), PREVIEW_TOKENS, cue == Cue.HIT))
        return QueuedCue(
            playerId = player,
            cue = cue,
            priority = settings.cue(cue).priority,
            immediate = immediate,
            sequence = sequence,
            holdMillis = shown.holdMillis,
            presentation = shown,
            ignoreMute = false,
        ).also { check(now >= 0L) }
    }
}

private fun zipNames(path: Path): Set<String> {
    val names = mutableSetOf<String>()
    ZipInputStream(Files.newInputStream(path)).use { zip ->
        var entry = zip.nextEntry
        while (entry != null) {
            names += entry.name
            entry = zip.nextEntry
        }
    }
    return names
}

private fun zipText(path: Path, name: String): String {
    ZipInputStream(Files.newInputStream(path)).use { zip ->
        var entry = zip.nextEntry
        while (entry != null) {
            if (entry.name == name) return zip.readBytes().toString(Charsets.UTF_8)
            entry = zip.nextEntry
        }
    }
    error("missing $name")
}
