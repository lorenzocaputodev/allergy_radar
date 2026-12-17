package dev.lorenzocaputo.allergyradar.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.graphics.Typeface
import android.view.View
import android.widget.RemoteViews
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import dev.fluttercommunity.workmanager.BackgroundWorker
import dev.lorenzocaputo.allergyradar.R
import org.json.JSONObject
import java.time.OffsetDateTime
import java.time.LocalDateTime
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import java.util.concurrent.TimeUnit

class AllergyWidgetProvider : AppWidgetProvider() {
    // --- Eventi ---
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { update(context, manager, it) }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        update(context, manager, id)
    }

    companion object {
        const val PREFS = "FlutterSharedPreferences"
        const val KEY = "flutter.widget_data"
        const val THEME_KEY = "flutter.widget_theme"
        const val FOLLOW_KEY = "flutter.follow_location"
        private const val PAGES = "allergy_widget_pages"
        const val ACTION_PAGE = "dev.lorenzocaputo.allergyradar.widget.PAGE"
        const val EXTRA_STEP = "step"
        const val ACTION_REFRESH = "dev.lorenzocaputo.allergyradar.widget.REFRESH"

        private const val REFRESH_TASK = "widget_refresh"
        private const val REDRAW_TASK = "widget_redraw"

        private const val HEADER_DP = 100
        private const val ROW_DP = 22
        private const val PAGER_DP = 28
        private const val PROBLEM_DP = 16

        private val TEXT_LIGHT = intArrayOf(0xFF5C6661.toInt(), 0xFF76580A.toInt(), 0xFF94470A.toInt(), 0xFFA63A1B.toInt(), 0xFF7A2338.toInt())
        private val TEXT_DARK = intArrayOf(0xFF9AA49E.toInt(), 0xFFEBCB6E.toInt(), 0xFFF0A860.toInt(), 0xFFF2825E.toInt(), 0xFFF08CA2.toInt())
        private val FILL_LIGHT = intArrayOf(0xFFE4E1D7.toInt(), 0xFFEFD27F.toInt(), 0xFFE59A48.toInt(), 0xFFC4502B.toInt(), 0xFF7A2338.toInt())
        private val FILL_DARK = intArrayOf(0xFF2C3632.toInt(), 0xFFE3C46E.toInt(), 0xFFE0913F.toInt(), 0xFFD0613A.toInt(), 0xFFB23A55.toInt())
        private val DARK = Palette(R.drawable.widget_background, 0xFFECEFEA.toInt(), 0xFF9AA49E.toInt(), TEXT_DARK, FILL_DARK)
        private val LIGHT = Palette(R.drawable.widget_background_light, 0xFF17201C.toInt(), 0xFF5C6661.toInt(), TEXT_LIGHT, FILL_LIGHT)
        private val ROWS = intArrayOf(
            R.id.widget_row1, R.id.widget_row2, R.id.widget_row3, R.id.widget_row4, R.id.widget_row5, R.id.widget_row6,
        )
        private val NAMES = intArrayOf(
            R.id.widget_row1_name, R.id.widget_row2_name, R.id.widget_row3_name,
            R.id.widget_row4_name, R.id.widget_row5_name, R.id.widget_row6_name,
        )
        private val LEVELS = intArrayOf(
            R.id.widget_row1_level, R.id.widget_row2_level, R.id.widget_row3_level,
            R.id.widget_row4_level, R.id.widget_row5_level, R.id.widget_row6_level,
        )
        private val SEGMENTS = intArrayOf(R.id.widget_seg1, R.id.widget_seg2, R.id.widget_seg3, R.id.widget_seg4)

        // --- Disegno ---
        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, AllergyWidgetProvider::class.java))
            ids.forEach { update(context, manager, it) }
        }

        private fun update(context: Context, manager: AppWidgetManager, id: Int) {
            val views = RemoteViews(context.packageName, R.layout.allergy_widget)
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val data = prefs.getString(KEY, null)?.let { runCatching { JSONObject(it) }.getOrNull() }
            val palette = if (prefs.getString(THEME_KEY, null) == "light") LIGHT else DARK
            val text = palette.text
            val fill = palette.fill
            val muted = palette.muted
            paint(views, palette)

            if (data == null) {
                views.setTextViewText(R.id.widget_place, context.getString(R.string.app_name))
                views.setTextViewText(R.id.widget_level, context.getString(R.string.widget_empty))
                views.setViewVisibility(R.id.widget_bar, View.GONE)
                ROWS.forEach { views.setViewVisibility(it, View.GONE) }
                views.setViewVisibility(R.id.widget_pager, View.GONE)
                views.setTextViewText(R.id.widget_updated, "")
                views.setViewVisibility(R.id.widget_problem, View.GONE)
            } else {
                val level = data.optInt("level").coerceIn(0, 4)
                views.setTextViewText(R.id.widget_place, data.optString("place"))
                views.setTextViewText(R.id.widget_updated, updatedAt(context, data.optString("updated")))
                val problem = data.optString("problem")
                views.setTextViewText(R.id.widget_problem, problem)
                views.setViewVisibility(R.id.widget_problem, if (problem.isEmpty()) View.GONE else View.VISIBLE)
                views.setTextViewText(R.id.widget_level, headline(data, muted))
                views.setTextColor(R.id.widget_level, text[level])
                views.setViewVisibility(R.id.widget_bar, View.VISIBLE)
                SEGMENTS.forEachIndexed { i, segId ->
                    views.setInt(segId, "setColorFilter", if (i < level) fill[level] else fill[0])
                }
                val allergens = data.optJSONArray("allergens")
                val total = allergens?.length() ?: 0
                val perPage = rowsFor(manager, id, total, if (problem.isEmpty()) 0 else PROBLEM_DP)
                val pageCount = ((total + perPage - 1) / perPage).coerceAtLeast(1)
                val page = Math.floorMod(context.getSharedPreferences(PAGES, Context.MODE_PRIVATE).getInt("$id", 0), pageCount)
                ROWS.forEachIndexed { i, rowId ->
                    val item = if (i < perPage) allergens?.optJSONObject(page * perPage + i) else null
                    if (item == null) {
                        val keep = i < perPage && pageCount > 1
                        views.setViewVisibility(rowId, if (keep) View.INVISIBLE else View.GONE)
                        views.setTextViewText(NAMES[i], "")
                        views.setTextViewText(LEVELS[i], "")
                    } else {
                        views.setViewVisibility(rowId, View.VISIBLE)
                        views.setTextViewText(NAMES[i], item.optString("name"))
                        views.setTextColor(NAMES[i], palette.ink)
                        views.setTextViewText(LEVELS[i], levelText(item, text, muted))
                    }
                }
                views.setViewVisibility(R.id.widget_pager, if (pageCount > 1) View.VISIBLE else View.GONE)
                views.setTextViewText(R.id.widget_page, "${page + 1}/$pageCount")
                views.setOnClickPendingIntent(R.id.widget_prev, pageIntent(context, id, -1))
                views.setOnClickPendingIntent(R.id.widget_next, pageIntent(context, id, 1))
            }

            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            if (launch != null) {
                val pending = PendingIntent.getActivity(
                    context, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                views.setOnClickPendingIntent(R.id.widget_root, pending)
            }
            views.setOnClickPendingIntent(R.id.widget_refresh, refreshIntent(context))
            manager.updateAppWidget(id, views)
        }

        private fun paint(views: RemoteViews, palette: Palette) {
            views.setInt(R.id.widget_root, "setBackgroundResource", palette.background)
            views.setTextColor(R.id.widget_place, palette.muted)
            views.setTextColor(R.id.widget_updated, palette.muted)
            views.setTextColor(R.id.widget_problem, palette.muted)
            views.setInt(R.id.widget_refresh, "setColorFilter", palette.muted)
            views.setTextColor(R.id.widget_level, palette.ink)
            views.setTextColor(R.id.widget_prev, palette.ink)
            views.setTextColor(R.id.widget_next, palette.ink)
            views.setTextColor(R.id.widget_page, palette.muted)
        }

        // --- Aggiornamento e pagine ---
        fun page(context: Context, id: Int, step: Int) {
            val pages = context.getSharedPreferences(PAGES, Context.MODE_PRIVATE)
            pages.edit().putInt("$id", pages.getInt("$id", 0) + step).apply()
            update(context, AppWidgetManager.getInstance(context), id)
        }

        fun following(context: Context) =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(FOLLOW_KEY, false)

        private fun refreshIntent(context: Context): PendingIntent {
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            if (following(context)) {
                val service = Intent(context, WidgetRefreshService::class.java)
                return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    PendingIntent.getForegroundService(context, 1, service, flags)
                } else {
                    PendingIntent.getService(context, 1, service, flags)
                }
            }
            val refresh = Intent(context, WidgetActionReceiver::class.java).setAction(ACTION_REFRESH)
            return PendingIntent.getBroadcast(context, 0, refresh, flags)
        }

        fun refresh(context: Context) {
            showUpdating(context)
            enqueueRefresh(context)
        }

        fun showUpdating(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, AllergyWidgetProvider::class.java))
            ids.forEach { id ->
                val views = RemoteViews(context.packageName, R.layout.allergy_widget)
                views.setTextViewText(R.id.widget_updated, context.getString(R.string.widget_updating))
                manager.partiallyUpdateAppWidget(id, views)
            }
        }

        fun enqueueRefresh(context: Context, policy: ExistingWorkPolicy = ExistingWorkPolicy.KEEP) {
            val fetch = OneTimeWorkRequest.Builder(BackgroundWorker::class.java)
                .setInputData(Data.Builder().putString(BackgroundWorker.DART_TASK_KEY, REFRESH_TASK).build())
                .build()
            val redraw = OneTimeWorkRequest.Builder(WidgetUpdateWorker::class.java).build()
            val fallback = OneTimeWorkRequest.Builder(WidgetUpdateWorker::class.java)
                .setInitialDelay(2, TimeUnit.MINUTES)
                .build()
            val work = WorkManager.getInstance(context)
            work.beginUniqueWork(REFRESH_TASK, policy, fetch).then(redraw).enqueue()
            work.enqueueUniqueWork(REDRAW_TASK, ExistingWorkPolicy.REPLACE, fallback)
        }

        private fun rowsFor(manager: AppWidgetManager, id: Int, total: Int, extra: Int): Int {
            val height = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
            if (height == 0) return minOf(3, ROWS.size)
            val header = HEADER_DP + extra
            val all = (height - header) / ROW_DP
            val rows = if (total > all) (height - header - PAGER_DP) / ROW_DP else all
            return rows.coerceIn(1, ROWS.size)
        }

        private fun pageIntent(context: Context, id: Int, step: Int): PendingIntent {
            val intent = Intent(context, WidgetActionReceiver::class.java)
                .setAction(ACTION_PAGE)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                .putExtra(EXTRA_STEP, step)
            return PendingIntent.getBroadcast(
                context, id * 2 + if (step > 0) 1 else 0, intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }

        private fun headline(data: JSONObject, muted: Int): CharSequence {
            val out = SpannableStringBuilder(data.optString("levelLabel"))
            val source = data.optString("source")
            if (source.isNotEmpty()) {
                val start = out.length
                out.append("  $source")
                out.setSpan(ForegroundColorSpan(muted), start, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                out.setSpan(RelativeSizeSpan(0.5f), start, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            return out
        }

        private fun levelText(item: JSONObject, colors: IntArray, muted: Int): CharSequence {
            val out = SpannableStringBuilder()
            val note = item.optString("note")
            if (note.isNotEmpty()) {
                out.append("$note  ")
                out.setSpan(ForegroundColorSpan(muted), 0, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                out.setSpan(RelativeSizeSpan(0.8f), 0, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            val start = out.length
            out.append(item.optString("levelLabel"))
            out.setSpan(ForegroundColorSpan(colors[item.optInt("level").coerceIn(0, 4)]), start, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            out.setSpan(StyleSpan(Typeface.BOLD), start, out.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            return out
        }

        private fun updatedAt(context: Context, iso: String): String = try {
            val at = try {
                OffsetDateTime.parse(iso).toLocalDateTime()
            } catch (_: Exception) {
                LocalDateTime.parse(iso)
            }
            val time = at.format(DateTimeFormatter.ofPattern("HH:mm"))
            when (ChronoUnit.DAYS.between(at.toLocalDate(), LocalDate.now())) {
                0L -> time
                1L -> context.getString(R.string.widget_yesterday, time)
                else -> at.format(DateTimeFormatter.ofPattern("d MMM HH:mm", Locale.ITALIAN))
            }
        } catch (_: Exception) {
            ""
        }
    }
}

private class Palette(val background: Int, val ink: Int, val muted: Int, val text: IntArray, val fill: IntArray)
