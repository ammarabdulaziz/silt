package com.ammarabdulaziz.silt

import android.content.Context
import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.media.ThumbnailUtils
import android.os.ParcelFileDescriptor
import android.util.LruCache
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.drawable.toBitmap
import com.ammarabdulaziz.silt.core.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.roundToInt

/** One colour with one meaning: this is on its way out. Nothing else in the app uses it. */
val leaving @Composable get() = if (isSystemInDarkTheme()) Color(0xFFF0623F) else Color(0xFFC93F1E)
val onLeaving @Composable get() = if (isSystemInDarkTheme()) Color(0xFF1B1B1C) else Color.White
val quiet @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
val panel @Composable get() = MaterialTheme.colorScheme.surfaceContainer
val line @Composable get() = MaterialTheme.colorScheme.outlineVariant
val narrow = FontFamily(Font(R.font.urbanist_medium, FontWeight.Normal), Font(R.font.urbanist_medium, FontWeight.Medium), Font(R.font.urbanist_semi_bold, FontWeight.SemiBold), Font(R.font.urbanist_bold, FontWeight.Bold))

/** Graphite, the look shared with the Mac app. The only strong colours belong to the files. */
@Composable fun Theme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val ink = Color(if (dark) 0xFFF1F2F4 else 0xFF1B2026); val soft = Color(if (dark) 0xFFAEB2B7 else 0xFF5D6268); val ground = Color(if (dark) 0xFF17191C else 0xFFF4F5F7); val card = Color(if (dark) 0xFF222528 else 0xFFFFFFFF)
    val rim = Color(if (dark) 0xFF373A3E else 0xFFE1E4E7); val press = Color(if (dark) 0xFF32353A else 0xFFE9EBEE); val act = Color(if (dark) 0xFFC8D0D9 else 0xFF1B2026); val onAct = Color(if (dark) 0xFF15191E else 0xFFFFFFFF)
    val c = (if (dark) darkColorScheme() else lightColorScheme()).copy(primary = act, onPrimary = onAct, primaryContainer = press, onPrimaryContainer = ink, secondary = act, onSecondary = onAct, secondaryContainer = press, onSecondaryContainer = ink, tertiary = act, onTertiary = onAct,
        background = ground, onBackground = ink, surface = ground, onSurface = ink, surfaceVariant = press, onSurfaceVariant = soft, surfaceContainerLowest = card, surfaceContainerLow = card, surfaceContainer = card, surfaceContainerHigh = card, surfaceContainerHighest = press,
        outline = Color(if (dark) 0xFF6E7378 else 0xFF9BA0A6), outlineVariant = rim, surfaceTint = Color.Transparent, error = ink)
    fun t(size: Int, line: Int, w: FontWeight = FontWeight.Medium) = TextStyle(fontFamily = narrow, fontSize = size.sp, lineHeight = line.sp, fontWeight = w, fontFeatureSettings = "tnum")
    MaterialTheme(c, typography = Typography(headlineMedium = t(28, 34, FontWeight.Bold), titleLarge = t(20, 26, FontWeight.Bold), titleMedium = t(16, 22, FontWeight.Bold), titleSmall = t(15, 20, FontWeight.Bold), bodyLarge = t(16, 23), bodyMedium = t(15, 20), bodySmall = t(14, 18), labelLarge = t(15, 20, FontWeight.Bold), labelMedium = t(13, 16, FontWeight.SemiBold), labelSmall = t(12, 15, FontWeight.SemiBold)), content = content)
}

/** The soft colours behind cards and small squares. */
enum class Wash(private val day: Triple<Long, Long, Long>, private val night: Triple<Long, Long, Long>) {
    Silver(Triple(0xFFE4E8EC, 0xFFF3F5F7, 0xFF47525E), Triple(0xFF43474C, 0xFF33373B, 0xFFDDE3EA)), Sky(Triple(0xFFCDF1FF, 0xFFEBFAFF, 0xFF0379AC), Triple(0xFF1B5269, 0xFF1F3844, 0xFF62CDFA)),
    Amber(Triple(0xFFFFEFD3, 0xFFFFF9EE, 0xFF9A6100), Triple(0xFF645029, 0xFF3F3829, 0xFFFFB52E)), Violet(Triple(0xFFE7DEFC, 0xFFF6F2FE, 0xFF7A4BE6), Triple(0xFF433865, 0xFF302D42, 0xFFB79CFA)), Mint(Triple(0xFFCEEFE7, 0xFFECF9F5, 0xFF0B7F63), Triple(0xFF1E5145, 0xFF203835, 0xFF2FCFA7));
    val fill @Composable get() = (if (isSystemInDarkTheme()) night else day).let { Brush.linearGradient(listOf(Color(it.first), Color(it.second))) }
    val ink @Composable get() = Color((if (isSystemInDarkTheme()) night else day).third)
}
@Composable fun Chip(icon: ImageVector, w: Wash) = Box(Modifier.size(44.dp).clip(RoundedCornerShape(13.dp)).background(w.fill), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(22.dp), tint = w.ink) }

