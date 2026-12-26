package com.ammarabdulaziz.silt.core

const val HOME = "/storage/emulated/0"
const val TRASH = "$HOME/.Silt/trash"
const val CACHES = "apps/caches"

/** What removing a path means. Apps have paths too: apps/com.example uninstalls, apps/com.example/data is what it saved, apps/com.example/cache is its temporary files, and apps/caches is what apps keep of those in shared storage. */
sealed interface Act {
    data object Move : Act
    data class Uninstall(val id: String) : Act
    /** Android lets no app clear another's data or internal cache, so the user does it on that app's page. */
    data class ClearByHand(val id: String) : Act
    data object ClearCaches : Act

    companion object {
        fun of(path: String, home: String = HOME): Act? {
            if (path.startsWith("$home/")) return Move
            if (path == CACHES) return ClearCaches
            val p = path.split("/")
            if (p[0] != "apps" || p.size !in 2..3 || !p[1].contains('.') && p[1] != "android" || p[1].any { !it.isLetterOrDigit() && it != '.' && it != '_' }) return null
            return if (p.size == 2) Uninstall(p[1]) else if (p[2] == "data" || p[2] == "cache") ClearByHand(p[1]) else null
        }
    }
}

/** Why something can't go, in words for the user. */
enum class Refusal(val text: String) {
    Outside("It is outside the places Silt may clean."),
    Phone("Android or an app on the phone depends on it."),
    Pick("It holds too much to go in one piece. Look through it and pick what you do not need."),
    Chosen("You chose to keep it, or something inside it."),
    Holds("It holds something Silt keeps. Pick what you do not need inside it."),
    Changed("It changed since the scan. Scan again first."),
    LastCopy("The other copy is gone or has changed, so this one stays."),
    Gone("It is no longer on the phone."),
    Failed("The phone would not move it."),
    Said("You did not confirm it.")
}

/** True when [outer] is [inner] or a folder around it. */
fun covers(outer: String, inner: String) = inner == outer || inner.startsWith("$outer/")

/** The fixed rules. Neither the AI nor the user can switch them off. */
class Guard(private val own: Set<String>, private val kept: List<String> = emptyList(), private val chosen: Collection<String> = emptyList(), private val home: String = HOME) {
    fun check(path: String): Refusal? {
        val parts = path.split("/")
        if (parts.any { it == ".." || it == "." } || path.contains('\u0000') || path.contains("//") || path.endsWith("/")) return Refusal.Outside
        when (val act = Act.of(path, home) ?: return Refusal.Outside) {
            is Act.Uninstall -> if (act.id !in own) return Refusal.Phone
            is Act.ClearByHand -> return Refusal.Phone
            Act.ClearCaches -> {}
            Act.Move -> {
                val low = path.removePrefix("$home/").lowercase()
                if (SEALED.any { covers(it, low) || covers(low, it) }) return Refusal.Phone
                if (low in SHELVES) return if (low == "dcim/camera" || low == "download") Refusal.Pick else Refusal.Phone
                if (kept.any { it == path }) return Refusal.Phone
                if (kept.any { covers(path, it) }) return Refusal.Holds
            }
        }
        if (chosen.any { covers(path, it) || covers(it, path) }) return Refusal.Chosen
        return null
    }

    companion object {
        /** Never removable, along with everything inside. */
        private val SEALED = listOf(".silt", "android/.trash", "android/obb", "android/data")
        /** The folder itself may never go, though things inside may. */
        private val SHELVES = setOf("android", "android/media", "dcim", "dcim/camera", "download", "documents", "movies", "music", "pictures", "recordings",
            "alarms", "audiobooks", "notifications", "podcasts", "ringtones")
    }
}

/** What Silt knows about a place. `*` matches part of one folder name. */
class Rule(paths: List<String>, val title: String, val category: Category, val verdict: Verdict, val what: String, val effect: String, val how: String? = null) {
    val patterns = paths.map { it.split("/") }
}

object Knowledge {
    const val OLD_BACKUPS = "Older WhatsApp chat backups"
    private const val CHAT = "Android/media/com.whatsapp*/WhatsApp*/"
    private const val STAY = "Your messages stay, but these are gone from them. WhatsApp can fetch only recent ones again."
    private fun media(name: String, title: String, what: String, effect: String = STAY) = Rule(listOf(CHAT + "Media/" + name), title, Category.Chats, Verdict.Yours, what, effect)

