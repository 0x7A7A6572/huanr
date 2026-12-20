package com.huanri.huanri

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/** Pexels only. Concrete vocabulary is matched locally; no body or key is logged. */
object VocabularyPhotos {
    private const val CACHE_TTL_MS = 86_400_000L
    private const val MAX_CACHED_PHOTOS = 20
    private val worker = Executors.newSingleThreadExecutor()
    private val pending = mutableSetOf<Int>()
    private var generation = 0
    private val client = PexelsPhotoClient()
    private val transport = PexelsPhotoClient.HttpTransport()

    private fun prefs(c: Context) =
        c.getSharedPreferences("vocabulary_photos", Context.MODE_PRIVATE)

    private fun dir(c: Context) = File(c.cacheDir, "vocabulary_photos").apply { mkdirs() }

    private fun keyFile(c: Context) = File(c.noBackupFilesDir, "pexels_api_key")

    private fun apiKey(c: Context) =
        runCatching { keyFile(c).readText().trim() }.getOrDefault("")

    fun settings(c: Context): Map<String, Boolean> = mapOf(
        "enabled" to prefs(c).getBoolean("enabled", false),
        "configured" to apiKey(c).isNotBlank(),
    )

    fun save(c: Context, enabled: Boolean, key: String, clear: Boolean) {
        synchronized(pending) { generation++ }
        if (clear) {
            keyFile(c).delete()
        } else if (key.isNotBlank()) {
            val target = keyFile(c)
            val temporary = File(target.parentFile, "${target.name}.tmp")
            temporary.writeText(key.trim())
            if (!temporary.renameTo(target)) {
                temporary.delete()
                throw IllegalStateException("Unable to save local API credential")
            }
        }
        // Keep budget counters when settings change; clearing a key must not bypass limits.
        prefs(c).edit().putBoolean("enabled", !clear && enabled).remove("key").commit()
        if (clear || !enabled || key.isNotBlank()) clearCache(c)
    }

    /** External edit/delete invalidates in-flight writes as well as cached files. */
    fun invalidate(c: Context, ids: Collection<Int>) {
        if (ids.isEmpty()) return
        synchronized(pending) { generation++ }
        remove(c, ids)
    }

    private fun remove(c: Context, ids: Collection<Int>) {
        val directory = dir(c)
        for (id in ids.toSet()) {
            File(directory, "$id.json").delete()
            File(directory, "$id.jpg").delete()
            File(directory, "$id.jpg.tmp").delete()
            File(directory, "$id.json.tmp").delete()
        }
    }

    fun query(content: String): String? = VocabularyPhotoPolicy.query(content)

    fun cached(c: Context, card: JSONObject): JSONObject? {
        if (!prefs(c).getBoolean("enabled", false)) return null
        val id = card.optInt("id", -1)
        if (id < 0) return null
        val metadata = File(dir(c), "$id.json")
        val image = File(dir(c), "$id.jpg")
        val result = runCatching {
            val item = JSONObject(metadata.readText())
            val expired = System.currentTimeMillis() - item.optLong("at") > CACHE_TTL_MS
            if (item.optString("content") != card.optString("content") || expired) {
                remove(c, listOf(id))
                null
            } else if (!image.isFile || image.length() == 0L ||
                image.length() > PexelsPhotoClient.IMAGE_BYTE_LIMIT) {
                remove(c, listOf(id))
                null
            } else {
                item.put("file", image.absolutePath)
            }
        }.getOrNull()
        prune(c, System.currentTimeMillis())
        return result
    }

