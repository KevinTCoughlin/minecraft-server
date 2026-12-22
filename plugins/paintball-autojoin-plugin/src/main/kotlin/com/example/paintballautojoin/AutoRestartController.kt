package com.example.paintballautojoin

internal fun interface ScheduledTask {
    fun cancel()
}

internal fun interface DelayScheduler {
    fun runLater(delayTicks: Long, task: () -> Unit): ScheduledTask
}

/**
 * Polls the arena and owns the single delayed `/pb start`. [poll] is what the
 * plugin timer calls. [onReload] drops a pending start and reads the new
 * config. [cancelAll] is plugin disable.
 */
internal class AutoRestartController(
    private val settings: () -> AutoJoinSettings,
    private val snapshot: () -> ArenaSnapshot,
    private val scheduler: DelayScheduler,
    private val startMatch: (String, ArenaSnapshot) -> Unit,
) {
    internal var matchSeen: Boolean = false
        private set

    private var countdown: ScheduledTask? = null

    val countdownActive: Boolean
        get() = countdown != null

    fun poll() {
        val snap = snapshot()
        matchSeen = nextMatchSeen(matchSeen, snap)
        apply(planRestart(settings(), snap, matchSeen, countdownActive, firing = false), snap)
    }

    fun onReload() {
        cancelCountdown()
        poll()
    }

    fun cancelAll() {
        cancelCountdown()
        matchSeen = false
    }

    private fun apply(plan: RestartPlan, snap: ArenaSnapshot) {
        when (plan) {
            RestartPlan.Idle, RestartPlan.Keep -> Unit
            RestartPlan.Cancel -> cancelCountdown()
            is RestartPlan.Schedule -> schedule(plan.delayTicks)
            is RestartPlan.Start -> {
                cancelCountdown()
                startMatch(plan.command, snap)
            }
        }
    }

    private fun schedule(delayTicks: Long) {
        if (countdown != null) return
        countdown = scheduler.runLater(delayTicks) {
            countdown = null
            fire()
        }
    }

    private fun fire() {
        val snap = snapshot()
        matchSeen = nextMatchSeen(matchSeen, snap)
        apply(planRestart(settings(), snap, matchSeen, countdownActive = false, firing = true), snap)
    }

    private fun cancelCountdown() {
        countdown?.cancel()
        countdown = null
    }
}
