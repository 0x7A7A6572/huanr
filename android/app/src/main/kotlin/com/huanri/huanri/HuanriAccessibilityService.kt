package com.huanri.huanri

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent

class HuanriAccessibilityService : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || event.eventType !in OBSERVED_EVENT_TYPES) return
        val packageName = event.packageName?.toString()?.takeIf(String::isNotBlank) ?: return
        ReminderMonitorService.onAccessibilityForegroundChanged(packageName)
    }

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        ReminderMonitorService.onAccessibilityServiceDisconnected()
        return super.onUnbind(intent)
    }

    companion object {
        private val OBSERVED_EVENT_TYPES = setOf(
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED,
            AccessibilityEvent.TYPE_WINDOWS_CHANGED,
        )
    }
}
