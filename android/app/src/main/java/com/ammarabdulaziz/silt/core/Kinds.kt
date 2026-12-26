package com.ammarabdulaziz.silt.core

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** What kinds of file a folder holds, by bytes. The position is a lane in [Node.kinds]. */
enum class Kind {
    Other, Video, Image, Audio, Document, Archive, Code, Model;

    companion object {
        private val table: Map<String, Kind> = buildMap {
            fun add(k: Kind, list: String) = list.split(" ").forEach { put(it, k) }
            add(Video, "mp4 mov mkv avi webm m4v wmv flv mpg mpeg ts 3gp")
            add(Image, "jpg jpeg png gif heic heif webp tif tiff bmp raw cr2 cr3 nef arw dng psd psb ai svg eps")
            add(Audio, "mp3 m4a wav aac flac aif aiff ogg opus wma caf amr")
            add(Document, "pdf doc docx xls xlsx ppt pptx txt md rtf csv pages numbers key epub odt html htm json xml sql")
            add(Archive, "zip dmg pkg iso tar gz tgz bz2 xz 7z rar apk apks xapk aab ipa exe msi img wgt")
            add(Code, "js mjs jsx tsx php py swift kt java c h cc cpp go rs rb css scss vue dart map lock sh")
            add(Model, "gguf ggml safetensors onnx pt pth tflite ckpt task litertlm")
        }
        fun of(name: String): Kind = table[ending(name)] ?: Other
    }
}

/** The part after the last dot in lower case, or nothing. */
fun ending(name: String): String = name.lastIndexOf('.').let { if (it <= 0) "" else name.substring(it + 1).lowercase(Locale.ROOT) }

enum class Category(val title: String) {
    Video("Movies and video"), Photos("Photos and images"), Audio("Music and audio"), Documents("Documents"), Installers("Installers and zips"),
    Chats("Chats and mail"), Models("AI models"), Apps("Apps"), AppData("App data"), Backups("Backups"), System("Android");

    companion object {
        fun of(k: Kind?): Category = when (k) {
            Kind.Video -> Video; Kind.Image -> Photos; Kind.Audio -> Audio; Kind.Archive -> Installers; Kind.Model -> Models; else -> Documents
        }
    }
}

enum class Verdict {
    /** Made or downloaded again without the user doing much. */
    Safe,
    /** Only the user can know. */
    Yours,
    /** Silt will not remove it. */
    Keep
}

/** Sizes in the units the phone's own settings use, where 1 KB is 1000 bytes. */
val Long.sizeText: String get() {
    if (this < 1000) return if (this <= 0) "0 KB" else "1 KB"
    val units = listOf("KB", "MB", "GB", "TB"); var v = this / 1000.0; var u = 0
    while (v >= 999.5 && u < 3) { v /= 1000; u++ }
    val s = String.format(Locale.getDefault(), if (u == 0) "%.0f" else if (u == 1) "%.1f" else "%.2f", v)
    return "$s ${units[u]}"
}
val Int.text: String get() = String.format(Locale.getDefault(), "%,d", this)
fun count(n: Int, one: String, many: String = one + "s") = "${n.text} ${if (n == 1) one else many}"

const val DAY = 86_400L
fun nowSeconds() = System.currentTimeMillis() / 1000
fun ago(at: Long, now: Long = nowSeconds()): String {
    val d = ((now - at) / DAY).toInt()
    return when { d < 1 -> "today"; d < 7 -> "${count(d, "day")} ago"; d < 31 -> "${count(d / 7, "week")} ago"; d < 365 -> "${count(maxOf(1, d / 30), "month")} ago"; else -> "${count(d / 365, "year")} ago" }
}
private val zone get() = ZoneId.systemDefault()
fun day(at: Long): String = DateTimeFormatter.ofPattern("d MMMM yyyy", Locale.getDefault()).format(Instant.ofEpochSecond(at).atZone(zone))
fun month(at: Long): String = DateTimeFormatter.ofPattern("MMM yyyy", Locale.getDefault()).format(Instant.ofEpochSecond(at).atZone(zone))
fun yearOf(at: Long): Int = Instant.ofEpochSecond(at).atZone(zone).year

private val dayInName = Regex("(?:^|[^0-9])(20[0-2][0-9])[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12][0-9]|3[01])(?:[^0-9]|$)")
/** The day written in names such as 20230422_172017.jpg. Cameras and chat apps write it there, and it survives copying, which file dates do not. */
fun named(name: String): Long? {
    val m = dayInName.find(name) ?: return null
    val d = runCatching { LocalDate.of(m.groupValues[1].toInt(), m.groupValues[2].toInt(), m.groupValues[3].toInt()) }.getOrNull() ?: return null
    return d.atTime(LocalTime.NOON).atZone(zone).toEpochSecond().takeIf { it <= nowSeconds() + DAY }
}
