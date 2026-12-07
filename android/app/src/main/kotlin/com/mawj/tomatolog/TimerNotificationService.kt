package com.mawj.tomatolog

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.text.format.DateUtils
import android.util.Base64
import org.json.JSONArray

class TimerNotificationService : Service() {
    private var activeTimer: ActiveTimer? = null
    private var completionPosted = false
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Persisted state wins over redelivered SHOW/alarm/button snapshots.
        activeTimer = readTimer(this)
        when (intent?.action) {
            actionShow -> intent.timerNotification()?.let { requested ->
                val current = activeTimer
                if (current != null && (flags and (START_FLAG_REDELIVERY or START_FLAG_RETRY)) != 0) {
                    startTimer(current, announceTransition = false)
                    return@let
                }
                val timer = requested.copy(
                    sessionId = requested.sessionId.ifBlank {
                        current?.notification?.sessionId ?: "legacy:${System.currentTimeMillis()}"
                    },
                )
                if (isTimerSnapshotEnded(this, timer.sessionId, timer.snapshotAtMillis) ||
                    !acceptTimerSnapshot(current, timer, getTimerActions(this).any {
                        it[extraSessionId] == timer.sessionId
                    })
                ) {
                    current?.let { startTimer(it, announceTransition = false) } ?: stopSelf()
                } else {
                    val now = System.currentTimeMillis()
                    val sameSession = current?.notification?.sessionId == timer.sessionId
                    val keepPaused = sameSession && timer.paused && current?.notification?.paused == true
                    startTimer(
                        ActiveTimer(
                            notification = timer,
                            timeBaseWallClock = if (keepPaused) current!!.timeBaseWallClock else
                                timer.timeBaseMillis ?: timerTimeBase(
                                    now, timer.remainingSeconds, timer.countUp, timer.elapsedSeconds,
                                ),
                            pausedAtMillis = if (keepPaused) current!!.pausedAtMillis else
                                if (timer.paused) timer.snapshotAtMillis.takeIf { it > 0L } ?: now else 0L,
                            revision = nextTimerActionId(now, current?.revision ?: 0L),
                            lastActionAtMillis = if (sameSession) current!!.lastActionAtMillis else 0L,
                        ),
                        intent.getBooleanExtra(extraAnnounceTransition, true),
                    )
                }
            }
            pauseTimerAction -> applyPause(intent)
            actionAlarm -> {
                val current = activeTimer
                if (current != null && current.matches(intent) &&
                    !current.notification.paused && current.timeBaseWallClock <= System.currentTimeMillis()
                ) startTimer(current, true)
                else current?.let { startTimer(it, false) } ?: stopSelf()
            }
            actionComplete -> {
                clearTimerActions(this)
                activeTimer?.notification?.let(::finishTimer) ?: stopSelf()
            }
            else -> activeTimer?.let { startTimer(it, false) } ?: stopSelf()
        }
        return START_REDELIVER_INTENT
    }

    private fun ActiveTimer.matches(intent: Intent) =
        notification.sessionId == intent.getStringExtra(extraSessionId) &&
            revision == intent.getLongExtra(extraRevision, -1L)

    private fun applyPause(intent: Intent) {
        val current = activeTimer ?: intent.activeTimer()?.takeUnless {
            isTimerSnapshotEnded(this, it.notification.sessionId, it.notification.snapshotAtMillis)
        } ?: run { stopSelf(); return }
        val paused = intent.getBooleanExtra(extraTargetPaused, current.notification.paused)
        if (!current.acceptsPause(intent.getStringExtra(extraSessionId),
                intent.getLongExtra(extraRevision, -1L), paused)) {
            startTimer(current, false)
            return
        }
        val now = System.currentTimeMillis()
        val advanced = current.advanceTo(now)
        if (advanced.isCompleteAt(now)) {
            finishTimer(advanced.notification)
            return
        }
        val updated = advanced.withPause(paused, now).copy(
            revision = nextTimerActionId(now, current.revision),
            lastActionAtMillis = now,
        )
        if (!persistTimer(this, updated, TimerAction(
                nextTimerActionId(now, preferences(this).getLong("lastActionId", 0L)),
                now, paused, updated.notification.sessionId,
            ))) return
        startTimer(updated, false)
        timerActionsChanged?.invoke()
    }

    override fun onDestroy() {
        releaseWakeLock()
        activeTimer = null
        super.onDestroy()
    }

    @SuppressLint("MissingPermission")
    private fun startTimer(requested: ActiveTimer, announceTransition: Boolean) {
        ensureChannels(this)
        val now = System.currentTimeMillis()
        val advanced = requested.advanceTo(now)
        if (advanced.isCompleteAt(now)) {
            finishTimer(advanced.notification)
            return
        }
        val active = if (advanced.notification != requested.notification) advanced.copy(
            revision = nextTimerActionId(now, requested.revision),
        ) else advanced
        if (announceTransition && !active.notification.paused) {
            (activeTimer ?: requested).notification.let {
                postPhaseTransition(this, it, active.notification)
            }
        }
        if (!persistTimer(this, active)) return
        completionPosted = false
        activeTimer = active
        releaseWakeLock()
        if (!active.notification.countUp && !active.notification.paused) acquireWakeLock(active)
        scheduleCompletion(this, active)
        val displayTimer = active.displayAt(now)
        FloatingTimerService.updateIfVisible(
            this, displayTimer.displayCategory, displayTimer.remainingSeconds,
            displayTimer.color, displayTimer.icon, displayTimer.countUp,
            displayTimer.elapsedSeconds, displayTimer.paused,
            displayTimer.sessionId, active.timeBaseWallClock,
        )
        val notification = buildTimerNotification(displayTimer, active)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                timerNotificationId,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(timerNotificationId, notification)
        }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun buildTimerNotification(
        timer: TimerNotification,
        active: ActiveTimer,
    ): Notification {
        val timeBaseWallClock = active.timeBaseWallClock
        val contentIntent =
            PendingIntent.getActivity(
                this,
                0,
                timerActivityIntent(this),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val stopIntent =
            PendingIntent.getActivity(
                this,
                1,
                timerActivityIntent(this, stopTimerAction),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val pauseIntent =
            PendingIntent.getService(
                this,
                4,
                Intent(this, TimerNotificationService::class.java).apply {
                    action = pauseTimerAction
                    // Distinct identities keep old/double-tapped buttons immutable.
                    data = Uri.parse("tomatolog://timer/${Uri.encode(timer.sessionId)}/${active.revision}")
                    putActiveTimer(active)
                    putExtra(extraTargetPaused, !timer.paused)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val builder = notificationBuilder(timerChannelId)
        setTimerIcons(builder, timer)
        builder
            .setContentTitle(timer.displayCategory)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setColor(timer.color)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(
                        this,
                        if (timer.paused) android.R.drawable.ic_media_play else android.R.drawable.ic_media_pause,
                    ),
                    if (timer.paused) "继续" else "暂停",
                    pauseIntent,
                ).build(),
            )
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                    "停止",
                    stopIntent,
                ).build(),
            ).extras
            .putBoolean("android.requestPromotedOngoing", true)

        if (timer.paused) {
            val seconds = if (timer.countUp) timer.elapsedSeconds else timer.remainingSeconds
            builder.setContentText("已暂停 · ${DateUtils.formatElapsedTime(seconds.coerceAtLeast(0).toLong())}")
        } else if (timer.countUp) {
            builder.setContentText("正计时 · 手动结束").setProgress(0, 0, true)
        } else {
            builder.setTimeoutAfter((timeBaseWallClock - System.currentTimeMillis()).coerceAtLeast(0L))
        }
        builder
            .setWhen(timeBaseWallClock)
            .setShowWhen(!timer.paused)
            .setUsesChronometer(!timer.paused)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            builder.setChronometerCountDown(!timer.countUp)
        }
        return builder.build()
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun finishTimer(timer: TimerNotification) {
        if (timer.countUp) {
            cancel(this)
            return
        }
        if (completionPosted) return
        completionPosted = true
        activeTimer = null
        endNativeTimer(this, timer.sessionId)
        releaseWakeLock()
        cancelScheduledCompletion(this)
        stopForeground(STOP_FOREGROUND_REMOVE)
        notificationManager().cancel(timerNotificationId)
        ensureChannels(this)
        val contentIntent =
            PendingIntent.getActivity(
                this,
                2,
                timerActivityIntent(this),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val builder = notificationBuilder(completionChannelId)
        setTimerIcons(builder, timer)
        builder
            .setContentTitle(
                if (timer.phase == "longInterval") "长休息结束 · 专注完成" else "专注完成",
            )
            .setContentText("${timer.category} · 全部循环已完成")
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM)
            .setPriority(Notification.PRIORITY_HIGH)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            builder
                .setSound(completionSoundUri(this))
                .setVibrate(completionVibrationPattern)
        }
        notificationManager().notify(completionNotificationId, builder.build())
        FloatingTimerService.hide(this)
        stopSelf()
    }

    private fun notificationBuilder(channelId: String) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            Notification.Builder(this)
        }

    private fun notificationManager() =
        getSystemService(NOTIFICATION_SERVICE) as NotificationManager

    @SuppressLint("WakelockTimeout")
    private fun acquireWakeLock(active: ActiveTimer) {
        val lock =
            wakeLock ?: (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:focus_timer")
                .also {
                    it.setReferenceCounted(false)
                    wakeLock = it
                }
        if (!lock.isHeld) {
            val timeout =
                (active.timeBaseWallClock - System.currentTimeMillis())
                    .coerceAtLeast(0L) + 60_000L
            lock.acquire(timeout)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
    }

    companion object {
        private const val timerNotificationId = 25
        private const val completionNotificationId = 26
        private const val completionTestNotificationId = 28
        private const val goalReminderNotificationId = 30
        private const val timerChannelId = "focus_timer"
        const val completionChannelId = "timer_complete_v3"
        private const val actionShow = "com.mawj.tomatolog.SHOW_TIMER"
        private const val actionComplete = "com.mawj.tomatolog.COMPLETE_TIMER"
        private const val actionAlarm = "com.mawj.tomatolog.TIMER_ALARM"
        private const val stopTimerAction = "com.mawj.tomatolog.STOP_TIMER"
        internal const val pauseTimerAction = "com.mawj.tomatolog.PAUSE_TIMER"
        internal const val openTimerAction = "com.mawj.tomatolog.OPEN_TIMER"
        private const val extraCategory = "category"
        private const val extraRemaining = "remaining"
        private const val extraColor = "color"
        private const val extraIcon = "icon"
        private const val extraTimeBase = "timeBaseMillis"
        private const val extraSessionId = "sessionId"
        private const val extraSnapshotAt = "snapshotAtMillis"
        private const val extraRevision = "revision"
        private const val extraPausedAt = "pausedAtMillis"
        private const val extraLastActionAt = "lastActionAtMillis"
        private const val extraTargetPaused = "targetPaused"
        internal var timerActionsChanged: (() -> Unit)? = null
        private const val extraCountUp = "countUp"
        private const val extraPaused = "paused"
        private const val extraElapsedSeconds = "elapsedSeconds"
        private const val extraAnnounceTransition = "announceTransition"
        private const val extraIsInterval = "isInterval"
        private const val extraPhase = "phase"
        private const val extraCurrentCycle = "currentCycle"
        private const val extraCycleCount = "cycleCount"
        private const val extraCurrentGroup = "currentGroup"
        private const val extraGroupCount = "groupCount"
        private const val extraFocusSeconds = "focusSeconds"
        private const val extraIntervalSeconds = "intervalSeconds"
        private const val extraLongIntervalSeconds = "longIntervalSeconds"
        private const val completionAlarmRequest = 27
        private const val transitionNotificationId = 29
        private val completionVibrationPattern = longArrayOf(0, 300, 180, 500)

        private fun timerActivityIntent(context: Context, action: String = openTimerAction) =
            Intent(context, MainActivity::class.java).apply {
                this.action = action
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }

        private fun setTimerIcons(builder: Notification.Builder, timer: TimerNotification) {
            val bitmap = timer.icon?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && bitmap != null) {
                builder
                    .setSmallIcon(Icon.createWithBitmap(bitmap))
                    .setLargeIcon(Icon.createWithBitmap(bitmap).setTint(timer.color))
            } else {
                builder.setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            }
        }

        private fun preferences(context: Context) =
            context.getSharedPreferences("native_timer", Context.MODE_PRIVATE)

        internal fun isTimerSnapshotEnded(context: Context, sessionId: String?, snapshotAtMillis: Long): Boolean {
            val preferences = preferences(context)
            return (!sessionId.isNullOrEmpty() && sessionId == preferences.getString("endedSessionId", null)) ||
                snapshotAtMillis < preferences.getLong("cancelledAtMillis", -1L)
        }

        @Synchronized
        internal fun readTimer(context: Context): ActiveTimer? {
            val preferences = preferences(context)
            val saved = preferences.getString("timerIntent", null) ?: return null
            return runCatching {
                Intent.parseUri(saved, Intent.URI_INTENT_SCHEME).apply {
                    preferences.getString(extraIcon, null)?.let {
                        putExtra(extraIcon, Base64.decode(it, Base64.NO_WRAP))
                    }
                }.activeTimer()
            }.getOrNull()
        }

        @Synchronized
        private fun persistTimer(context: Context, active: ActiveTimer, action: TimerAction? = null): Boolean {
            val preferences = preferences(context)
            val intent = Intent().apply { putActiveTimer(active); removeExtra(extraIcon) }
            val edit = preferences.edit().putString("timerIntent", intent.toUri(Intent.URI_INTENT_SCHEME))
                .putString(extraIcon, active.notification.icon?.let { Base64.encodeToString(it, Base64.NO_WRAP) })
            if (action != null) {
                edit.putLong("lastActionId", action.id).putString(
                    "actions", JSONArray((readTimerActions(context) + action).map { it.toMap() }).toString(),
                )
            }
            return edit.commit()
        }

        private fun readTimerActions(context: Context): List<TimerAction> = runCatching {
            val actions = JSONArray(preferences(context).getString("actions", "[]"))
            (0 until actions.length()).map { index ->
                val action = actions.getJSONObject(index)
                TimerAction(action.getLong("id"), action.getLong("atMillis"),
                    action.getBoolean(extraPaused), action.getString(extraSessionId))
            }
        }.getOrElse { throw IllegalStateException("Invalid native timer action journal", it) }

        @Synchronized
        fun getTimerActions(context: Context): List<Map<String, Any>> =
            readTimerActions(context).map { it.toMap() }

        @Synchronized
        fun getTimerActionBatch(context: Context): Map<String, Any> {
            // Service actions and channel reads run on the main loop; capture before reading.
            val readAtMillis = System.currentTimeMillis()
            return mapOf("actions" to getTimerActions(context), "readAtMillis" to readAtMillis)
        }

        @Synchronized
        fun ackTimerActions(context: Context, throughId: Long) {
            check(preferences(context).edit().putString(
                "actions", JSONArray(timerActionsAfter(readTimerActions(context), throughId).map { it.toMap() }).toString(),
            ).commit()) { "Native timer action acknowledgement failed" }
        }

        @Synchronized
        private fun clearTimerActions(context: Context) {
            check(preferences(context).edit().remove("actions").commit()) {
                "Native timer action cleanup failed"
            }
        }

        @Synchronized
        private fun endNativeTimer(context: Context, sessionId: String?, clearActions: Boolean = false) {
            val edit = preferences(context).edit().remove("timerIntent").remove(extraIcon)
                .putString("endedSessionId", sessionId).putLong("cancelledAtMillis", System.currentTimeMillis())
            if (clearActions) edit.remove("actions")
            check(edit.commit()) { "Native timer completion persistence failed" }
        }

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            // Channels created by older builds are stuck at low importance and
            // private lock screen visibility, and importance can only be raised
            // by deleting and recreating. Do it once per install.
            val prefs = context.getSharedPreferences("app_permissions", Context.MODE_PRIVATE)
            if (!prefs.getBoolean("channel_defaults_public", false)) {
                manager.deleteNotificationChannel(completionChannelId)
                prefs.edit().putBoolean("channel_defaults_public", true).apply()
            }
            manager.createNotificationChannels(
                listOf(
                    NotificationChannel(
                        timerChannelId,
                        "专注计时",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = "显示当前专注分类和计时"
                        lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    },
                    NotificationChannel(
                        completionChannelId,
                        "计时完成",
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "倒计时结束时播放应用内置提示音并震动"
                        enableVibration(true)
                        vibrationPattern = completionVibrationPattern
                        lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                        setShowBadge(true)
                        setSound(
                            completionSoundUri(context),
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build(),
                        )
                    },
                ),
            )
        }

        /** Whether ColorOS style notification toggles (banner / lock screen) are on. */
        fun notificationChannelState(context: Context): Map<String, Boolean> {
            val miui =
                listOf(Build.MANUFACTURER, Build.BRAND).any {
                    it.equals("xiaomi", true) || it.equals("redmi", true) ||
                        it.equals("poco", true)
                }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                return mapOf(
                    "channelHigh" to true,
                    "lockscreenVisible" to true,
                    "miui" to miui,
                )
            }
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = manager.getNotificationChannel(completionChannelId)
            return mapOf(
                "channelHigh" to
                    ((channel?.importance ?: -1) >= NotificationManager.IMPORTANCE_HIGH),
                "lockscreenVisible" to
                    ((channel?.lockscreenVisibility ?: Notification.VISIBILITY_PRIVATE) ==
                        Notification.VISIBILITY_PUBLIC),
                "miui" to miui,
            )
        }

        private fun completionSoundUri(context: Context): Uri =
            Uri.parse(
                "${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/${R.raw.ding}",
            )

        fun showCompletionTest(context: Context) {
            ensureChannels(context)
            val builder =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, completionChannelId)
                } else {
                    Notification.Builder(context)
                        .setSound(completionSoundUri(context))
                        .setVibrate(completionVibrationPattern)
                }
            builder
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("声音和震动测试")
                .setContentText("如果听到提示音并感到震动，提醒设置已经生效")
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_ALARM)
                .setPriority(Notification.PRIORITY_HIGH)
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(completionTestNotificationId, builder.build())
        }

        fun showReminder(context: Context, title: String, body: String) {
            ensureChannels(context)
            val builder =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, completionChannelId)
                } else {
                    Notification.Builder(context)
                        .setSound(completionSoundUri(context))
                        .setVibrate(completionVibrationPattern)
                }
            val openApp = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(
                context,
                goalReminderNotificationId,
                openApp,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            builder
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setContentIntent(pending)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_REMINDER)
                .setPriority(Notification.PRIORITY_DEFAULT)
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(goalReminderNotificationId, builder.build())
        }

        fun show(
            context: Context,
            timer: TimerNotification,
            announceTransition: Boolean = true,
        ) {
            val intent =
                Intent(context, TimerNotificationService::class.java).apply {
                    action = actionShow
                    putTimerNotification(timer)
                    putExtra(extraAnnounceTransition, announceTransition)
                }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun cancel(context: Context) {
            val sessionId = readTimer(context)?.notification?.sessionId
            endNativeTimer(context, sessionId, clearActions = true)
            cancelScheduledCompletion(context)
            FloatingTimerService.hide(context)
            context.stopService(Intent(context, TimerNotificationService::class.java))
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .cancel(timerNotificationId)
        }

        fun complete(context: Context) {
            context.startService(
                Intent(context, TimerNotificationService::class.java).apply {
                    action = actionComplete
                },
            )
        }

        internal fun completeFromAlarm(context: Context, alarmIntent: Intent) {
            val current = readTimer(context) ?: return
            if (current.notification.paused || current.notification.countUp ||
                current.notification.sessionId != alarmIntent.getStringExtra(extraSessionId) ||
                current.revision != alarmIntent.getLongExtra(extraRevision, -1L)
            ) return
            val intent = Intent(context, TimerNotificationService::class.java).apply {
                action = actionAlarm
                putActiveTimer(current)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else context.startService(intent)
        }

        @Suppress("DEPRECATION")
        private fun postPhaseTransition(
            context: Context,
            from: TimerNotification,
            to: TimerNotification?,
        ) {
            if (from.countUp || from.paused || to?.countUp == true || to?.paused == true || from.phase == to?.phase) return
            val title = when {
                from.phase == "running" && to?.phase == "interval" -> "短休息开始"
                from.phase == "interval" && to?.phase == "running" -> "短休息结束"
                from.phase == "running" && to?.phase == "longInterval" -> "长休息开始"
                from.phase == "longInterval" -> "长休息结束"
                else -> return
            }
            ensureChannels(context)
            val builder =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, completionChannelId)
                } else {
                    Notification.Builder(context)
                        .setSound(completionSoundUri(context))
                        .setVibrate(completionVibrationPattern)
                }
            setTimerIcons(builder, from)
            builder
                .setContentTitle(title)
                .setContentText(from.category)
                .setContentIntent(
                    PendingIntent.getActivity(
                        context,
                        3,
                        timerActivityIntent(context),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_ALARM)
                .setPriority(Notification.PRIORITY_HIGH)
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(transitionNotificationId, builder.build())
        }

        private fun scheduleCompletion(context: Context, active: ActiveTimer) {
            if (active.notification.countUp || active.notification.paused) {
                cancelScheduledCompletion(context)
                return
            }
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val operation = completionAlarm(context, active)
            val showIntent =
                PendingIntent.getActivity(
                    context,
                    28,
                    timerActivityIntent(context),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            // setAlarmClock throws once the user revokes exact alarms on API 31+,
            // and an inexact alarm still finishes the timer close enough.
            val exactAllowed =
                Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                    alarmManager.canScheduleExactAlarms()
            runCatching {
                if (exactAllowed) {
                    alarmManager.setAlarmClock(
                        AlarmManager.AlarmClockInfo(active.timeBaseWallClock, showIntent),
                        operation,
                    )
                } else {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        active.timeBaseWallClock,
                        operation,
                    )
                }
            }
        }

        private fun cancelScheduledCompletion(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarmManager.cancel(completionAlarm(context))
        }

        private fun completionAlarm(
            context: Context,
            active: ActiveTimer? = null,
        ): PendingIntent {
            val intent = Intent(context, TimerAlarmReceiver::class.java)
            if (active != null) intent.putActiveTimer(active)
            return PendingIntent.getBroadcast(
                context,
                completionAlarmRequest,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun Intent.putTimerNotification(timer: TimerNotification) {
            putExtra(extraCategory, timer.category)
            putExtra(extraRemaining, timer.remainingSeconds)
            putExtra(extraColor, timer.color)
            putExtra(extraIcon, timer.icon)
            putExtra(extraPhase, timer.phase)
            putExtra(extraIsInterval, timer.phase != "running")
            putExtra(extraCurrentCycle, timer.currentCycle)
            putExtra(extraCycleCount, timer.cycleCount)
            putExtra(extraCurrentGroup, timer.currentGroup)
            putExtra(extraGroupCount, timer.groupCount)
            putExtra(extraFocusSeconds, timer.focusSeconds)
            putExtra(extraIntervalSeconds, timer.intervalSeconds)
            putExtra(extraLongIntervalSeconds, timer.longIntervalSeconds)
            putExtra(extraCountUp, timer.countUp)
            putExtra(extraPaused, timer.paused)
            putExtra(extraElapsedSeconds, timer.elapsedSeconds)
            putExtra(extraSessionId, timer.sessionId)
            timer.timeBaseMillis?.let { putExtra(extraTimeBase, it) }
            putExtra(extraSnapshotAt, timer.snapshotAtMillis)
        }

        private fun Intent.putActiveTimer(active: ActiveTimer) {
            putTimerNotification(active.notification.copy(timeBaseMillis = active.timeBaseWallClock))
            putExtra(extraRevision, active.revision)
            putExtra(extraPausedAt, active.pausedAtMillis)
            putExtra(extraLastActionAt, active.lastActionAtMillis)
        }

        private fun Intent.activeTimer(): ActiveTimer? = timerNotification()?.let {
            ActiveTimer(
                it, getLongExtra(extraTimeBase, 0L), getLongExtra(extraPausedAt, 0L),
                getLongExtra(extraRevision, 0L), getLongExtra(extraLastActionAt, 0L),
            )
        }

        private fun Intent.timerNotification(): TimerNotification? {
            val category = getStringExtra(extraCategory) ?: return null
            return TimerNotification(
                category = category,
                remainingSeconds = getIntExtra(extraRemaining, 0),
                color = getIntExtra(extraColor, 0),
                icon = getByteArrayExtra(extraIcon),
                phase = getStringExtra(extraPhase)
                    ?: if (getBooleanExtra(extraIsInterval, false)) "interval" else "running",
                currentCycle = getIntExtra(extraCurrentCycle, 1),
                cycleCount = getIntExtra(extraCycleCount, 1),
                currentGroup = getIntExtra(extraCurrentGroup, 1),
                groupCount = getIntExtra(extraGroupCount, 1),
                focusSeconds = getIntExtra(extraFocusSeconds, 1),
                intervalSeconds = getIntExtra(extraIntervalSeconds, 1),
                longIntervalSeconds = getIntExtra(extraLongIntervalSeconds, 1),
                countUp = getBooleanExtra(extraCountUp, false),
                elapsedSeconds = getIntExtra(extraElapsedSeconds, 0).coerceAtLeast(0),
                paused = getBooleanExtra(extraPaused, false),
                sessionId = getStringExtra(extraSessionId).orEmpty(),
                timeBaseMillis = if (hasExtra(extraTimeBase)) getLongExtra(extraTimeBase, 0L) else null,
                snapshotAtMillis = getLongExtra(extraSnapshotAt, 0L),
            )
        }
    }
}

class TimerAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        TimerNotificationService.completeFromAlarm(context, intent)
    }
}

