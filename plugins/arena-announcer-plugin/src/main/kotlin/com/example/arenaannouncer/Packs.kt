package com.example.arenaannouncer

import java.io.File
import java.net.InetSocketAddress
import java.nio.file.Files
import java.nio.file.Path
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import com.sun.net.httpserver.HttpServer

internal class PackedSound(
    val pack: String,
    val name: String,
    val bytes: ByteArray,
)

internal data class SoundPackBuild(
    val javaZip: Path,
    val javaSha1: String,
    val bedrockPack: Path,
    val bedrockSha1: String,
    val sounds: List<PackedSound>,
)

internal data class PackOffer(
    val url: String,
    val sha1: String,
    val required: Boolean,
    val prompt: String,
)

internal data class JavaPackPlan(
    val offer: PackOffer?,
    val startEmbedded: Boolean,
    val reason: String,
)

/**
 * Reads one directory of ogg files per sound pack and writes one Java resource pack plus one Bedrock
 * mcpack. Every named pack is in both archives, so a player can change packs
 * with `/announcer pack` and the client does not download a new archive.
 */
internal object SoundPackBuilder {
    const val JAVA_NAME: String = "announcer-java.zip"
    const val BEDROCK_NAME: String = "announcer-bedrock.mcpack"
    private val SOUND_NAME: Regex = Regex("[A-Za-z0-9_.-]+")

    fun build(packsDir: Path, outputDir: Path): SoundPackBuild? {
        val sounds = collect(packsDir)
        if (sounds.isEmpty()) return null
        Files.createDirectories(outputDir)
        val javaZip = outputDir.resolve(JAVA_NAME)
        val bedrock = outputDir.resolve(BEDROCK_NAME)
        writeZip(javaZip, javaEntries(sounds))
        writeZip(bedrock, bedrockEntries(sounds))
        val javaHash = sha1Hex(Files.readAllBytes(javaZip))
        val bedrockHash = sha1Hex(Files.readAllBytes(bedrock))
        Files.writeString(outputDir.resolve("$JAVA_NAME.sha1"), javaHash + "\n")
        Files.writeString(outputDir.resolve("$BEDROCK_NAME.sha1"), bedrockHash + "\n")
        return SoundPackBuild(javaZip, javaHash, bedrock, bedrockHash, sounds)
    }

    fun collect(packsDir: Path): List<PackedSound> {
        if (!Files.isDirectory(packsDir)) return emptyList()
        val sounds = mutableListOf<PackedSound>()
        Files.newDirectoryStream(packsDir).use { dirs ->
            for (dir in dirs) {
                if (!Files.isDirectory(dir)) continue
                val pack = dir.fileName.toString()
                if (!SOUND_NAME.matches(pack)) continue
                Files.newDirectoryStream(dir, "*.ogg").use { files ->
                    for (file in files) {
                        if (!Files.isRegularFile(file)) continue
                        val name = file.fileName.toString().removeSuffix(".ogg")
                        if (!SOUND_NAME.matches(name)) continue
                        sounds += PackedSound(pack, name, Files.readAllBytes(file))
                    }
                }
            }
        }
        return sounds.sortedWith(compareBy({ it.pack }, { it.name }))
    }

    private fun javaEntries(sounds: List<PackedSound>): List<Pair<String, ByteArray>> {
        val entries = mutableListOf(
            "pack.mcmeta" to packMcmeta().toByteArray(Charsets.UTF_8),
            "assets/announcer/sounds.json" to javaSoundsJson(sounds).toByteArray(Charsets.UTF_8),
        )
        for (sound in sounds) {
            entries += "assets/announcer/sounds/${sound.pack}/${sound.name}.ogg" to sound.bytes
        }
        return entries
    }

