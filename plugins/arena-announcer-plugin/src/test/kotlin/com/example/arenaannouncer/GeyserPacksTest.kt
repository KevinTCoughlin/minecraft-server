package com.example.arenaannouncer

import org.bukkit.Server
import org.bukkit.plugin.Plugin
import org.bukkit.plugin.PluginManager
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.lang.reflect.Proxy
import java.net.URI
import java.net.URLClassLoader
import java.nio.file.Files
import java.nio.file.Path
import java.util.Locale
import java.util.logging.Handler
import java.util.logging.Level
import java.util.logging.LogRecord
import java.util.logging.Logger
import javax.tools.DiagnosticCollector
import javax.tools.JavaFileObject
import javax.tools.ToolProvider
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * Stubs stand in for the Geyser classes ArenaAnnouncer loads by reflection.
 * Geyser 2.12.2's bus method erases to `subscribe(Object, Class, Consumer)`.
 * The same jar also types that owner as `org.geysermc.geyser.api.event.EventRegistrar`.
 * Packs are `PackCodec.path` plus `ResourcePack.create`, then `event.register`.
 */
class GeyserPacksTest {
    @Test
    fun `geyser 2_12_2 erased subscribe registers the pack with the api registrar`(
        @TempDir dir: Path,
    ) {
        val pack = packFile(dir)
        val result = registerAgainst(
            dir,
            pack,
            GeyserJar(
                apiRegistrar = true,
                legacyRegistrar = true,
                subscribeOwner = "java.lang.Object",
                decoys = true,
                createFromPath = false,
                varargsRegister = true,
            ),
        )

        assertRegistered(result, pack, "org.geysermc.geyser.api.event.EventRegistrar", options = 0)
    }

    @Test
    fun `a subscribe method typed as the api registrar accepts the proxy`(
        @TempDir dir: Path,
    ) {
        val pack = packFile(dir)
        val owner = "org.geysermc.geyser.api.event.EventRegistrar"
        val result = registerAgainst(
            dir,
            pack,
            GeyserJar(
                apiRegistrar = true,
                legacyRegistrar = true,
                subscribeOwner = owner,
                decoys = true,
                createFromPath = false,
                varargsRegister = true,
            ),
        )

        assertRegistered(result, pack, owner, options = 0)
    }

    @Test
    fun `the legacy events registrar is used when the api registrar is absent`(
        @TempDir dir: Path,
    ) {
        val pack = packFile(dir)
        val owner = "org.geysermc.event.EventRegistrar"
        val result = registerAgainst(
            dir,
            pack,
            GeyserJar(
                apiRegistrar = false,
                legacyRegistrar = true,
                subscribeOwner = owner,
                decoys = false,
                createFromPath = false,
                varargsRegister = true,
            ),
        )

        assertRegistered(result, pack, owner, options = 0)
    }

    @Test
    fun `a missing registrar is reported and does not throw`(
        @TempDir dir: Path,
    ) {
        val result = registerAgainst(
            dir,
            packFile(dir),
            GeyserJar(
                apiRegistrar = false,
                legacyRegistrar = false,
                subscribeOwner = "java.lang.Object",
                decoys = false,
                createFromPath = false,
                varargsRegister = true,
            ),
        )

        assertEquals("Bedrock pack skipped: Geyser pack registration failed.", result.message)
        assertEquals(false, result.subscribed)
        val warning = result.warnings.single()
        assertTrue(warning.contains("ClassNotFoundException"))
        assertTrue(warning.contains("org.geysermc.geyser.api.event.EventRegistrar"))
        assertTrue(warning.contains("org.geysermc.event.EventRegistrar"))
    }

    @Test
    fun `a bus without subscribe is reported as NoSuchMethodException`(
        @TempDir dir: Path,
    ) {
        val result = registerAgainst(
            dir,
            packFile(dir),
            GeyserJar(
                apiRegistrar = true,
                legacyRegistrar = false,
                subscribeOwner = null,
                decoys = false,
                createFromPath = false,
                varargsRegister = true,
            ),
        )

        assertEquals("Bedrock pack skipped: Geyser pack registration failed.", result.message)
        assertEquals(false, result.subscribed)
        assertTrue(result.warnings.single().contains("NoSuchMethodException: subscribe(EventRegistrar, Class, Consumer)"))
    }

