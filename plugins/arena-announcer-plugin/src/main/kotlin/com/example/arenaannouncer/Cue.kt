package com.example.arenaannouncer

/**
 * One announcer line. Ids are the `config.yml` keys, the `/announcer test` names,
 * and the sound-pack filenames (`packs/<pack>/<id>.ogg`).
 * [HIT] is a beep and hitmarker for the attacker only. It does not enter the voice queue.
 */
internal enum class Cue(val id: String) {
    HIT("hit"),
    FIRST_BLOOD("first_blood"),
    DOUBLE_KILL("double_kill"),
    TRIPLE_KILL("triple_kill"),
    MULTI_KILL("multi_kill"),
    ULTRA_KILL("ultra_kill"),
    MONSTER_KILL("monster_kill"),
    KILLING_SPREE("killing_spree"),
    RAMPAGE("rampage"),
    DOMINATING("dominating"),
    UNSTOPPABLE("unstoppable"),
    GODLIKE("godlike"),
    SHUTDOWN("shutdown"),
    MATCH_START("match_start"),
    MATCH_VICTORY("match_victory"),
    MATCH_CHAMPION("match_champion"),
    MATCH_DRAW("match_draw"),
    FLAG_TAKEN("flag_taken"),
    FLAG_DROPPED("flag_dropped"),
    FLAG_RETURNED("flag_returned"),
    FLAG_CAPTURE("flag_capture"),
    ;

    companion object {
        fun byId(id: String): Cue? = entries.firstOrNull { it.id == id }
    }
}

/** Higher values play first among cues that are waiting. The cue already playing is left alone. */
internal fun Cue.defaultPriority(): Int = when (this) {
    Cue.MATCH_VICTORY, Cue.MATCH_CHAMPION, Cue.MATCH_DRAW -> 100
    Cue.MATCH_START -> 95
    Cue.FIRST_BLOOD -> 90
    Cue.FLAG_CAPTURE -> 80
    Cue.MONSTER_KILL -> 76
    Cue.ULTRA_KILL -> 74
    Cue.MULTI_KILL -> 72
    Cue.TRIPLE_KILL -> 70
    Cue.DOUBLE_KILL -> 68
    Cue.SHUTDOWN -> 60
    Cue.GODLIKE -> 54
    Cue.UNSTOPPABLE -> 52
    Cue.DOMINATING -> 50
    Cue.RAMPAGE -> 48
    Cue.KILLING_SPREE -> 46
    Cue.FLAG_TAKEN -> 30
    Cue.FLAG_RETURNED -> 28
    Cue.FLAG_DROPPED -> 24
    Cue.HIT -> 0
}

/** Voice lines wait their turn. Hit beeps and hitmarkers play immediately. */
internal fun Cue.defaultQueued(): Boolean = this != Cue.HIT

internal fun Cue.defaultActionbar(): String = if (this == Cue.HIT) "✕" else ""

/** Capture-the-flag actions from a paintball or other flag event. */
internal enum class FlagAction {
    PICKUP,
    DROP,
    CAPTURE,
    RETURN,
}

/** The multi-kill rung for this kill, or null for a single kill. 6 and above is one rung. */
internal fun multiCue(multiKill: Int): Cue? = when {
    multiKill >= 6 -> Cue.MONSTER_KILL
    multiKill == 5 -> Cue.ULTRA_KILL
    multiKill == 4 -> Cue.MULTI_KILL
    multiKill == 3 -> Cue.TRIPLE_KILL
    multiKill == 2 -> Cue.DOUBLE_KILL
    else -> null
}

/**
 * The streak rung reached on this exact kill. Later kills stay quiet until the
 * next rung, so a spree does not reprint on every splat.
 */
internal fun streakCue(killerStreak: Int): Cue? = when (killerStreak) {
    3 -> Cue.KILLING_SPREE
    5 -> Cue.RAMPAGE
    7 -> Cue.DOMINATING
    10 -> Cue.UNSTOPPABLE
    15 -> Cue.GODLIKE
    else -> null
}