    val rules = listOf(
        Rule(listOf("Android/media/com.whatsapp*/WhatsApp*"), "WhatsApp files", Category.Chats, Verdict.Keep, "Everything you sent and received in WhatsApp, and the backup of your chats.", "You would lose your chat backup.",
            "Pick single folders inside it here. Or in WhatsApp open Settings, Storage and data, Manage storage, to see what each chat takes."),
        media("* Video", "{*} videos", "Videos you sent and received in chats."),
        media("* Images", "{*} photos", "Photos you sent and received in chats."),
        media("* Documents", "{*} documents", "PDFs and other files you sent and received in chats."),
        media("* Voice Notes", "{*} voice messages", "Voice messages you sent and received.", "The chats stay, but you can no longer play these."),
        media("* Video Notes", "{*} video messages", "Short round video messages.", "The chats stay, but you can no longer play these."),
        media("* Audio", "{*} audio", "Sound files people shared with you."),
        media("* Stickers", "{*} stickers", "Stickers from your chats.", "Old stickers in chats go blank until they load again. Some of your saved stickers may go too."),
        media(".Links", "WhatsApp link previews", "The small pictures shown with links in your chats.", "Links still work. Older ones lose their picture."),
        Rule(listOf(CHAT + "Media/.Statuses", CHAT + ".Thumbs", CHAT + ".StickerThumbs", CHAT + ".trash"), "WhatsApp temporary files", Category.Chats, Verdict.Safe, "Statuses you watched, and small previews.", "WhatsApp makes them again when it needs them."),
        Rule(listOf(CHAT + "Databases"), "WhatsApp chat backup", Category.Chats, Verdict.Keep, "Copies of your chats that WhatsApp saves on the phone every night.", "If WhatsApp had to be installed again, you could lose your chats.", "Silt lists the older copies by themselves, so you can remove those."),
        Rule(listOf(CHAT + "Databases/msgstore-20*"), "Older chat backup, 20{*}", Category.Chats, Verdict.Yours, "A copy of your chats from an earlier day. A newer copy stays on the phone.", "You can no longer go back to that day. Your chats stay as they are."),
        Rule(listOf("Android/media/org.telegram*/Telegram/*"), "{*} saved by Telegram", Category.Chats, Verdict.Yours, "Files Telegram saved from chats.", "Telegram can load them again while the chat still has them."),
        Rule(listOf("DCIM/.thumbnails", "Pictures/.thumbnails", "Movies/.thumbnails", "Music/.thumbnails"), "Small previews of {first}", Category.AppData, Verdict.Safe, "Small copies of your photos and videos that the phone makes to show them quickly.", "The phone makes them again. Scrolling through the gallery is slower at first."),
        Rule(listOf("Android/.Trash"), "The phone's own recycle bins", Category.Documents, Verdict.Keep, "Things you deleted in Gallery and My Files. The phone deletes them for good after 30 days.", "You could no longer restore them.", "Open Gallery or My Files, then the menu, then Recycle bin, and choose Empty."),
        Rule(listOf(".Silt"), "Removed with Silt", Category.Documents, Verdict.Keep, "Things you removed with Silt, waiting in case you want them back.", "You could no longer put them back.", "Open Removed to delete them for good or put them back."),
        Rule(listOf("DCIM/Camera"), "Camera", Category.Video, Verdict.Yours, "Every photo and video you took with this phone.", "You lose them unless you have another copy.", "Large videos are listed one by one under Large files. Look through the rest under Many small files, for example by year."),
    )

    /** What goes with an app when it holds something people do not expect to lose. */
    fun loss(a: AppInfo): String? {
        if (a.id.startsWith("com.whatsapp")) return "Your chats go too. You only get back what is in your last WhatsApp backup, so check that first."
        val n = (a.id + " " + a.label).lowercase()
        if (listOf("authenticator", "authy", ".otp", "2fas").any { it in n }) return "It may hold the codes you sign in with. Without them you can be locked out of your accounts, so move them first."
        if (listOf("wallet", "bank").any { it in n }) return "You have to register again, and cards or accounts saved only here are gone."
        return null
    }

    /** Where well-known apps clear their own large files, which keeps you signed in. */
    val inside = mapOf(
        "org.telegram.messenger" to "In Telegram, open Settings, Data and storage, Storage usage, and clear the cache. You stay signed in and nothing is lost from the cloud.",
        "com.google.android.youtube" to "In YouTube, open You, then Downloads, to remove saved videos.",
        "com.google.android.apps.youtube.music" to "In YouTube Music, open Settings, Downloads and storage, to remove saved songs.",
        "com.google.android.apps.maps" to "In Maps, tap your picture, then Offline maps, to remove saved areas.",
        "com.spotify.music" to "In Spotify, open Settings, Storage, to remove downloads.",
        "com.netflix.mediaclient" to "In Netflix, open Downloads to remove saved films.",
        "com.whatsapp" to "This holds your chats. To make it smaller, use Settings, Storage and data, in WhatsApp.",
        "com.whatsapp.w4b" to "This holds your chats. To make it smaller, use Settings, Storage and data, in WhatsApp Business.",
        "com.android.chrome" to "In Chrome, open Settings, Site settings, Data stored, to clear single sites.",
    )

    /** Null when the name does not fit. Otherwise what the star stood for, or nothing. */
    fun fits(pattern: String, name: String): String? {
        val star = pattern.indexOf('*'); if (star < 0) return if (pattern == name) "" else null
        val a = pattern.substring(0, star); val b = pattern.substring(star + 1)
        return if (name.length >= a.length + b.length && name.startsWith(a) && name.endsWith(b)) name.substring(a.length, name.length - b.length) else null
    }
}