data class TimerNotification(
    val category: String,
    val remainingSeconds: Int,
    val color: Int,
    val icon: ByteArray?,
    val phase: String,
    val currentCycle: Int,
    val cycleCount: Int,
    val currentGroup: Int,
    val groupCount: Int,
    val focusSeconds: Int,
    val intervalSeconds: Int,
    val longIntervalSeconds: Int,
    val countUp: Boolean = false,
    val elapsedSeconds: Int = 0,
    val paused: Boolean = false,
    val sessionId: String = "",
    val timeBaseMillis: Long? = null,
    val snapshotAtMillis: Long = 0L,
) {
    val displayCategory: String
        get() =
            if (countUp) category else when (phase) {
                "interval" -> "休息"
                "longInterval" -> "长休息"
                else -> category
            }

    fun nextStage(): TimerNotification? =
        if (countUp || paused) {
            null
        } else if (phase == "interval") {
            copy(
                remainingSeconds = focusSeconds,
                phase = "running",
                currentCycle = currentCycle + 1,
            )
        } else if (phase == "longInterval") {
            if (currentGroup < groupCount) {
                copy(
                    remainingSeconds = focusSeconds,
                    phase = "running",
                    currentCycle = 1,
                    currentGroup = currentGroup + 1,
                )
            } else {
                null
            }
        } else if (currentCycle < cycleCount) {
            if (intervalSeconds > 0) {
                copy(
                    remainingSeconds = intervalSeconds,
                    phase = "interval",
                )
            } else {
                copy(
                    remainingSeconds = focusSeconds,
                    phase = "running",
                    currentCycle = currentCycle + 1,
                )
            }
        } else if (groupCount > 1) {
            if (longIntervalSeconds <= 0) {
                if (currentGroup < groupCount) {
                    copy(
                        remainingSeconds = focusSeconds,
                        phase = "running",
                        currentCycle = 1,
                        currentGroup = currentGroup + 1,
                    )
                } else {
                    null
                }
            } else {
                copy(
                    remainingSeconds = longIntervalSeconds,
                    phase = "longInterval",
                )
            }
        } else {
            null
        }
}