    private fun bedrockEntries(sounds: List<PackedSound>): List<Pair<String, ByteArray>> {
        val entries = mutableListOf(
            "manifest.json" to bedrockManifest().toByteArray(Charsets.UTF_8),
            "sounds/sound_definitions.json" to bedrockDefinitions(sounds).toByteArray(Charsets.UTF_8),
        )
        for (sound in sounds) {
            entries += "sounds/${sound.pack}/${sound.name}.ogg" to sound.bytes
        }
        return entries
    }

    private fun writeZip(path: Path, entries: List<Pair<String, ByteArray>>) {
        ZipOutputStream(Files.newOutputStream(path)).use { zip ->
            for ((name, bytes) in entries) {
                val entry = ZipEntry(name)
                entry.time = 0L
                zip.putNextEntry(entry)
                zip.write(bytes)
                zip.closeEntry()
            }
        }
    }
}

internal object SoundPackBuilderMain {
    @JvmStatic
    fun main(args: Array<String>) {
        if (args.size != 2) {
            System.err.println("Usage: SoundPackBuilderMain <packs-dir> <output-dir>")
            kotlin.system.exitProcess(2)
        }
        val built = SoundPackBuilder.build(Path.of(args[0]), Path.of(args[1]))
        if (built == null) {
            println("No ogg files were found under pack directories. Nothing to build.")
            return
        }
        println("Java pack ${built.javaZip} sha1 ${built.javaSha1}")
        println("Bedrock pack ${built.bedrockPack} sha1 ${built.bedrockSha1}")
    }
}

internal fun sha1Hex(bytes: ByteArray): String {
    val digest = MessageDigest.getInstance("SHA-1").digest(bytes)
    return digest.joinToString("") { "%02x".format(it) }
}

internal fun isSha1Hex(value: String): Boolean =
    value.length == 40 && value.all { it in '0'..'9' || it in 'a'..'f' }

internal fun planJavaPack(settings: ResourcePackSettings, fileSha1: String?): JavaPackPlan {
    if (!settings.enabled) {
        return JavaPackPlan(
            offer = null,
            startEmbedded = false,
            reason = "Java resource pack delivery is off. The vanilla pack needs no download.",
        )
    }
    if (settings.url.isNotBlank()) {
        val hash = settings.sha1.ifBlank { fileSha1.orEmpty() }.lowercase()
        if (!isSha1Hex(hash)) {
            return JavaPackPlan(
                offer = null,
                startEmbedded = false,
                reason = "Java resource pack url is set, but sha1 is missing. Set resource-pack.sha1 " +
                    "or place ${settings.fileName} in the plugin folder.",
            )
        }
        return JavaPackPlan(
            offer = PackOffer(settings.url, hash, settings.required, settings.prompt),
            startEmbedded = false,
            reason = "Java resource pack will stack from ${settings.url}.",
        )
    }
    if (!settings.embeddedEnabled) {
        return JavaPackPlan(
            offer = null,
            startEmbedded = false,
            reason = "Java resource pack delivery is on, but no url is set and the embedded server is off.",
        )
    }
    if (fileSha1.isNullOrBlank() || !isSha1Hex(fileSha1.lowercase())) {
        return JavaPackPlan(
            offer = null,
            startEmbedded = false,
            reason = "Embedded pack server is on, but ${settings.fileName} is missing. " +
                "Run buildSoundPacks and copy the zip into plugins/ArenaAnnouncer/.",
        )
    }
    val url = embeddedClientUrl(settings.embeddedBind, settings.embeddedPort, settings.embeddedPublicUrl)
    if (url == null) {
        return JavaPackPlan(
            offer = null,
            startEmbedded = false,
            reason = "Embedded pack server needs resource-pack.embedded.public-url when bind is ${settings.embeddedBind}.",
        )
    }
    return JavaPackPlan(
        offer = PackOffer(url, fileSha1.lowercase(), settings.required, settings.prompt),
        startEmbedded = true,
        reason = "Java resource pack will be served at $url.",
    )
}

