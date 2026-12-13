package com.example.paintballannouncer

import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method

internal data class PersonSnap(
    val bot: Boolean,
    val name: String?,
    val player: Any?,
)

internal data class HitSnap(
    val shooter: PersonSnap,
    val victim: PersonSnap,
    val lethal: Boolean,
    val weapon: String?,
    val arenaId: String,
)

internal data class KillSnap(
    val killer: PersonSnap,
    val victim: PersonSnap,
    val firstBlood: Boolean,
    val multiKill: Int,
    val killerStreak: Int,
    val shutdown: Boolean,
    val weapon: String?,
    val arenaId: String,
)

internal data class RosterSnap(
    val arenaId: String,
    val people: List<PersonSnap>,
)

internal data class MatchEndSnap(
    val arenaId: String,
    val winnerLabel: String?,
    val champion: PersonSnap?,
    val draw: Boolean,
    val abandoned: Boolean,
    val people: List<PersonSnap>,
)

internal data class FlagSnap(
    val arenaId: String,
    val action: FlagAction?,
    val actor: PersonSnap?,
    val actorBot: Boolean,
    val flagLabel: String?,
)

/**
 * Reads paintball events without linking against RPE Paintball.
 *
 * The names match `ai.resourcepack.addons.paintball.api.event` on
 * `cursor/game-event-hooks-888b` (`getShooter`, `isLethal`, `getKillerStreak`,
 * `getMultiKill`, `isFirstBlood`, `isShutdown`, `getPlayers`, `getWinner`,
 * `getChampion`, `isDraw`, `isAbandoned`, `getActor`, `getFlagTeam`, `getAction`).
 * A second name is tried when the first is missing, and a getter that throws
 * becomes a default instead of a crash.
 */
internal fun readHit(event: Any): HitSnap = HitSnap(
    shooter = readPerson(
        event,
        botMethods = listOf("isShooterBot", "getShooterBot"),
        nestedMethods = listOf("getShooter"),
        playerMethods = listOf("getShooterPlayer"),
        nameMethods = listOf("getShooterName"),
    ),
    victim = readPerson(
        event,
        botMethods = listOf("isVictimBot", "getVictimBot"),
        nestedMethods = listOf("getVictim"),
        playerMethods = listOf("getVictimPlayer"),
        nameMethods = listOf("getVictimName"),
    ),
    lethal = boolIfPresent(event, listOf("isLethal", "getLethal")) ?: false,
    weapon = weaponLabel(event),
    arenaId = arenaId(event),
)

internal fun readKill(event: Any): KillSnap = KillSnap(
    killer = readPerson(
        event,
        botMethods = listOf("isKillerBot", "getKillerBot"),
        nestedMethods = listOf("getKiller"),
        playerMethods = listOf("getKillerPlayer"),
        nameMethods = listOf("getKillerName"),
    ),
    victim = readPerson(
        event,
        botMethods = listOf("isVictimBot", "getVictimBot"),
        nestedMethods = listOf("getVictim"),
        playerMethods = listOf("getVictimPlayer"),
        nameMethods = listOf("getVictimName"),
    ),
    firstBlood = boolIfPresent(event, listOf("isFirstBlood", "getFirstBlood")) ?: false,
    multiKill = intOf(event, listOf("getMultiKill", "getMultiKillCount", "getMultikill")),
    killerStreak = intOf(event, listOf("getKillerStreak", "getStreak", "getKillStreak")),
    shutdown = boolIfPresent(event, listOf("isShutdown", "getShutdown")) ?: false,
    weapon = weaponLabel(event),
    arenaId = arenaId(event),
)

internal fun readMatchStart(event: Any): RosterSnap = RosterSnap(
    arenaId = arenaId(event),
    people = readPeople(event),
)

internal fun readMatchEnd(event: Any): MatchEndSnap {
    val winner = callOf(event, listOf("getWinner", "getWinningTeam"))
    val championObject = callOf(event, listOf("getChampion"))
    val abandoned = boolIfPresent(event, listOf("isAbandoned", "getAbandoned")) ?: false
    val drawFlag = boolIfPresent(event, listOf("isDraw", "getDraw"))
    val draw = drawFlag ?: (!abandoned && winner == null && championObject == null)
    return MatchEndSnap(
        arenaId = arenaId(event),
        winnerLabel = labelOf(winner),
        champion = championObject?.let { personOf(it) },
        draw = draw,
        abandoned = abandoned,
        people = readPeople(event),
    )
}