internal fun timerTimeBase(
    nowMillis: Long,
    remainingSeconds: Int,
    countUp: Boolean = false,
    elapsedSeconds: Int = 0,
): Long = nowMillis +
    (if (countUp) -elapsedSeconds.coerceAtLeast(0).toLong() else remainingSeconds.coerceAtLeast(0).toLong()) * 1000L

internal data class ActiveTimer(
    val notification: TimerNotification,
    val timeBaseWallClock: Long,
    val pausedAtMillis: Long = 0L,
    val revision: Long = 0L,
    val lastActionAtMillis: Long = 0L,
) {
    fun displayAt(nowMillis: Long): TimerNotification = when {
        notification.paused -> notification
        notification.countUp -> notification.copy(
            elapsedSeconds = ((nowMillis - timeBaseWallClock) / 1000L)
                .coerceIn(0L, Int.MAX_VALUE.toLong()).toInt(),
        )
        else -> notification.copy(
            remainingSeconds = ((timeBaseWallClock - nowMillis + 999L) / 1000L)
                .coerceIn(0L, Int.MAX_VALUE.toLong()).toInt(),
        )
    }

    fun acceptsPause(sessionId: String?, expectedRevision: Long, paused: Boolean): Boolean =
        notification.sessionId == sessionId && revision == expectedRevision && notification.paused != paused

    fun withPause(paused: Boolean, nowMillis: Long): ActiveTimer {
        if (notification.paused == paused) return this
        val base = if (paused) timeBaseWallClock else timeBaseWallClock +
            (nowMillis - pausedAtMillis).coerceAtLeast(0L)
        return copy(
            notification = displayAt(nowMillis).copy(paused = paused, timeBaseMillis = base),
            timeBaseWallClock = base,
            pausedAtMillis = if (paused) nowMillis else 0L,
        )
    }

    fun advanceTo(nowMillis: Long): ActiveTimer {
        if (notification.countUp || notification.paused) return this
        var active = this
        while (active.timeBaseWallClock <= nowMillis) {
            val next = active.notification.nextStage() ?: break
            val base = active.timeBaseWallClock + next.remainingSeconds.coerceAtLeast(0).toLong() * 1000L
            active = active.copy(notification = next.copy(timeBaseMillis = base), timeBaseWallClock = base)
        }
        return active
    }

    fun isCompleteAt(nowMillis: Long): Boolean = !notification.countUp && !notification.paused &&
        timeBaseWallClock <= nowMillis && notification.nextStage() == null
}

internal fun acceptTimerSnapshot(current: ActiveTimer?, incoming: TimerNotification, hasPendingActions: Boolean): Boolean {
    if (current == null) return true
    if (incoming.snapshotAtMillis < current.notification.snapshotAtMillis) return false
    if (incoming.sessionId != current.notification.sessionId) return true
    return !hasPendingActions &&
        (current.lastActionAtMillis == 0L || incoming.snapshotAtMillis > current.lastActionAtMillis)
}

internal data class TimerAction(val id: Long, val atMillis: Long, val paused: Boolean, val sessionId: String) {
    fun toMap(): Map<String, Any> = mapOf("id" to id, "atMillis" to atMillis, "paused" to paused, "sessionId" to sessionId)
}

internal fun nextTimerActionId(nowMillis: Long, lastId: Long): Long = maxOf(nowMillis, lastId + 1L)

internal fun timerActionsAfter(actions: List<TimerAction>, throughId: Long): List<TimerAction> =
    actions.filter { it.id > throughId }
