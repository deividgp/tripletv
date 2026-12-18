package com.tripletv.tripletv

import android.content.ContentUris
import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.tvprovider.media.tv.Channel
import androidx.tvprovider.media.tv.ChannelLogoUtils
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram

/**
 * Google TV / Android TV "Continue watching" row: what was left half-way in
 * TripleTV, with its picture and progress. Clicking one opens
 * tripletv://resume?id=... (handled by MainActivity -> Flutter).
 *
 * The list is replaced as a whole: programmes no longer given are removed,
 * the rest inserted or updated (keyed by their history id).
 */
object WatchNext {
    private const val TAG = "WatchNext"

    fun sync(context: Context, items: List<Map<String, Any?>>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (!context.packageManager.hasSystemFeature("android.software.leanback")) {
            Log.i(TAG, "no leanback: skipped")
            return
        }
        Thread {
            try {
                apply(context, items)
            } catch (e: Exception) {
                Log.w(TAG, "watch next failed: $e")
            }
            // The Android TV home of the Shield (2021+) shows app channels, not
            // the system row: also a "Seguir viendo" channel of our own.
            try {
                applyChannel(context, items)
            } catch (e: Exception) {
                // No TV provider (some boxes), or it refused: the row simply stays as it was.
                Log.w(TAG, "sync failed: $e")
            }
        }.start()
    }

    private fun apply(context: Context, items: List<Map<String, Any?>>) {
        val resolver = context.contentResolver
        // Ours only: the provider returns this app's programmes.
        val existing = mutableMapOf<String, Long>()
        resolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            WatchNextProgram.PROJECTION, null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val p = WatchNextProgram.fromCursor(c)
                val key = p.internalProviderId
                if (key != null) existing[key] = p.id
            }
        }
        val wanted = items.mapNotNull { it["id"] as? String }.toSet()
        for ((key, rowId) in existing) {
            if (key !in wanted) resolver.delete(TvContractCompat.buildWatchNextProgramUri(rowId), null, null)
        }
        Log.i(TAG, "sync ${items.size} (had ${existing.size})")
        for (item in items) {
            val key = item["id"] as? String ?: continue
            val values = build(item).toContentValues()
            val rowId = existing[key]
            if (rowId != null) {
                resolver.update(TvContractCompat.buildWatchNextProgramUri(rowId), values, null, null)
            } else {
                resolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values)
            }
        }
    }

    private fun build(item: Map<String, Any?>): WatchNextProgram {
        val episode = item["episode"] == true
        val b = WatchNextProgram.Builder()
            .setType(
                if (episode) TvContractCompat.WatchNextPrograms.TYPE_TV_EPISODE
                else TvContractCompat.WatchNextPrograms.TYPE_MOVIE,
            )
            .setWatchNextType(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
            .setLastEngagementTimeUtcMillis((item["updatedAt"] as Number).toLong())
            .setTitle(item["title"] as String)
            .setInternalProviderId(item["id"] as String)
            .setIntentUri(Uri.parse("tripletv://resume?id=" + Uri.encode(item["id"] as String)))
            .setLastPlaybackPositionMillis((item["position"] as Number).toInt())
            .setDurationMillis((item["duration"] as Number).toInt())
        (item["description"] as? String)?.let { b.setDescription(it) }
        (item["image"] as? String)?.let {
            b.setPosterArtUri(Uri.parse(it))
            b.setPosterArtAspectRatio(
                if (item["wide"] == true) TvContractCompat.PreviewPrograms.ASPECT_RATIO_16_9
                else TvContractCompat.PreviewPrograms.ASPECT_RATIO_2_3,
            )
        }
        return b.build() as WatchNextProgram
    }

    private const val CHANNEL_KEY = "continue"

    private fun applyChannel(context: Context, items: List<Map<String, Any?>>) {
        val resolver = context.contentResolver
        var channelId: Long? = null
        resolver.query(TvContractCompat.Channels.CONTENT_URI, Channel.PROJECTION, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val ch = Channel.fromCursor(c)
                if (ch.internalProviderId == CHANNEL_KEY) channelId = ch.id
            }
        }
        if (channelId == null) {
            val channel = Channel.Builder()
                .setType(TvContractCompat.Channels.TYPE_PREVIEW)
                .setDisplayName("Seguir viendo")
                .setInternalProviderId(CHANNEL_KEY)
                .setAppLinkIntentUri(Uri.parse("tripletv://resume"))
                .build()
            val uri = resolver.insert(TvContractCompat.Channels.CONTENT_URI, channel.toContentValues()) ?: return
            channelId = ContentUris.parseId(uri)
            BitmapFactory.decodeResource(context.resources, R.mipmap.ic_launcher)?.let {
                ChannelLogoUtils.storeChannelLogo(context, channelId!!, it)
            }
            // The app's first channel is shown without asking (Android O+);
            // otherwise it waits in "Personalizar canales".
            TvContractCompat.requestChannelBrowsable(context, channelId!!)
        }
        val id = channelId!!
        // Replace its programmes: few, and the order is the list's.
        val old = mutableListOf<Long>()
        resolver.query(TvContractCompat.buildPreviewProgramsUriForChannel(id), null, null, null, null)?.use { c ->
            val col = c.getColumnIndex(TvContractCompat.PreviewPrograms._ID)
            while (c.moveToNext()) old.add(c.getLong(col))
        }
        for (rowId in old) resolver.delete(TvContractCompat.buildPreviewProgramUri(rowId), null, null)
        for ((i, item) in items.withIndex()) {
            val key = item["id"] as? String ?: continue
            val b = PreviewProgram.Builder()
                .setChannelId(id)
                .setType(
                    if (item["episode"] == true) TvContractCompat.PreviewPrograms.TYPE_TV_EPISODE
                    else TvContractCompat.PreviewPrograms.TYPE_MOVIE,
                )
                .setTitle(item["title"] as String)
                .setInternalProviderId(key)
                .setWeight(items.size - i)
                .setIntentUri(Uri.parse("tripletv://resume?id=" + Uri.encode(key)))
                .setLastPlaybackPositionMillis((item["position"] as Number).toInt())
                .setDurationMillis((item["duration"] as Number).toInt())
            (item["description"] as? String)?.let { b.setDescription(it) }
            (item["image"] as? String)?.let {
                b.setPosterArtUri(Uri.parse(it))
                b.setPosterArtAspectRatio(TvContractCompat.PreviewPrograms.ASPECT_RATIO_2_3)
            }
            resolver.insert(TvContractCompat.PreviewPrograms.CONTENT_URI, b.build().toContentValues())
        }
        Log.i(TAG, "channel $id: ${items.size} programmes")
    }
}
