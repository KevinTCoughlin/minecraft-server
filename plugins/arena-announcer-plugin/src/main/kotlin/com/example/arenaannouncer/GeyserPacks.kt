package com.example.arenaannouncer

import org.bukkit.plugin.Plugin
import java.nio.file.Path
import java.util.function.Consumer
import java.util.logging.Logger

/**
 * Subscribes to Geyser's pack event when Geyser-Spigot is installed.
 * Geyser creates its API during onLoad and fires
 * `GeyserDefineResourcePacksEvent` later, from the server-load callback in
 * `onGeyserEnable`. A softdepend plugin can subscribe in onEnable and still
 * catch that event. Java-only servers skip this entirely.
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
                "(${ex.javaClass.simpleName}).",
        )
        "Bedrock pack skipped: Geyser pack registration failed."
    }
}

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
    val registrarClass = Class.forName("org.geysermc.event.EventRegistrar", true, loader)
    val registrar = java.lang.reflect.Proxy.newProxyInstance(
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
    val subscribe = bus.javaClass.methods.first { method ->
        method.name == "subscribe" && method.parameterCount == 3 && method.parameterTypes[1] == Class::class.java
    }
    val consumer = Consumer<Any> { event -> registerPack(loader, event, pack) }
    subscribe.invoke(bus, registrar, eventClass, consumer)
}

private fun registerPack(loader: ClassLoader, event: Any, pack: Path) {
    val codecClass = Class.forName("org.geysermc.geyser.api.pack.PackCodec", true, loader)
    val packClass = Class.forName("org.geysermc.geyser.api.pack.ResourcePack", true, loader)
    val codec = codecClass.getMethod("path", Path::class.java).invoke(null, pack)
    val created = packClass.methods.first { it.name == "create" && it.parameterCount == 1 }.invoke(null, codec)
    val register = event.javaClass.methods.first { it.name == "register" && it.parameterCount >= 1 }
    if (register.parameterCount == 1) {
        register.invoke(event, created)
        return
    }
    val options = java.lang.reflect.Array.newInstance(register.parameterTypes[1].componentType, 0)
    register.invoke(event, created, options)
}