    @Test
    fun `create Path and a single argument register still register the pack`(
        @TempDir dir: Path,
    ) {
        val pack = packFile(dir)
        val owner = "org.geysermc.geyser.api.event.EventRegistrar"
        val result = registerAgainst(
            dir,
            pack,
            GeyserJar(
                apiRegistrar = true,
                legacyRegistrar = false,
                subscribeOwner = owner,
                decoys = false,
                createFromPath = true,
                varargsRegister = false,
            ),
        )

        assertRegistered(result, pack, owner, options = -1)
    }

    @Test
    fun `an absent geyser plugin skips registration`(
        @TempDir dir: Path,
    ) {
        val warnings = mutableListOf<String>()
        val message = registerGeyserPack(announcerPlugin(null), packFile(dir), capturingLogger(warnings))

        assertEquals("Bedrock pack skipped: Geyser-Spigot is not installed.", message)
        assertEquals(emptyList(), warnings)
    }

    private fun assertRegistered(result: Registration, pack: Path, owner: String, options: Int) {
        assertTrue(result.message.startsWith("Bedrock pack will register with Geyser when Geyser finishes starting"))
        assertTrue(result.message.contains(pack.fileName.toString()))
        assertEquals(emptyList(), result.warnings)
        assertEquals(true, result.subscribed)
        assertEquals(true, result.registered)
        assertEquals(owner, result.ownerInterfaces)
        assertEquals(
            "org.geysermc.geyser.api.event.lifecycle.GeyserDefineResourcePacksEvent",
            result.eventClassName,
        )
        assertEquals(pack.toString(), result.registeredPath)
        assertEquals(options, result.optionCount)
    }

    private fun registerAgainst(dir: Path, pack: Path, jar: GeyserJar): Registration {
        val loader = compileGeyser(dir.resolve("stubs"), jar)
        return loader.use {
            val warnings = mutableListOf<String>()
            val message = registerGeyserPack(announcerPlugin(geyserPlugin(loader)), pack, capturingLogger(warnings))
            Registration(
                message = message,
                warnings = warnings.toList(),
                subscribed = loader.staticBoolean("org.geysermc.geyser.api.event.bus.FakeBus", "subscribed"),
                ownerInterfaces = loader.staticString("org.geysermc.geyser.api.event.bus.FakeBus", "ownerInterfaces"),
                eventClassName = loader.staticString("org.geysermc.geyser.api.event.bus.FakeBus", "eventClassName"),
                registered = loader.staticBoolean("org.geysermc.geyser.api.pack.FakePackEvent", "registered"),
                registeredPath = loader.staticString("org.geysermc.geyser.api.pack.FakePackEvent", "registeredPath"),
                optionCount = loader.staticInt("org.geysermc.geyser.api.pack.FakePackEvent", "optionCount"),
            )
        }
    }
}

private data class GeyserJar(
    val apiRegistrar: Boolean,
    val legacyRegistrar: Boolean,
    val subscribeOwner: String?,
    val decoys: Boolean,
    val createFromPath: Boolean,
    val varargsRegister: Boolean,
)

private data class Registration(
    val message: String,
    val warnings: List<String>,
    val subscribed: Boolean,
    val ownerInterfaces: String,
    val eventClassName: String,
    val registered: Boolean,
    val registeredPath: String,
    val optionCount: Int,
)

private fun packFile(dir: Path): Path {
    val pack = dir.resolve("announcer-bedrock.mcpack")
    Files.writeString(pack, "mcpack")
    return pack
}

private fun compileGeyser(dir: Path, jar: GeyserJar): URLClassLoader {
    val sources = dir.resolve("src")
    geyserSources(jar).forEach { (name, source) ->
        val file = sources.resolve(name)
        Files.createDirectories(file.parent)
        Files.writeString(file, source.trimIndent() + "\n")
    }
    val output = Files.createDirectories(dir.resolve("classes"))
    val compiler = ToolProvider.getSystemJavaCompiler() ?: error("a JDK is required to compile Geyser stubs")
    val diagnostics = DiagnosticCollector<JavaFileObject>()
    compiler.getStandardFileManager(diagnostics, Locale.ROOT, Charsets.UTF_8).use { files ->
        val units = files.getJavaFileObjectsFromFiles(sources.walkFiles())
        val ok = compiler.getTask(
            null,
            files,
            diagnostics,
            listOf("-d", output.toString(), "-encoding", "UTF-8"),
            null,
            units,
        ).call()
        if (ok != true) {
            error(diagnostics.diagnostics.joinToString("\n") { it.getMessage(Locale.ENGLISH) })
        }
    }
    val url = URI(output.toAbsolutePath().toUri().toString().trimEnd('/') + "/").toURL()
    return URLClassLoader(arrayOf(url), GeyserPacksTest::class.java.classLoader)
}

