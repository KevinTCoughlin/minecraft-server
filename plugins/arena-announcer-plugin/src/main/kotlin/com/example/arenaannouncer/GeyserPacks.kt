package com.example.arenaannouncer

import org.bukkit.plugin.Plugin
import java.lang.reflect.Proxy
import java.nio.file.Path
import java.util.function.Consumer
import java.util.logging.Logger

/**
 * Subscribes to Geyser's pack event when Geyser-Spigot is installed.
 * Geyser creates its API during onLoad and fires
 * `GeyserDefineResourcePacksEvent` later, from the server-load callback in
 * `onGeyserEnable`. A softdepend plugin can subscribe in onEnable and still
 * catch that event. Java-only servers skip this entirely.
 *
 * Geyser 2.12.2 owns bus subscriptions with
 * `org.geysermc.geyser.api.event.EventRegistrar`. Older jars used
 * `org.geysermc.event.EventRegistrar`. `GeyserEventBus.subscribe` takes that
 * registrar, the event class, and a consumer.
 */
internal fun registerGeyserPack(plugin: Plugin, pack: Path, logger: Logger): String {
    val geyser = plugin.server.pluginManager.getPlugin("Geyser-Spigot")
        ?: plugin.server.pluginManager.plugins.firstOrNull { it.name.equals("Geyser-Spigot", ignoreCase = true) }
    if (geyser == null) {
        return "Bedrock pack skipped: Geyser-Spigot is not installed."
    }
    return try {
        subscribe(geyser, pack)
        "Bedrock pack will register with Geyser when Geyser finishes starting (${pack.fileName})."
    } catch (ex: ReflectiveOperationException) {
        logger.warning(
            "ArenaAnnouncer could not subscribe to GeyserDefineResourcePacksEvent " +
                "(${ex.javaClass.simpleName}: ${ex.message}).",
        )
        "Bedrock pack skipped: Geyser pack registration failed."
    }
}

private val REGISTRAR_CLASS_NAMES = listOf(
    "org.geysermc.geyser.api.event.EventRegistrar",
    "org.geysermc.event.EventRegistrar",
)

private fun subscribe(geyser: Plugin, pack: Path) {
    val loader = geyser.javaClass.classLoader
    val apiClass = Class.forName("org.geysermc.geyser.api.GeyserApi", true, loader)
    val api = apiClass.getMethod("api").invoke(null)
    val bus = apiClass.getMethod("eventBus").invoke(api)
        ?: throw NoSuchMethodException("eventBus")
    val eventClass = Class.forName(
        "org.geysermc.geyser.api.event.lifecycle.GeyserDefineResourcePacksEvent",
        true,
        loader,
    )
    val registrarClass = loadRegistrarClass(loader)
    val registrar = Proxy.newProxyInstance(
        loader,
        arrayOf(registrarClass),
    ) { proxy, method, args ->
        when (method.name) {
            "toString" -> "ArenaAnnouncer"
            "hashCode" -> System.identityHashCode(proxy)
            "equals" -> proxy === args?.firstOrNull()
            else -> null
        }
    }
    val subscribe = subscribeMethod(bus, registrar)
    val consumer = Consumer<Any> { event -> registerPack(loader, event, pack) }
    subscribe.invoke(bus, registrar, eventClass, consumer)
}

private fun loadRegistrarClass(loader: ClassLoader): Class<*> {
    val found = REGISTRAR_CLASS_NAMES.firstNotNullOfOrNull { name ->
        try {
            Class.forName(name, true, loader)
        } catch (_: ClassNotFoundException) {
            null
        }
    }
    return found ?: throw ClassNotFoundException(REGISTRAR_CLASS_NAMES.joinToString(", "))
}

/**
 * Geyser 2.12.2 inherits `subscribe(owner, eventClass, consumer)` from
 * `OwnedEventBusImpl`. The owner type erases to `Object`, and a build that
 * redeclares it uses the registrar interface. Either signature must accept
 * the proxy. A 4-arg `PostOrder` overload and any subscribe whose second
 * argument is not `Class` are different methods.
 */
private fun subscribeMethod(bus: Any, registrar: Any): java.lang.reflect.Method {
    return bus.javaClass.methods.firstOrNull { method ->
        method.name == "subscribe" &&
            method.parameterCount == 3 &&
            method.parameterTypes[1] == Class::class.java &&
            Consumer::class.java.isAssignableFrom(method.parameterTypes[2]) &&
            method.parameterTypes[0].isAssignableFrom(registrar.javaClass)
    } ?: throw NoSuchMethodException("subscribe(EventRegistrar, Class, Consumer)")
}

private fun registerPack(loader: ClassLoader, event: Any, pack: Path) {
    val created = createPack(loader, pack)
    val register = event.javaClass.methods.firstOrNull { method ->
        method.name == "register" &&
            method.parameterCount >= 1 &&
            method.parameterTypes[0].isInstance(created)
    } ?: throw NoSuchMethodException("GeyserDefineResourcePacksEvent.register(ResourcePack)")
    if (register.parameterCount == 1) {
        register.invoke(event, created)
        return
    }
    val component = register.parameterTypes[1].componentType
        ?: throw NoSuchMethodException("GeyserDefineResourcePacksEvent.register(ResourcePack, ResourcePackOption...)")
    val options = java.lang.reflect.Array.newInstance(component, 0)
    register.invoke(event, created, options)
}

/**
 * 2.12.2 builds a pack with `PackCodec.path(Path)` and `ResourcePack.create(codec)`,
 * then `event.register(pack)`. `ResourcePack.create(Path)` is used when that
 * overload is the one the jar exposes.
 */
private fun createPack(loader: ClassLoader, pack: Path): Any {
    val packClass = Class.forName("org.geysermc.geyser.api.pack.ResourcePack", true, loader)
    val fromPath = packClass.methods.firstOrNull { method ->
        method.name == "create" &&
            method.parameterCount == 1 &&
            method.parameterTypes[0] == Path::class.java
    }
    if (fromPath != null) {
        return fromPath.invoke(null, pack) ?: throw NoSuchMethodException("ResourcePack.create(Path)")
    }
    val codecClass = Class.forName("org.geysermc.geyser.api.pack.PackCodec", true, loader)
    val codec = codecClass.getMethod("path", Path::class.java).invoke(null, pack)
        ?: throw NoSuchMethodException("PackCodec.path(Path)")
    val fromCodec = packClass.methods.firstOrNull { method ->
        method.name == "create" &&
            method.parameterCount == 1 &&
            method.parameterTypes[0].isInstance(codec)
    } ?: throw NoSuchMethodException("ResourcePack.create(PackCodec)")
    return fromCodec.invoke(null, codec) ?: throw NoSuchMethodException("ResourcePack.create(PackCodec)")
}