/** The dark panel with a beam of light across it. */
fun Modifier.slab() = clip(RoundedCornerShape(28.dp)).drawBehind {
    drawRect(Brush.linearGradient(listOf(Color(0xFF434950), Color(0xFF24282D))))
    drawRect(Brush.radialGradient(listOf(Color(0xFF6D7681), Color(0x006D7681)), Offset(size.width * 0.78f, 0f), size.width * 0.55f))
    val run = size.height * 1.3f; val top = size.width * 0.5f + run * 0.36f
    drawPath(Path().apply { lineTo(top, 0f); lineTo(maxOf(top - run, 0f), size.height); lineTo(0f, size.height); close() }, Color.White.copy(alpha = 0.09f))
}
val onSlab = Color(0xFFD2D7DC)

/** How full the storage is. */
@Composable fun Dial(part: Float, size: Dp) = Box(Modifier.size(size, size * 0.9f).semantics(mergeDescendants = true) {}, contentAlignment = Alignment.Center) {
    Canvas(Modifier.size(size).align(Alignment.TopCenter)) {
        val w = this.size.width; val pad = w * 0.04f; val box = Size(w - pad * 2, w - pad * 2); val at = Offset(pad, pad)
        drawArc(Color.White.copy(alpha = 0.13f), 140f, 260f, false, at, box, style = Stroke(w * 0.03f, cap = StrokeCap.Round))
        drawArc(Brush.linearGradient(listOf(Color(0xFFC8D0D9), Color(0xFF87919C)), Offset(0f, w), Offset(w, 0f)), 140f, 260f * part.coerceIn(0.004f, 1f), false, at, box, style = Stroke(w * 0.058f, cap = StrokeCap.Round))
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally) { Text("${(part * 100).roundToInt()}%", color = Color.White, style = MaterialTheme.typography.headlineMedium); Text("used", color = onSlab, style = MaterialTheme.typography.bodySmall) }
}

/** One line of a list, as a card of its own. */
@Composable fun Modifier.card(go: (() -> Unit)? = null) = fillMaxWidth().padding(bottom = 8.dp).clip(RoundedCornerShape(20.dp)).background(panel).then(if (go == null) Modifier else Modifier.clickable(onClick = go))

val Category.color get() = when (this) {
    Category.Video -> Color(0xFF7E57A8); Category.Photos -> Color(0xFFA85B8C); Category.Audio -> Color(0xFF5F8238); Category.Documents -> Color(0xFF8A7A4B); Category.Installers -> Color(0xFFAD7A1F); Category.Chats -> Color(0xFF24877A)
    Category.Models -> Color(0xFF5C5FB5); Category.Apps -> Color(0xFF6B7A8C); Category.AppData -> Color(0xFF7D6C60); Category.Backups -> Color(0xFF8E6238); Category.System -> Color(0xFF707070)
}
val Category.icon: ImageVector get() = when (this) {
    Category.Video -> Icons.Outlined.Movie; Category.Photos -> Icons.Outlined.Image; Category.Audio -> Icons.Outlined.MusicNote; Category.Documents -> Icons.Outlined.Description; Category.Installers -> Icons.Outlined.Inventory2; Category.Chats -> Icons.Outlined.Forum
    Category.Models -> Icons.Outlined.Psychology; Category.Apps -> Icons.Outlined.Apps; Category.AppData -> Icons.Outlined.Settings; Category.Backups -> Icons.Outlined.History; Category.System -> Icons.Outlined.PhoneAndroid
}
/** Largest first, with Android last because there is nothing to do there. */
fun Inventory.order() = Category.entries.sortedByDescending { if (it == Category.System) -1 else bytes(it) }.filter { bytes(it) > 0 }
val Verdict.label get() = when (this) { Verdict.Safe -> "Rebuilds itself"; Verdict.Yours -> "Your decision"; Verdict.Keep -> "Silt keeps this" }
val Verdict.icon get() = when (this) { Verdict.Safe -> Icons.Outlined.Autorenew; Verdict.Yours -> Icons.Outlined.PanTool; Verdict.Keep -> Icons.Outlined.Lock }

