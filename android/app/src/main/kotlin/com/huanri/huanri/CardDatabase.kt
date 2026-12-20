package com.huanri.huanri

import android.database.sqlite.SQLiteDatabase
import android.util.Log
import org.json.JSONObject

/** Opens only an existing, fully migrated Flutter database. Never creates or
 * upgrades it: Flutter owns the schema and the migration completion marker. */
class CardDatabase(private val path: String, private val expectedVersion: Int = SCHEMA_VERSION) : AutoCloseable {
    private var connection: SQLiteDatabase? = null
    private var lastIssue: String? = null
    fun readinessIssue(): String? {
        if (expectedVersion != SCHEMA_VERSION) return "监控配置数据库版本不匹配：$expectedVersion"
        database() ?: return lastIssue ?: "学习数据库暂不可用"
        return if (count() == 0L) "资料库没有可展示的资料" else null
    }
    private fun database(): SQLiteDatabase? {
        if (expectedVersion != SCHEMA_VERSION) return null
        connection?.let { if (it.isOpen) return it }
        return runCatching {
            val db = SQLiteDatabase.openDatabase(path, null,
                SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.ENABLE_WRITE_AHEAD_LOGGING)
            if (db.version != SCHEMA_VERSION) {
                db.close()
                error("Unsupported card schema")
            }
            val migrated = db.rawQuery("SELECT value FROM meta WHERE key='migrationDone'", null).use {
                it.moveToFirst() && it.getString(0) == "1"
            }
            if (!migrated) { db.close(); error("Waiting for card migration") }
            db.rawQuery("PRAGMA busy_timeout=5000", null).use { it.moveToFirst() }
            db.execSQL("PRAGMA cache_size=-4096")
            connection = db
            db
        }.onFailure {
            lastIssue = "学习数据库读取失败：${it.message}"
            Log.w("HuanriSQLite", "Card database unavailable", it)
        }.getOrNull()
    }
    fun count(): Long = runCatching {
        database()?.rawQuery("SELECT COUNT(*) FROM cards", null)?.use {
            if (it.moveToFirst()) it.getLong(0) else 0L
        } ?: 0L
    }.getOrDefault(0L)
    fun byId(id: Int): JSONObject? = query("id=?", listOf(id.toString()), 1, false).firstOrNull()
    fun draw(rule: JSONObject?, limit: Int, now: Long, includeCooling: Boolean = false): List<JSONObject> {
        if (limit <= 0) return emptyList()
        val clauses = mutableListOf("1=1")
        val args = mutableListOf<String>()
        if (!includeCooling) {
            clauses.add("id NOT IN (SELECT card_id FROM review_records WHERE next_visible_at>?)")
            args.add(now.toString())
        }
        when (rule?.optString("source")) {
            "fixed" -> { clauses.add("id=?"); args.add(rule.optInt("fixedCardId", -1).toString()) }
            "collection" -> {
                val names = rule.optJSONArray("collectionNames")?.let { array ->
                    (0 until array.length()).map { array.optString(it) }
                }?.takeIf { it.isNotEmpty() } ?: listOf(rule.optString("collectionName"))
                if (!names.contains("全部卡片")) {
                    val parts = names.map { name ->
                        if (name == "未分类") "tag=''" else {
                            args.add(name); args.add(name)
                            "(tag<>'' AND (instr(tag,?)>0 OR instr(?,tag)>0))"
                        }
                    }
                    if (parts.isEmpty()) return emptyList()
                    clauses.add("(" + parts.joinToString(" OR ") + ")")
                }
            }
        }
        return query(clauses.joinToString(" AND "), args, limit, true)
    }
    private fun query(where: String, args: List<String>, limit: Int, random: Boolean): List<JSONObject> = runCatching {
        val result = mutableListOf<JSONObject>()
        val sql = "SELECT id,tag,hits FROM cards WHERE id IN (SELECT id FROM cards WHERE $where " +
            (if (random) "ORDER BY RANDOM() " else "") + "LIMIT ?)"
        database()?.rawQuery(sql, (args + limit.coerceIn(1, 60).toString()).toTypedArray())?.use { cursor ->
            while (cursor.moveToNext()) {
                val id = cursor.getInt(0)
                result.add(JSONObject().put("id", id).put("content", readBody(id))
                    .put("tag", cursor.getString(1)).put("hits", cursor.getInt(2)))
            }
        }
        result
    }.onFailure { Log.w("HuanriSQLite", "Card query failed", it) }.getOrDefault(emptyList())
    private fun readBody(id: Int): String {
        val db = database() ?: error("Card database unavailable")
        val output = java.io.ByteArrayOutputStream()
        var offset = 1
        while (true) {
            val part = db.rawQuery("SELECT substr(CAST(content AS BLOB),?,65536) FROM cards WHERE id=?",
                arrayOf(offset.toString(), id.toString())).use {
                check(it.moveToFirst()) { "Card deleted while reading" }
                it.getBlob(0)
            }
            output.write(part)
            if (part.size < 65536) break
            offset += part.size
        }
        return output.toByteArray().toString(Charsets.UTF_8)
    }
    fun record(id: Int): JSONObject? = runCatching {
        database()?.rawQuery("SELECT review_count,last_remembered_at,interval_ms,next_visible_at FROM review_records WHERE card_id=?", arrayOf(id.toString()))?.use {
            if (!it.moveToFirst()) null else JSONObject().put("reviewCount", it.getInt(0))
                .put("lastRememberedAt", it.getLong(1)).put("intervalMs", it.getLong(2)).put("nextVisibleAt", it.getLong(3))
        }
    }.getOrNull()
    fun records(ids: List<Int>): JSONObject {
        val result = JSONObject()
        for (id in ids.take(60)) record(id)?.let { result.put(id.toString(), it) }
        return result
    }
    fun remember(id: Int, now: Long, eventId: String, nextVisible: (Int) -> Long) {
        val db = database() ?: return
        db.beginTransactionNonExclusive()
        try {
            val exists = db.rawQuery("SELECT 1 FROM review_events WHERE event_id=?", arrayOf(eventId)).use { it.moveToFirst() }
            if (exists) { db.setTransactionSuccessful(); return }
            val count = (record(id)?.optInt("reviewCount") ?: 0) + 1
            val next = nextVisible(count)
            db.execSQL("INSERT INTO review_events(event_id,card_id,remembered_at,next_visible_at) VALUES(?,?,?,?)", arrayOf<Any>(eventId,id,now,next))
            db.execSQL("INSERT OR REPLACE INTO review_records(card_id,review_count,last_remembered_at,interval_ms,next_visible_at) VALUES(?,?,?,?,?)",
                arrayOf<Any>(id, count, now, (next-now).coerceAtLeast(1L), next))
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun recordStudy(id: Int, now: Long = System.currentTimeMillis()) {
        val db = database() ?: return
        val format = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
        val today = format.format(java.util.Date(now))
        val yesterday = java.util.Calendar.getInstance().apply {
            timeInMillis = now
            add(java.util.Calendar.DAY_OF_YEAR, -1)
        }.time.let { format.format(it) }
        db.beginTransactionNonExclusive()
        try {
            fun meta(key: String, fallback: String): String = db.rawQuery(
                "SELECT value FROM meta WHERE key=?", arrayOf(key)
            ).use { if (it.moveToFirst()) it.getString(0) else fallback }
            val previous = meta("reviewedDate", "\"\"").trim('"')
            val count = if (previous == today) meta("reviewedToday", "0").toIntOrNull() ?: 0 else 0
            val oldStreak = meta("streakDays", "0").toIntOrNull() ?: 0
            val streak = when (previous) { today -> oldStreak; yesterday -> oldStreak + 1; else -> 1 }
            if (id >= 0) db.execSQL("UPDATE cards SET hits=hits+1 WHERE id=? AND hits<3", arrayOf(id))
            for ((key, value) in mapOf("reviewedDate" to JSONObject.quote(today), "reviewedToday" to (count+1).toString(), "streakDays" to streak.toString())) {
                db.execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES(?,?)", arrayOf(key,value))
            }
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }
    fun recordExposure(id: Int, adType: String, sessionId: String, now: Long = System.currentTimeMillis()) {
        val db = database() ?: return
        // Unique session is the deduplication boundary, not a callback or hit count.
        db.execSQL("INSERT OR IGNORE INTO knowledge_exposures(session_id,card_id,ad_type,visible_at) SELECT ?,?,?,? WHERE EXISTS(SELECT 1 FROM cards WHERE id=?)",
            arrayOf<Any>(sessionId, id, adType, now, id))
    }
    override fun close() { connection?.close(); connection = null }
    companion object { const val SCHEMA_VERSION = 4 }
}