internal fun embeddedClientUrl(bind: String, port: Int, publicUrl: String): String? {
    val published = publicUrl.trim()
    if (published.isNotEmpty()) return published
    val host = bind.trim()
    if (host.isEmpty() || host == "0.0.0.0" || host == "::" || host == "[::]") return null
    return "http://$host:$port/announcer.zip"
}

internal fun resolvePackFile(dataFolder: File, configured: String, defaultName: String): File {
    if (configured.isBlank()) return File(dataFolder, defaultName)
    val file = File(configured)
    return if (file.isAbsolute) file else File(dataFolder, configured)
}

/**
 * Serves one zip on a single route. Disabled unless config turns it on and no
 * external pack url is set. The Java client downloads the url itself, so bind
 * has to be an address that client can reach, or [publicUrl] must be.
 */
internal class EmbeddedPackServer {
    private var server: HttpServer? = null
    var port: Int = -1
        private set

    fun start(bind: String, port: Int, file: File): Int {
        stop()
        val http = HttpServer.create(InetSocketAddress(bind, port), 0)
        http.createContext("/announcer.zip") { exchange ->
            val bytes = if (file.isFile) file.readBytes() else ByteArray(0)
            val status = if (file.isFile) 200 else 404
            exchange.responseHeaders.add("Content-Type", "application/zip")
            exchange.sendResponseHeaders(status, bytes.size.toLong())
            exchange.responseBody.use { it.write(bytes) }
        }
        http.executor = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "arena-announcer-pack").apply { isDaemon = true }
        }
        http.start()
        server = http
        this.port = http.address.port
        return this.port
    }

    fun stop() {
        server?.stop(0)
        server = null
        port = -1
    }
}

private fun packMcmeta(): String = """
    {
      "pack": {
        "pack_format": 46,
        "min_format": [46, 0],
        "max_format": [999, 0],
        "description": "Arena Announcer sounds"
      }
    }
""".trimIndent() + "\n"

private fun javaSoundsJson(sounds: List<PackedSound>): String {
    val lines = sounds.joinToString(",\n") { sound ->
        val event = jsonString("${sound.pack}.${sound.name}")
        val path = jsonString("announcer:${sound.pack}/${sound.name}")
        "    $event: { \"sounds\": [$path] }"
    }
    return "{\n$lines\n}\n"
}

private fun bedrockDefinitions(sounds: List<PackedSound>): String {
    val lines = sounds.joinToString(",\n") { sound ->
        val event = jsonString("announcer:${sound.pack}.${sound.name}")
        val path = jsonString("sounds/${sound.pack}/${sound.name}")
        "    $event: { \"category\": \"ui\", \"sounds\": [{ \"name\": $path, \"stream\": false }] }"
    }
    return "{\n  \"format_version\": \"1.14.0\",\n  \"sound_definitions\": {\n$lines\n  }\n}\n"
}

private fun bedrockManifest(): String {
    val header = SoundPackBuilderHeader.header
    val module = SoundPackBuilderHeader.module
    return """
        {
          "format_version": 2,
          "header": {
            "name": "Arena Announcer",
            "description": "Arena Announcer sounds",
            "uuid": "$header",
            "version": [1, 0, 0],
            "min_engine_version": [1, 21, 0]
          },
          "modules": [
            {
              "type": "resources",
              "uuid": "$module",
              "version": [1, 0, 0]
            }
          ]
        }
    """.trimIndent() + "\n"
}

private object SoundPackBuilderHeader {
    val header: UUID = UUID.nameUUIDFromBytes("arena-announcer-bedrock-header-v1".toByteArray(Charsets.UTF_8))
    val module: UUID = UUID.nameUUIDFromBytes("arena-announcer-bedrock-module-v1".toByteArray(Charsets.UTF_8))
}

private fun jsonString(value: String): String = "\"" + value
    .replace("\\", "\\\\")
    .replace("\"", "\\\"") + "\""
