package com.example.arenaannouncer

internal data class KillFacts(
    val firstBlood: Boolean,
    val multiKill: Int,
    val killerStreak: Int,
    val shutdown: Boolean,
    val killerBot: Boolean,
    val victimBot: Boolean,
)

internal data class KillCallout(
    val primary: Cue,
    val also: List<Cue>,
)

internal data class MatchEndFacts(
    val abandoned: Boolean,
    val winner: Boolean,
    val champion: Boolean,
)

/**
 * A bot shooter never hears the hit beep. [AnnouncerSettings.announceBotKills]
 * does not change that: the beep is for the person who fired.
 */
internal fun selectHit(shooterBot: Boolean, settings: AnnouncerSettings): Boolean =
    settings.enabled && !shooterBot && settings.cue(Cue.HIT).enabled

/**
 * Title order is first blood, then the multi-kill rung, then shutdown, then the
 * streak rung. The first enabled cue is the primary. The rest are announced with it.
 * The voice queue plays that list in priority order instead of stacking titles.
 * Bot-versus-bot stays quiet unless [AnnouncerSettings.announceBotKills] is on.
 * A human killer or a human victim is announced.
 */
internal fun selectKill(facts: KillFacts, settings: AnnouncerSettings): KillCallout? {
    if (!settings.enabled) return null
    if (!killInvolvesHuman(facts, settings.announceBotKills)) return null
    val enabled = orderedKillCues(facts).filter { settings.cue(it).enabled }
    val primary = enabled.firstOrNull() ?: return null
    return KillCallout(primary, enabled.drop(1))
}

internal fun selectKillCues(facts: KillFacts, settings: AnnouncerSettings): List<Cue> {
    val callout = selectKill(facts, settings) ?: return emptyList()
    return listOf(callout.primary) + callout.also
}

internal fun orderedKillCues(facts: KillFacts): List<Cue> = buildList {
    if (facts.firstBlood) add(Cue.FIRST_BLOOD)
    multiCue(facts.multiKill)?.let { add(it) }
    if (facts.shutdown) add(Cue.SHUTDOWN)
    streakCue(facts.killerStreak)?.let { add(it) }
}

internal fun killInvolvesHuman(facts: KillFacts, announceBotKills: Boolean): Boolean =
    announceBotKills || !facts.killerBot || !facts.victimBot

internal fun selectMatchStart(settings: AnnouncerSettings): Cue? =
    Cue.MATCH_START.takeIf { settings.enabled && settings.cue(it).enabled }

/**
 * An abandoned match stays quiet. A winning team is announced ahead of a
 * champion when both are set. No winner and no champion is a draw.
 */
internal fun selectMatchEnd(facts: MatchEndFacts, settings: AnnouncerSettings): Cue? {
    if (!settings.enabled || facts.abandoned) return null
    val cue = when {
        facts.winner -> Cue.MATCH_VICTORY
        facts.champion -> Cue.MATCH_CHAMPION
        else -> Cue.MATCH_DRAW
    }
    return cue.takeIf { settings.cue(it).enabled }
}

/**
 * A timed-out return has no actor and is still announced. A bot actor is
 * skipped unless bot callouts are on.
 */
internal fun selectFlag(
    action: FlagAction?,
    actorPresent: Boolean,
    actorBot: Boolean,
    settings: AnnouncerSettings,
): Cue? {
    if (!settings.enabled || action == null) return null
    if (actorPresent && actorBot && !settings.announceBotKills) return null
    val cue = when (action) {
        FlagAction.PICKUP -> Cue.FLAG_TAKEN
        FlagAction.DROP -> Cue.FLAG_DROPPED
        FlagAction.CAPTURE -> Cue.FLAG_CAPTURE
        FlagAction.RETURN -> Cue.FLAG_RETURNED
    }
    return cue.takeIf { settings.cue(it).enabled }
}
