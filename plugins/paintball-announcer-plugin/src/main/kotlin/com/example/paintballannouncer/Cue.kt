package com.example.paintballannouncer

/**
 * One announcer line. Ids are the `config.yml` keys and the `/pbannouncer test` names.
 * [HIT] is a sound for the shooter only. Everything else is a short title.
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

/** Capture-the-flag actions from `PaintballFlagEvent.Action`. */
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
