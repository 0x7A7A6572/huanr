package com.huanri.huanri

import android.content.Context
import android.content.Intent
import java.util.UUID

/** Durable exact-ID mailbox. No random fallback and no automatic Activity launch. */
object DetailRequests {
    const val TOKEN = "detail_request_id"
    private fun prefs(context: Context) = context.getSharedPreferences("knowledge_detail", Context.MODE_PRIVATE)
    fun intent(context: Context, cardId: Int, ruleId: Int = -1, token: String = UUID.randomUUID().toString()): Intent =
        Intent(context, MainActivity::class.java).apply {
            putExtra(ReminderMonitorService.EXTRA_OPEN_REMINDER, true)
            putExtra(ReminderMonitorService.EXTRA_CARD_ID, cardId)
            putExtra(ReminderMonitorService.EXTRA_RULE_ID, ruleId)
            putExtra(TOKEN, token)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
    fun accept(context: Context, intent: Intent) {
        if (!intent.getBooleanExtra(ReminderMonitorService.EXTRA_OPEN_REMINDER, false)) return
        val id = intent.getIntExtra(ReminderMonitorService.EXTRA_CARD_ID, -1)
        if (id < 0) return
        val token = intent.getStringExtra(TOKEN) ?: "legacy:$id:${intent.data ?: intent.action}"
        val p = prefs(context)
        if (p.getStringSet("consumedTokens", emptySet()).orEmpty().contains(token)) return
        p.edit().putInt("cardId", id).putString("requestId", token)
            .putInt("ruleId", intent.getIntExtra(ReminderMonitorService.EXTRA_RULE_ID, -1)).commit()
    }
    fun pending(context: Context): Map<String, Any>? {
        val p = prefs(context)
        val token = p.getString("requestId", null)
        if (token != null) return mapOf("requestId" to token, "cardId" to p.getInt("cardId", -1))
        val active = p.getString("activeToken", null) ?: return null
        return mapOf("requestId" to active, "cardId" to p.getInt("activeCardId", -1))
    }
    fun acknowledge(context: Context, token: String): Int? {
        val p = prefs(context)
        if (p.getString("requestId", null) != token) return null
        val rule = p.getInt("ruleId", -1)
        val consumed = p.getStringSet("consumedTokens", emptySet()).orEmpty().toMutableSet().apply { add(token) }
        p.edit().putStringSet("consumedTokens", consumed).putString("activeToken", token)
            .putInt("activeCardId", p.getInt("cardId", -1)).remove("requestId").commit()
        return rule
    }
    fun close(context: Context, token: String) {
        val p = prefs(context)
        if (p.getString("activeToken", null) == token) p.edit().remove("activeToken").commit()
    }
}
