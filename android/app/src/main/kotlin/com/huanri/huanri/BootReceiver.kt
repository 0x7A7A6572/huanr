package com.huanri.huanri

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.io.File

/**
 * 开机自启：仅在全局开关打开、且存在监控配置时拉起监控服务。
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED && action != "android.intent.action.QUICKBOOT_POWERON") {
            return
        }
        val prefs = context.getSharedPreferences(
            ReminderMonitorService.PREFERENCES_NAME,
            Context.MODE_PRIVATE,
        )
        if (!prefs.getBoolean(KEY_BOOT_START, false)) return
        val configFile = File(context.filesDir, ReminderMonitorService.DEFAULT_CONFIG_FILE_NAME)
        if (!configFile.exists() || configFile.length() == 0L) return
        val serviceIntent = Intent(context, ReminderMonitorService::class.java).apply {
            this.action = ReminderMonitorService.ACTION_START
            putExtra(ReminderMonitorService.EXTRA_CONFIG_PATH, configFile.absolutePath)
        }
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        }
    }

    companion object {
        const val KEY_BOOT_START = "bootAutoStart"
    }
}