    /** Called ahead of a later ad; rendering never awaits this worker. */
    fun prefetch(c: Context, card: JSONObject) {
        val query = query(card.optString("content")) ?: return
        val settings = settings(c)
        if (settings["enabled"] != true || settings["configured"] != true ||
            cached(c, card) != null) return
        val id = card.optInt("id", -1)
        if (id < 0) return
        val capturedGeneration: Int
        synchronized(pending) {
            if (pending.size >= 3 || !pending.add(id)) return
            capturedGeneration = generation
        }
        worker.execute {
            try {
                val p = prefs(c)
                val now = System.currentTimeMillis()
                val current = settings(c)
                if (current["enabled"] != true || current["configured"] != true ||
                    capturedGeneration != synchronized(pending) { generation }) return@execute
                val hour = now / 3_600_000L
                val day = now / CACHE_TTL_MS
                val hourCount = if (p.getLong("hour", -1) == hour) p.getInt("hc", 0) else 0
                val dayCount = if (p.getLong("day", -1) == day) p.getInt("dc", 0) else 0
                val pendingCount = synchronized(pending) { pending.size }
                if (!VocabularyPhotoPolicy.withinBudget(
                        now, p.getLong("blockedUntil", 0),
                        p.getLong("attempt:$query", 0), hourCount, dayCount,
                        pendingCount - 1)) return@execute
                p.edit().putLong("hour", hour).putLong("day", day)
                    .putInt("hc", hourCount + 1).putInt("dc", dayCount + 1)
                    // Query is only the fixed English word and clue, never the card body.
                    .putLong("attempt:$query", now + CACHE_TTL_MS).commit()
                val search = client.search(query, apiKey(c), transport)
                if (search.status == PexelsPhotoClient.Status.RATE_LIMITED) {
                    p.edit().putLong("blockedUntil", now + CACHE_TTL_MS).commit()
                    return@execute
                }
                if (search.status != PexelsPhotoClient.Status.OK) return@execute
                val json = JSONObject(search.body.toString(Charsets.UTF_8))
                val photos = json.optJSONArray("photos") ?: return@execute
                val photo = (0 until photos.length()).map { photos.getJSONObject(it) }
                    .firstOrNull {
                        VocabularyPhotoPolicy.altMatches(it.optString("alt"), query) &&
                            PexelsPhotoClient.isPhotoPage(it.optString("url"))
                    } ?: return@execute
                val imageUrl = photo.optJSONObject("src")?.optString("medium").orEmpty()
                val image = client.download(imageUrl, transport)
                if (image.status != PexelsPhotoClient.Status.OK) return@execute
                if (!p.getBoolean("enabled", false) ||
                    capturedGeneration != synchronized(pending) { generation }) return@execute
                val imageTmp = File(dir(c), "$id.jpg.tmp")
                val metadataTmp = File(dir(c), "$id.json.tmp")
                imageTmp.writeBytes(image.body)
                metadataTmp.writeText(JSONObject()
                    .put("content", card.optString("content"))
                    .put("at", now)
                    .put("author", photo.optString("photographer"))
                    .put("url", photo.optString("url")).toString())
                remove(c, listOf(id))
                if (!imageTmp.renameTo(File(dir(c), "$id.jpg")) ||
                    !metadataTmp.renameTo(File(dir(c), "$id.json"))) {
                    remove(c, listOf(id))
                    return@execute
                }
                prune(c, now)
            } catch (_: Exception) {
                // Every failure is a no-image result; no key, body or URL enters logs.
            } finally {
                synchronized(pending) { pending.remove(id) }
            }
        }
    }

    private fun clearCache(c: Context) {
        dir(c).listFiles()?.forEach { it.delete() }
    }

    private fun prune(c: Context, now: Long) {
        val directory = dir(c)
        val metadata = directory.listFiles()?.filter { it.extension == "json" }.orEmpty()
        val validIds = mutableSetOf<String>()
        for (file in metadata) {
            val id = file.nameWithoutExtension
            val expired = runCatching {
                now - JSONObject(file.readText()).optLong("at") > CACHE_TTL_MS
            }.getOrDefault(true)
            val numericId = id.toIntOrNull()
            if (expired) {
                if (numericId == null) {
                    file.delete()
                    File(directory, "$id.jpg").delete()
                } else {
                    remove(c, listOf(numericId))
                }
            } else {
                validIds.add(id)
            }
        }
        val survivors = directory.listFiles()?.filter {
            it.extension == "json" && it.nameWithoutExtension in validIds
        }.orEmpty().sortedByDescending { it.lastModified() }
        for (file in survivors.drop(MAX_CACHED_PHOTOS)) {
            val id = file.nameWithoutExtension.toIntOrNull()
            if (id == null) file.delete() else remove(c, listOf(id))
        }
        directory.listFiles()?.filter {
            it.extension == "jpg" && it.nameWithoutExtension !in validIds
        }?.forEach { it.delete() }
    }
}
