package com.mawj.tomatolog

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
