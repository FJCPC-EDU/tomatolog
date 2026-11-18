package com.mawj.tomatolog

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeTimerLogicTest {
    @Test
    fun burnInMovementStaysVisibleAndReversesAtEdges() {
        assertEquals(320, nextBurnInY(currentY = 200, minY = 0, maxY = 600, moveDown = true))
        assertEquals(480, nextBurnInY(currentY = 600, minY = 0, maxY = 600, moveDown = true))
        assertEquals(120, nextBurnInY(currentY = 0, minY = 0, maxY = 600, moveDown = false))
    }

    @Test
    fun zeroLengthBreaksAreSkippedAndFinalFocusCompletes() {
        val focus = timer(phase = "running", cycle = 1, cycles = 2, group = 1, groups = 2)
        val nextCycle = focus.copy(intervalSeconds = 0).nextStage()
        assertEquals("running", nextCycle?.phase)
        assertEquals(2, nextCycle?.currentCycle)

        val nextGroup = focus.copy(currentCycle = 2, longIntervalSeconds = 0).nextStage()
        assertEquals("running", nextGroup?.phase)
        assertEquals(2, nextGroup?.currentGroup)

        val finalLongBreak = focus.copy(currentCycle = 2, currentGroup = 2).nextStage()
        assertEquals("longInterval", finalLongBreak?.phase)
        assertNull(finalLongBreak?.nextStage())
    }

    @Test
    fun countUpIgnoresAllCycleStagesAndKeepsFocusCategory() {
        val focus = timer(phase = "running", cycle = 1, cycles = 3, group = 1, groups = 2)
        assertEquals(false, focus.countUp)
        assertEquals(0, focus.elapsedSeconds)
        for (phase in listOf("running", "interval", "longInterval")) {
            val countUp = focus.copy(
                countUp = true, elapsedSeconds = 7200, remainingSeconds = 0,
                phase = phase,
            )
            assertNull(countUp.nextStage())
            assertEquals("测试", countUp.displayCategory)
        }
    }

    @Test
    fun pausedTimersNeverAdvanceAnyStage() {
        val focus = timer(phase = "running", cycle = 1, cycles = 3, group = 1, groups = 2)
        assertEquals(false, focus.paused)
        for (phase in listOf("running", "interval", "longInterval")) {
            for (countUp in listOf(false, true)) {
                val paused = focus.copy(phase = phase, countUp = countUp, paused = true)
                assertNull(paused.nextStage())
                assertEquals(60, paused.remainingSeconds)
                assertEquals(0, paused.elapsedSeconds)
                assertEquals(1, paused.currentCycle)
                assertEquals(1, paused.currentGroup)
            }
        }
    }

    @Test
    fun timeBasesRestoreElapsedAndKeepCountingPastFocusDuration() {
        val now = 10_000L
        assertEquals(now + 60_000L, timerTimeBase(now, remainingSeconds = 60))
        assertEquals(now, timerTimeBase(now, remainingSeconds = 60, countUp = true))
        val start = timerTimeBase(now, remainingSeconds = 60, countUp = true, elapsedSeconds = 7200)
        assertEquals(7200L, (now - start) / 1000L)
        assertEquals(7217L, (now + 17_000L - start) / 1000L)
        assertEquals(now, timerTimeBase(now, remainingSeconds = 0, countUp = true, elapsedSeconds = -1))
        assertEquals(
            now - Int.MAX_VALUE.toLong() * 1000L,
            timerTimeBase(now, remainingSeconds = 0, countUp = true, elapsedSeconds = Int.MAX_VALUE),
        )
    }

    @Test
    fun explicitPauseRejectsDuplicatesOldButtonsAndOtherSessions() {
        val running = ActiveTimer(timer("running", 1, 2, 1, 2).copy(sessionId = "run"), 60_500L, revision = 10L)
        assertTrue(running.acceptsPause("run", 10L, true))
        val paused = running.withPause(true, 10_100L).copy(revision = 11L)
        assertFalse(paused.acceptsPause("run", 10L, true))
        assertFalse(paused.acceptsPause("run", 11L, true))
        assertFalse(paused.acceptsPause("other", 11L, false))
        val resumed = paused.withPause(false, 20_600L).copy(revision = 12L)
        assertFalse(resumed.acceptsPause("run", 10L, true))
        assertFalse(resumed.acceptsPause("run", 12L, false))
        assertEquals(71_000L, resumed.timeBaseWallClock)
        assertEquals(51, paused.displayAt(90_000L).remainingSeconds)
        assertEquals(51, resumed.displayAt(20_600L).remainingSeconds)
        assertEquals(1, resumed.displayAt(70_999L).remainingSeconds)
    }

    @Test
    fun countUpPauseKeepsItsFractionAndNeedsNoStageOrDeadline() {
        val running = ActiveTimer(timer("running", 1, 2, 1, 2).copy(countUp = true, sessionId = "run"), 1_250L)
        val paused = running.withPause(true, 3_800L)
        assertEquals(2, paused.notification.elapsedSeconds)
        assertEquals(2, paused.displayAt(90_000L).elapsedSeconds)
        assertEquals(paused, paused.advanceTo(90_000L))
        assertFalse(paused.isCompleteAt(90_000L))
        val resumed = paused.withPause(false, 8_300L)
        assertEquals(5_750L, resumed.timeBaseWallClock)
        assertEquals(3, resumed.displayAt(8_750L).elapsedSeconds)
        assertFalse(resumed.isCompleteAt(Long.MAX_VALUE / 2))
    }

    @Test
    fun nativeStagesKeepRunIdentityAndOriginalEpochWhenAlarmIsLate() {
        val focus = timer("running", 1, 2, 1, 2).copy(sessionId = "run", timeBaseMillis = 10_000L)
        assertEquals("run", focus.nextStage()?.sessionId)
        val active = ActiveTimer(focus, 10_000L)
        val interval = active.advanceTo(15_123L)
        assertEquals("interval", interval.notification.phase)
        assertEquals("run", interval.notification.sessionId)
        assertEquals(20_000L, interval.timeBaseWallClock)
        val longBreak = active.advanceTo(85_123L)
        assertEquals("longInterval", longBreak.notification.phase)
        assertEquals(100_000L, longBreak.timeBaseWallClock)
        assertEquals("run", longBreak.notification.sessionId)
        assertTrue(active.advanceTo(1_000_000L).isCompleteAt(1_000_000L))
    }

    @Test
    fun pendingActionsAndOlderIconSnapshotsNeverOverwriteNativePause() {
        val current = ActiveTimer(timer("running", 1, 2, 1, 2).copy(
            sessionId = "run", paused = true, snapshotAtMillis = 100L,
        ), 60_000L, pausedAtMillis = 200L, lastActionAtMillis = 200L)
        val stale = current.notification.copy(paused = false, snapshotAtMillis = 199L)
        assertFalse(acceptTimerSnapshot(current, stale, false))
        val fresh = stale.copy(snapshotAtMillis = 201L)
        assertFalse(acceptTimerSnapshot(current, fresh, true))
        assertTrue(acceptTimerSnapshot(current, fresh, false))
        assertFalse(acceptTimerSnapshot(current, fresh.copy(sessionId = "old", snapshotAtMillis = 99L), false))
        assertTrue(acceptTimerSnapshot(current, fresh.copy(sessionId = "new"), true))
    }

    @Test
    fun actionIdsStayMonotonicAndAckKeepsEventsAppendedAfterTheRead() {
        val first = TimerAction(nextTimerActionId(100L, 0L), 100L, true, "run")
        val second = TimerAction(nextTimerActionId(100L, first.id), 100L, false, "run")
        val third = TimerAction(nextTimerActionId(50L, second.id), 50L, true, "run")
        assertEquals(listOf(100L, 101L, 102L), listOf(first.id, second.id, third.id))
        val journal = listOf(first, second, third)
        assertEquals(listOf(third), timerActionsAfter(journal, second.id))
        assertEquals(3, journal.size) // Reading/filtering has no consumption side effect.
        assertEquals(setOf("id", "atMillis", "paused", "sessionId"), first.toMap().keys)
    }

    private fun timer(
        phase: String,
        cycle: Int,
        cycles: Int,
        group: Int,
        groups: Int,
    ) = TimerNotification(
        category = "测试",
        remainingSeconds = 60,
        color = 0,
        icon = null,
        phase = phase,
        currentCycle = cycle,
        cycleCount = cycles,
        currentGroup = group,
        groupCount = groups,
        focusSeconds = 60,
        intervalSeconds = 10,
        longIntervalSeconds = 20,
    )
}