/** Small pictures of files and the icons of apps, made on the phone and kept only in memory. */
object Pictures {
    private val kept = object : LruCache<String, ImageBitmap>(48 shl 20) { override fun sizeOf(k: String, v: ImageBitmap) = v.width * v.height * 4 }
    private val gate = Dispatchers.IO.limitedParallelism(4)
    fun ready(path: String, px: Int) = kept.get("$px $path")
    suspend fun of(c: Context, path: String, px: Int): ImageBitmap? = ready(path, px) ?: withContext(gate) {
        val f = File(path); val s = android.util.Size(px, px); val pm = c.packageManager
        val b: Bitmap? = runCatching {
            val app = Act.of(path).let { (it as? Act.Uninstall)?.id ?: (it as? Act.ClearByHand)?.id }
            if (app != null) pm.getApplicationIcon(app).toBitmap(px, px) else when (Kind.of(f.name)) {
                Kind.Image -> ThumbnailUtils.createImageThumbnail(f, s, null)
                Kind.Video -> ThumbnailUtils.createVideoThumbnail(f, s, null)
                Kind.Audio -> ThumbnailUtils.createAudioThumbnail(f, s, null)
                else -> when (ending(f.name)) {
                    "apk" -> pm.getPackageArchiveInfo(path, 0)?.applicationInfo?.apply { sourceDir = path; publicSourceDir = path }?.loadIcon(pm)?.toBitmap(px, px)
                    "pdf" -> ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY).use { fd -> PdfRenderer(fd).use { r -> r.openPage(0).use { p -> Bitmap.createBitmap(px, maxOf(1, minOf(px * 2, px * p.height / p.width)), Bitmap.Config.ARGB_8888).also { it.eraseColor(-1); p.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY) } } } }
                    else -> null
                }
            }
        }.getOrNull()
        b?.asImageBitmap()?.also { kept.put("$px $path", it) }
    }
}

@Composable fun Picture(path: String, category: Category, modifier: Modifier, folder: Boolean = false, px: Int = 200, glyph: Dp = 22.dp, fit: Boolean = false) {
    val c = LocalContext.current; var image by remember(path) { mutableStateOf(Pictures.ready(path, px)) }
    if (!folder) LaunchedEffect(path) { if (image == null) image = Pictures.of(c, path, px) }
    val app = path.startsWith("apps/") && path != CACHES
    Box(modifier.clip(RoundedCornerShape(12.dp)).background(if (app && image != null) Color.Transparent else MaterialTheme.colorScheme.surfaceVariant).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        val b = image
        if (b != null) Image(b, null, Modifier.fillMaxSize(), contentScale = if (app || fit) ContentScale.Fit else ContentScale.Crop)
        else Icon(if (folder) Icons.Outlined.Folder else if (path == CACHES) Icons.Outlined.Autorenew else category.icon, null, Modifier.size(glyph), tint = quiet)
    }
}