internal fun readFlag(event: Any): FlagSnap {
    val actorObject = callOf(event, listOf("getActor"))
    val actor = actorObject?.let { personOf(it) }
    val declaredBot = boolIfPresent(event, listOf("isActorBot", "getActorBot"))
    return FlagSnap(
        arenaId = arenaId(event),
        action = flagAction(event),
        actor = actor,
        actorBot = actor != null && (declaredBot ?: actor.bot),
        flagLabel = labelOf(callOf(event, listOf("getFlagTeam", "getTeam"))),
    )
}

internal fun arenaId(event: Any): String {
    val id = callOf(event, listOf("getArenaId"))
    if (id is String && id.isNotBlank()) return id
    val name = callOf(event, listOf("getArenaName"))
    if (name is String && name.isNotBlank()) return name
    return ""
}

internal fun modeLabel(event: Any): String = labelOf(callOf(event, listOf("getMode"))) ?: ""

internal fun labelOf(target: Any?): String? {
    if (target == null) return null
    if (target is String) return target.takeIf { it.isNotBlank() }
    val named = callOf(target, listOf("display", "getDisplayName", "getName"))
    if (named is String && named.isNotBlank()) return named
    return (target as? Enum<*>)?.name?.lowercase()?.replace('_', ' ')
}

internal fun callOf(target: Any?, names: List<String>): Any? {
    if (target == null) return null
    val method = findMethod(target, names) ?: return null
    return invoke(method, target)
}

private fun readPerson(
    event: Any,
    botMethods: List<String>,
    nestedMethods: List<String>,
    playerMethods: List<String>,
    nameMethods: List<String>,
): PersonSnap {
    val nested = callOf(event, nestedMethods)
    val bot = boolIfPresent(event, botMethods)
        ?: nested?.let { boolIfPresent(it, listOf("isBot", "getBot")) }
        ?: false
    val player = callOf(event, playerMethods)
        ?: nested?.let { callOf(it, listOf("getPlayer", "player")) }
    val name = stringOf(event, nameMethods)
        ?: nested?.let { stringOf(it, listOf("getName", "name")) }
    return PersonSnap(bot = bot, name = name, player = player)
}

private fun personOf(target: Any): PersonSnap = PersonSnap(
    bot = boolIfPresent(target, listOf("isBot", "getBot")) ?: false,
    name = stringOf(target, listOf("getName", "name")),
    player = callOf(target, listOf("getPlayer", "player")),
)

private fun readPeople(event: Any): List<PersonSnap> {
    val value = callOf(event, listOf("getPlayers", "getParticipants"))
    val iterable = value as? Iterable<*> ?: return emptyList()
    return iterable.mapNotNull { item -> item?.let { personOf(it) } }
}

private fun weaponLabel(event: Any): String? = labelOf(callOf(event, listOf("getWeapon", "getSource")))

private fun flagAction(event: Any): FlagAction? {
    val raw = callOf(event, listOf("getAction", "getFlagAction")) ?: return null
    val name = when (raw) {
        is Enum<*> -> raw.name
        is String -> raw
        else -> raw.toString()
    }
    return when (name.trim().uppercase()) {
        "PICKUP", "PICK_UP", "TAKEN", "TAKE" -> FlagAction.PICKUP
        "DROP", "DROPPED" -> FlagAction.DROP
        "CAPTURE", "CAPTURED" -> FlagAction.CAPTURE
        "RETURN", "RETURNED" -> FlagAction.RETURN
        else -> null
    }
}

private fun boolIfPresent(target: Any?, names: List<String>): Boolean? {
    if (target == null) return null
    val method = findMethod(target, names) ?: return null
    return when (val value = invoke(method, target)) {
        is Boolean -> value
        else -> null
    }
}

private fun intOf(target: Any, names: List<String>): Int = when (val value = callOf(target, names)) {
    is Number -> value.toInt()
    else -> 0
}

private fun stringOf(target: Any?, names: List<String>): String? = callOf(target, names) as? String

private fun findMethod(target: Any, names: List<String>): Method? {
    val methods = target.javaClass.methods
    return names.firstNotNullOfOrNull { name ->
        methods.firstOrNull { it.name == name && it.parameterCount == 0 }
    }
}

private fun invoke(method: Method, target: Any): Any? = try {
    method.invoke(target)
} catch (_: IllegalAccessException) {
    null
} catch (_: InvocationTargetException) {
    null
}
