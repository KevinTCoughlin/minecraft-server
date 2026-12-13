package com.example.paintballautojoin

import org.junit.jupiter.api.Test
import kotlin.test.assertEquals

class AutoJoinPlannerTest {
    private val settings = AutoJoinSettings.defaults
    private val steve = PlayerView(
        online = true,
        name = "Steve",
        arenaWorldLoaded = true,
        currentWorld = "lasertag-test",
    )

    @Test
    fun `login flow joins then starts when the player lands in the arena`() {
        assertEquals(LoginPlan.ScheduleJoin(70L), planLogin(settings, hasSkipPermission = false))
        assertEquals(
            Step1Plan.Join(command = "pb join lasertag", checkDelayTicks = 20L),
            planStep1(settings, steve),
        )
        assertEquals(
            Step2Plan.Start(
                command = "pb start lasertag",
                temporaryPermission = START_PERMISSION,
                info = "Auto-joined Steve to lasertag",
            ),
            planStep2(settings, steve, firstTry = true),
        )
    }

    @Test
    fun `disabled or skipped players are not scheduled`() {
        val disabled = settings.copy(enabled = false)

        assertEquals(LoginPlan.Ignore, planLogin(disabled, hasSkipPermission = false))
        assertEquals(LoginPlan.Ignore, planLogin(settings, hasSkipPermission = true))
        assertEquals(LoginPlan.Ignore, planLogin(disabled, hasSkipPermission = true))
    }

    @Test
    fun `login delay comes from config`() {
        val slower = settings.copy(joinDelayTicks = 120L)

        assertEquals(LoginPlan.ScheduleJoin(120L), planLogin(slower, hasSkipPermission = false))
    }

    @Test
    fun `missing player, offline player, or a disabled plugin aborts step one`() {
        val offline = steve.copy(online = false)

        assertEquals(Step1Plan.Abort, planStep1(settings, player = null))
        assertEquals(Step1Plan.Abort, planStep1(settings, offline))
        assertEquals(Step1Plan.Abort, planStep1(settings.copy(enabled = false), steve))
    }

    @Test
    fun `an unloaded arena world does not run pb join`() {
        val unloaded = steve.copy(arenaWorldLoaded = false)

        assertEquals(
            Step1Plan.MissingWorld("World lasertag-test is not loaded; not auto-joining Steve"),
            planStep1(settings, unloaded),
        )
    }

    @Test
    fun `disabled wins over an unloaded world`() {
        assertEquals(
            Step1Plan.Abort,
            planStep1(settings.copy(enabled = false), steve.copy(arenaWorldLoaded = false)),
        )
    }

    @Test
    fun `a custom arena is joined and then started after the configured pause`() {
        val custom = settings.copy(arena = "warehouse", world = "warehouse-world", startDelayTicks = 40L)
        val player = steve.copy(currentWorld = "warehouse-world")

        assertEquals(
            Step1Plan.Join(command = "pb join warehouse", checkDelayTicks = 40L),
            planStep1(custom, player),
        )
        assertEquals(
            Step2Plan.Start(
                command = "pb start warehouse",
                temporaryPermission = "paintball.start",
                info = "Auto-joined Steve to warehouse",
            ),
            planStep2(custom, player, firstTry = true),
        )
    }

    @Test
    fun `the first miss falls back to multiverse and retries once`() {
        val elsewhere = steve.copy(currentWorld = "world")

        assertEquals(
            Step2Plan.Fallback(
                warning = "Steve not in lasertag-test after /pb join; using /mv tp then retrying",
                consoleCommand = "mv tp Steve lasertag-test",
                retryDelayTicks = 20L,
            ),
            planStep2(settings, elsewhere, firstTry = true),
        )
    }

    @Test
    fun `the second miss gives up`() {
        val elsewhere = steve.copy(currentWorld = "world", arenaWorldLoaded = false)

        assertEquals(
            Step2Plan.GiveUp("Steve still not in lasertag-test; giving up"),
            planStep2(settings, elsewhere, firstTry = false),
        )
    }

    @Test
    fun `world names are compared exactly`() {
        val differentCase = steve.copy(currentWorld = "Lasertag-test")

        assertEquals(
            Step2Plan.Fallback(
                warning = "Steve not in lasertag-test after /pb join; using /mv tp then retrying",
                consoleCommand = "mv tp Steve lasertag-test",
                retryDelayTicks = FALLBACK_RETRY_TICKS,
            ),
            planStep2(settings, differentCase, firstTry = true),
        )
    }

    @Test
    fun `auto-start off joins without starting or announcing`() {
        val joined = planStep2(settings.copy(autoStart = false), steve, firstTry = true)

        assertEquals(Step2Plan.JoinedWithoutStart, joined)
    }

    @Test
    fun `step two aborts when the player is gone or the plugin was turned off`() {
        assertEquals(Step2Plan.Abort, planStep2(settings, player = null, firstTry = true))
        assertEquals(Step2Plan.Abort, planStep2(settings, steve.copy(online = false), firstTry = true))
        assertEquals(
            Step2Plan.Abort,
            planStep2(settings.copy(enabled = false), steve, firstTry = false),
        )
    }
}