private fun Path.walkFiles(): List<java.io.File> {
    val found = mutableListOf<java.io.File>()
    Files.walk(this).use { stream ->
        stream.filter { Files.isRegularFile(it) }.forEach { found += it.toFile() }
    }
    return found
}

private fun URLClassLoader.staticString(className: String, field: String): String =
    loadClass(className).getField(field).get(null) as String

private fun URLClassLoader.staticBoolean(className: String, field: String): Boolean =
    loadClass(className).getField(field).get(null) as Boolean

private fun URLClassLoader.staticInt(className: String, field: String): Int =
    loadClass(className).getField(field).get(null) as Int

private fun geyserSources(jar: GeyserJar): Map<String, String> {
    val sources = linkedMapOf(
        "org/geysermc/geyser/api/GeyserApi.java" to """
            package org.geysermc.geyser.api;

            public final class GeyserApi {
                private static final GeyserApi INSTANCE = new GeyserApi();
                private final org.geysermc.geyser.api.event.bus.FakeBus bus =
                    new org.geysermc.geyser.api.event.bus.FakeBus();

                public static GeyserApi api() {
                    return INSTANCE;
                }

                public org.geysermc.geyser.api.event.bus.FakeBus eventBus() {
                    return bus;
                }
            }
        """,
        "org/geysermc/geyser/api/event/bus/FakeBus.java" to fakeBus(jar),
        "org/geysermc/geyser/api/event/lifecycle/GeyserDefineResourcePacksEvent.java" to """
            package org.geysermc.geyser.api.event.lifecycle;

            public final class GeyserDefineResourcePacksEvent {}
        """,
        "org/geysermc/geyser/api/pack/FakePackEvent.java" to fakePackEvent(jar.varargsRegister),
        "org/geysermc/geyser/api/pack/ResourcePack.java" to resourcePack(jar.createFromPath),
    )
    if (!jar.createFromPath) {
        sources["org/geysermc/geyser/api/pack/PackCodec.java"] = """
            package org.geysermc.geyser.api.pack;

            import java.nio.file.Path;

            public final class PackCodec {
                public final Path source;

                private PackCodec(Path source) {
                    this.source = source;
                }

                public static PackCodec path(Path path) {
                    return new PackCodec(path);
                }
            }
        """
    }
    if (jar.apiRegistrar) {
        sources["org/geysermc/geyser/api/event/EventRegistrar.java"] = """
            package org.geysermc.geyser.api.event;

            public interface EventRegistrar {}
        """
    }
    if (jar.legacyRegistrar) {
        sources["org/geysermc/event/EventRegistrar.java"] = """
            package org.geysermc.event;

            public interface EventRegistrar {}
        """
    }
    return sources
}

private fun fakeBus(jar: GeyserJar): String {
    val owner = jar.subscribeOwner
    val subscribe = if (owner == null) {
        ""
    } else {
        """
        public Object subscribe($owner owner, Class<?> eventClass, java.util.function.Consumer<Object> consumer) {
            subscribed = true;
            StringBuilder names = new StringBuilder();
            for (Class<?> iface : owner.getClass().getInterfaces()) {
                if (!names.isEmpty()) {
                    names.append(',');
                }
                names.append(iface.getName());
            }
            ownerInterfaces = names.toString();
            eventClassName = eventClass.getName();
            consumer.accept(new org.geysermc.geyser.api.pack.FakePackEvent());
            return null;
        }
        """
    }
    val decoys = if (!jar.decoys || owner == null) {
        ""
    } else {
        """
        public Object subscribe(Object owner, String name, java.util.function.Consumer<Object> consumer) {
            throw new IllegalStateException("subscribe(owner, String, Consumer)");
        }

        public Object subscribe(Class<?> eventClass, java.util.function.Consumer<Object> consumer) {
            throw new IllegalStateException("subscribe(Class, Consumer)");
        }

        public Object subscribe(
            $owner owner,
            Class<?> eventClass,
            java.util.function.Consumer<Object> consumer,
            String postOrder
        ) {
            throw new IllegalStateException("subscribe postOrder");
        }
        """
    }
    return """
        package org.geysermc.geyser.api.event.bus;

        public final class FakeBus {
            public static String ownerInterfaces = "";
            public static String eventClassName = "";
            public static boolean subscribed = false;

            $decoys
            $subscribe
        }
    """
}