@Composable fun Title(title: String, detail: String? = null, bytes: Long? = null) = Column(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
    Text(title, style = MaterialTheme.typography.headlineMedium)
    if (bytes != null && bytes > 0) Text(bytes.sizeText, style = MaterialTheme.typography.titleLarge)
    if (detail != null) Text(detail, color = quiet, style = MaterialTheme.typography.bodyLarge)
}
@Composable fun Heading(t: String, modifier: Modifier = Modifier) = Text(t, modifier.padding(top = 24.dp, bottom = 8.dp), style = MaterialTheme.typography.titleLarge)
@Composable fun Hair(start: Dp = 0.dp) = HorizontalDivider(Modifier.padding(start = start), color = MaterialTheme.colorScheme.outlineVariant)
@Composable fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) = Column(modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(panel).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
@Composable fun Doing(t: String, modifier: Modifier = Modifier) = Row(modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) { CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Text(t, color = quiet) }

@Composable fun Main(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, go: () -> Unit) = Button(go, modifier.heightIn(min = 48.dp), enabled, shape = RoundedCornerShape(14.dp)) { Text(text) }
@Composable fun Plain(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, go: () -> Unit) = OutlinedButton(go, modifier.heightIn(min = 40.dp), enabled, shape = RoundedCornerShape(14.dp), border = BorderStroke(1.dp, line), colors = ButtonDefaults.outlinedButtonColors(containerColor = panel, contentColor = MaterialTheme.colorScheme.onSurface), contentPadding = PaddingValues(horizontal = 14.dp)) { Text(text, maxLines = 1) }
/** For removing, and for nothing else. */
@Composable fun Leave(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, go: () -> Unit) = Button(go, modifier.heightIn(min = 48.dp), enabled, shape = RoundedCornerShape(14.dp), colors = ButtonDefaults.buttonColors(containerColor = leaving, contentColor = onLeaving)) { Text(text) }
@Composable fun OnList(enabled: Boolean = true, go: () -> Unit) = TextButton(go, Modifier.heightIn(min = 40.dp), enabled, colors = ButtonDefaults.textButtonColors(contentColor = leaving, disabledContentColor = leaving)) { Icon(Icons.Filled.CheckCircle, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text("On the list") }

/** Puts something on the list, and shows that it is there. */
@Composable fun Add(m: Model, i: Item) {
    val on = m.covered(i.path)
    if (i.byHand || !i.canGo) { Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) { if (i.verdict == Verdict.Keep) Icon(Icons.Outlined.Lock, "${i.title} is kept", Modifier.size(20.dp), tint = quiet) else Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = quiet) }; return }
    IconButton({ m.toggle(listOf(i)) }, enabled = !on || m.inBasket(i)) { Icon(if (on) Icons.Filled.CheckCircle else Icons.Outlined.AddCircleOutline, if (on) "Take ${i.title} off the list" else "Add ${i.title} to the list", tint = if (on) leaving else quiet) }
}

@Composable fun ItemRow(m: Model, i: Item, indent: Dp = 0.dp, sub: String? = null) = Row(Modifier.padding(start = indent).card { m.focus = i }.heightIn(min = 64.dp).padding(start = 12.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    Picture(i.path, i.category, Modifier.size(42.dp), i.isFolder)
    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
        val named = !i.isFolder && i.path != CACHES && i.app == null
        Text(i.title, maxLines = if (named) 1 else 2, overflow = if (named) TextOverflow.MiddleEllipsis else TextOverflow.Ellipsis)
        Text(sub ?: i.note ?: (i.opened ?: i.changed)?.let { (if (i.opened != null) "Opened " else "Changed ") + ago(it) } ?: i.verdict.label, color = quiet, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    Text(i.bytes.sizeText, style = MaterialTheme.typography.titleSmall)
    Add(m, i)
}

/** A heading that folds what is under it. */
@Composable fun FoldHead(title: String, detail: String?, bytes: Long?, open: Boolean, lead: (@Composable () -> Unit)? = null, toggle: () -> Unit) {
    val turn by animateFloatAsState(if (open) 90f else 0f, label = "turn")
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(onClickLabel = if (open) "Hide the list" else "Show the list", onClick = toggle).padding(vertical = 14.dp).then(if (lead == null) Modifier else Modifier.padding(horizontal = 12.dp)), verticalAlignment = Alignment.CenterVertically) {
        if (lead != null) lead() else Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.rotate(turn), tint = quiet)
        Column(Modifier.weight(1f).padding(horizontal = if (lead == null) 8.dp else 12.dp)) { Text(title, style = MaterialTheme.typography.titleMedium); if (detail != null) Text(detail, color = quiet, style = MaterialTheme.typography.bodyMedium) }
        if (bytes != null && bytes > 0) Text(bytes.sizeText, style = MaterialTheme.typography.titleSmall)
        if (lead != null) Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.rotate(turn), tint = quiet)
    }
}

/** A choice from a short list, in one small button. */
@Composable fun <T> Choose(now: T, all: List<Pair<T, String>>, short: String? = null, pick: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box { OutlinedButton({ open = true }, Modifier.heightIn(min = 40.dp), shape = RoundedCornerShape(14.dp), border = BorderStroke(1.dp, line), colors = ButtonDefaults.outlinedButtonColors(containerColor = panel, contentColor = MaterialTheme.colorScheme.onSurface), contentPadding = PaddingValues(start = 14.dp, end = 10.dp)) { Text(short ?: all.firstOrNull { it.first == now }?.second ?: "", maxLines = 1); Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(18.dp), tint = quiet) }
        DropdownMenu(open, { open = false }) { all.forEach { (v, t) -> DropdownMenuItem({ Text(t) }, { open = false; pick(v) }, trailingIcon = { if (v == now) Icon(Icons.Outlined.Check, null) }) } } }
}