private fun fakePackEvent(varargsRegister: Boolean): String {
    val register = if (varargsRegister) {
        """
        public void register(Object pack, Object... options) throws ReflectiveOperationException {
            registered = true;
            registeredPath = String.valueOf(pack.getClass().getField("path").get(pack));
            optionCount = options.length;
        }
        """
    } else {
        """
        public void register(Object pack) throws ReflectiveOperationException {
            registered = true;
            registeredPath = String.valueOf(pack.getClass().getField("path").get(pack));
            optionCount = -1;
        }
        """
    }
    return """
        package org.geysermc.geyser.api.pack;

        public final class FakePackEvent {
            public static boolean registered = false;
            public static String registeredPath = "";
            public static int optionCount = -1;

            $register
        }
    """
}

private fun resourcePack(createFromPath: Boolean): String {
    val factory = if (createFromPath) {
        """
        public static ResourcePack create(java.nio.file.Path path) {
            return new ResourcePack(path);
        }
        """
    } else {
        """
        public static ResourcePack create(PackCodec codec) {
            return new ResourcePack(codec.source);
        }
        """
    }
    return """
        package org.geysermc.geyser.api.pack;

        import java.nio.file.Path;

        public final class ResourcePack {
            public final Path path;

            private ResourcePack(Path path) {
                this.path = path;
            }

            $factory
        }
    """
}

private fun announcerPlugin(geyser: Plugin?): Plugin {
    val manager = proxy(PluginManager::class.java) { method, args ->
        when (method.name) {
            "getPlugin" -> if (args?.firstOrNull() == "Geyser-Spigot") geyser else null
            "getPlugins" -> if (geyser == null) emptyArray<Plugin>() else arrayOf(geyser)
            else -> null
        }
    }
    val server = proxy(Server::class.java) { method, _ ->
        if (method.name == "getPluginManager") manager else null
    }
    return proxy(Plugin::class.java) { method, _ ->
        when (method.name) {
            "getServer" -> server
            "getName" -> "ArenaAnnouncer"
            else -> null
        }
    }
}

private fun geyserPlugin(loader: ClassLoader): Plugin {
    @Suppress("UNCHECKED_CAST")
    return Proxy.newProxyInstance(loader, arrayOf(Plugin::class.java)) { proxy, method, args ->
        when (method.name) {
            "getName" -> "Geyser-Spigot"
            "toString" -> "Geyser-Spigot"
            "hashCode" -> System.identityHashCode(proxy)
            "equals" -> proxy === args?.firstOrNull()
            else -> defaultReturn(method.returnType)
        }
    } as Plugin
}

@Suppress("UNCHECKED_CAST")
private fun <T> proxy(
    type: Class<T>,
    call: (java.lang.reflect.Method, Array<out Any>?) -> Any?,
): T {
    return Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { proxy, method, args ->
        when (method.name) {
            "toString" -> type.simpleName
            "hashCode" -> System.identityHashCode(proxy)
            "equals" -> proxy === args?.firstOrNull()
            else -> call(method, args) ?: defaultReturn(method.returnType)
        }
    } as T
}

private fun defaultReturn(type: Class<*>): Any? = when (type) {
    java.lang.Boolean.TYPE -> false
    Integer.TYPE -> 0
    java.lang.Long.TYPE -> 0L
    java.lang.Double.TYPE -> 0.0
    java.lang.Float.TYPE -> 0f
    java.lang.Short.TYPE -> 0.toShort()
    java.lang.Byte.TYPE -> 0.toByte()
    Character.TYPE -> '\u0000'
    else -> null
}

private fun capturingLogger(warnings: MutableList<String>): Logger {
    val logger = Logger.getLogger("arena-announcer-geyser-" + java.util.UUID.randomUUID())
    logger.useParentHandlers = false
    logger.level = Level.ALL
    logger.addHandler(object : Handler() {
        override fun publish(record: LogRecord) {
            if (record.level.intValue() >= Level.WARNING.intValue()) {
                warnings += record.message
            }
        }

        override fun flush() = Unit

        override fun close() = Unit
    })
    return logger
}
