package studio.aceskills.qushi.ui

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import studio.aceskills.qushi.camera.CameraViewModel
import studio.aceskills.qushi.camera.DeviceModelResolver
import studio.aceskills.qushi.camera.VariableApertureStop
import studio.aceskills.qushi.camera.VideoQualityOption
import studio.aceskills.qushi.camera.XiaomiExtensionOption
import studio.aceskills.qushi.media.*
import studio.aceskills.qushi.model.FramingGuide
import studio.aceskills.qushi.model.PhotoRatio
import studio.aceskills.qushi.model.ShutterMode
import java.util.*
import kotlin.math.abs
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsSheet(
    viewModel: CameraViewModel,
    appearance: CameraAppearance,
    onOpenCollage: () -> Unit,
    onDismiss: () -> Unit
) {
    val state by viewModel.state.collectAsState()

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = appearance.canvasBackground,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.90f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("拍摄设置", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = appearance.primaryText)
                Spacer(Modifier.weight(1f))
                Text("完成", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = appearance.accent, modifier = Modifier.clickable(onClick = onDismiss))
            }

            // 1. Xiaomi 14 Ultra Hardware Engine Card
            SettingsCard("${state.hardwareProfile.marketName} · 相机硬件引擎", appearance) {
                Text(
                    text = state.hardwareProfile.hardwareSummary,
                    fontSize = 11.5.sp,
                    fontFamily = FontFamily.Monospace,
                    color = appearance.secondaryText
                )
                if (state.hardwareProfile.supportsVariableAperture) {
                    ChipSelectorRow(
                        title = "一英寸主摄物理可变光圈（1× / 2×）",
                        options = VariableApertureStop.entries.map { it to it.label },
                        selected = state.variableAperture,
                        appearance = appearance,
                        onSelect = viewModel::setVariableAperture
                    )
                }
                if (state.hardwareProfile.supportedExtensions.size > 1) {
                    ChipSelectorRow(
                        title = "小米原厂硬件画质扩展（CameraX OEM）",
                        options = state.hardwareProfile.supportedExtensions.map { it to it.title },
                        selected = state.extensionOption,
                        appearance = appearance,
                        onSelect = viewModel::setExtensionOption
                    )
                }
                ChipSelectorRow(
                    title = "录像清晰度",
                    options = VideoQualityOption.entries.map { it to it.title },
                    selected = state.videoQuality,
                    appearance = appearance,
                    onSelect = viewModel::setVideoQuality
                )
                ToggleRow(
                    "OIS 光学防抖与预览防抖",
                    state.oisEnabled,
                    appearance
                ) { viewModel.setOisEnabled(it) }
            }

            // 2. Creative tools
            SettingsCard("创意工具", appearance) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenCollage() }
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Icon(Icons.Rounded.GridView, null, tint = appearance.accent)
                    Text("美丽时刻 · 拼图工坊", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = appearance.primaryText)
                    Spacer(Modifier.weight(1f))
                    Icon(Icons.Rounded.ChevronRight, null, tint = appearance.secondaryText)
                }
            }

            // 2. AI Smart Assist
            SettingsCard("AI 智能辅助", appearance) {
                ToggleRow("显示姿势参考", state.poseEnabled, appearance) { viewModel.togglePoseEnabled(it) }
                ToggleRow("AI 智能识景推荐", state.aiSceneEnabled, appearance, enabled = state.poseEnabled && !state.videoMode) { viewModel.setAiSceneEnabled(it) }
                ToggleRow("AI 自动切换姿势", state.aiAutoApplyPose, appearance, enabled = state.poseEnabled && state.aiSceneEnabled && !state.videoMode) { viewModel.setAiAutoApplyPose(it) }
                ToggleRow("水平仪与大长腿仰拍引导", state.levelGuideEnabled, appearance) { viewModel.setLevelGuideEnabled(it) }
                ToggleRow("闭眼防废片检测", state.blinkGuardEnabled, appearance, enabled = !state.videoMode) { viewModel.setBlinkGuardEnabled(it) }
                ToggleRow("微笑自动抓拍", state.smileShutterEnabled, appearance, enabled = !state.videoMode) { viewModel.setSmileShutterEnabled(it) }
                ToggleRow("智能姿势提示", state.guidanceEnabled, appearance) { viewModel.setGuidanceEnabled(it) }
                ToggleRow("中文语音播报引导", state.voiceEnabled, appearance, enabled = state.guidanceEnabled && !state.videoMode) { viewModel.setVoiceEnabled(it) }
                ChipSelectorRow(
                    title = "自动快门模式",
                    options = ShutterMode.entries.map { it to it.label },
                    selected = state.shutterMode,
                    appearance = appearance,
                    onSelect = viewModel::setShutterMode
                )
            }

            // 3. Film, Date Stamp & EXIF Frames
            SettingsCard("CCD 胶片与水印边框", appearance) {
                ToggleRow(
                    "日期水印（${PhotoProcessor.dateStampLabel(Date(), state.dateStampStyle)}）",
                    state.dateStampEnabled,
                    appearance
                ) { viewModel.setDateStampEnabled(it) }
                if (state.dateStampEnabled) {
                    ChipSelectorRow(
                        title = "日期水印样式",
                        options = DateStampStyle.entries.map { it to it.title },
                        selected = state.dateStampStyle,
                        appearance = appearance,
                        onSelect = viewModel::setDateStampStyle
                    )
                }
                ChipSelectorRow(
                    title = "拍照自动 EXIF 摄影边框",
                    options = PhotoFrameStyle.entries.map { it to it.title },
                    selected = state.autoExifFrameStyle,
                    appearance = appearance,
                    onSelect = viewModel::setAutoExifFrameStyle
                )
                if (state.film != Film.ORIGINAL) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth()) {
                            Text("当前滤镜强度（${state.film.title}）", fontSize = 13.sp, color = appearance.primaryText)
                            Spacer(Modifier.weight(1f))
                            Text("${(state.filmIntensity * 100).roundToInt()}%", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = appearance.accent)
                        }
                        Slider(
                            value = state.filmIntensity,
                            onValueChange = viewModel::setFilmIntensity,
                            valueRange = 0.2f..1.0f,
                            colors = SliderDefaults.colors(activeTrackColor = appearance.accent, thumbColor = appearance.accent)
                        )
                    }
                }
            }

            // 4. UI & Capture
            SettingsCard("界面与拍摄", appearance) {
                ToggleRow("底栏显示画幅快捷钮", state.showDeckQuickShortcuts, appearance) { viewModel.setShowDeckQuickShortcuts(it) }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(Modifier.fillMaxWidth()) {
                        Text("底栏面板透明度", fontSize = 13.5.sp, color = appearance.primaryText)
                        Spacer(Modifier.weight(1f))
                        Text("${(state.deckOpacity * 100).roundToInt()}%", fontSize = 12.5.sp, fontFamily = FontFamily.Monospace, color = appearance.accent)
                    }
                    Slider(
                        value = state.deckOpacity,
                        onValueChange = viewModel::setDeckOpacity,
                        valueRange = 0.15f..1.0f,
                        colors = SliderDefaults.colors(activeTrackColor = appearance.accent, thumbColor = appearance.accent)
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for ((label, v) in listOf("极透 25%" to 0.25f, "通透 60%" to 0.60f, "经典 88%" to 0.88f)) {
                            val active = abs(state.deckOpacity - v) < 0.04f
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (active) appearance.accent else appearance.panelSurface)
                                    .clickable { viewModel.playTick(); viewModel.setDeckOpacity(v) }
                                    .padding(horizontal = 10.dp, vertical = 5.dp)
                            ) {
                                Text(label, fontSize = 11.5.sp, fontWeight = if (active) FontWeight.Bold else FontWeight.Medium, color = if (active) appearance.accentText else appearance.primaryText)
                            }
                        }
                    }
                }
                ChipSelectorRow(
                    title = "构图辅助线",
                    options = FramingGuide.entries.map { it to it.label },
                    selected = state.framingGuide,
                    appearance = appearance,
                    onSelect = viewModel::setFramingGuide
                )
                ChipSelectorRow(
                    title = "照片比例",
                    options = PhotoRatio.entries.map { it to it.label },
                    selected = state.photoRatio,
                    appearance = appearance,
                    onSelect = viewModel::setPhotoRatio
                )
                ToggleRow("闪光灯", state.flashOn, appearance, enabled = !state.videoMode && !state.frontFacing) { viewModel.setFlashOn(it) }
                ToggleRow("夜间补光灯", state.torchOn, appearance, enabled = !state.frontFacing) { viewModel.setTorchOn(it) }
                ChipSelectorRow(
                    title = "倒计时",
                    options = listOf(0 to "关闭", 3 to "3 秒", 5 to "5 秒", 10 to "10 秒"),
                    selected = state.timerSeconds,
                    appearance = appearance,
                    onSelect = viewModel::setTimerSeconds
                )
                if (state.exposureRange.last > state.exposureRange.first) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth()) {
                            Text("曝光补偿（1/6 EV 精细步进）", fontSize = 13.5.sp, color = appearance.primaryText)
                            Spacer(Modifier.weight(1f))
                            Text(
                                DeviceModelResolver.formatEvValue(state.exposureIndex, state.exposureStep),
                                fontFamily = FontFamily.Monospace,
                                color = appearance.accent,
                                fontSize = 12.5.sp
                            )
                            Spacer(Modifier.width(8.dp))
                            Text("重置", fontSize = 12.sp, color = appearance.secondaryText, modifier = Modifier.clickable { viewModel.setExposureIndex(0) })
                        }
                        Slider(
                            value = state.exposureIndex.toFloat(),
                            onValueChange = { viewModel.setExposureIndex(it.roundToInt()) },
                            valueRange = state.exposureRange.first.toFloat()..state.exposureRange.last.toFloat(),
                            colors = SliderDefaults.colors(activeTrackColor = appearance.accent, thumbColor = appearance.accent)
                        )
                    }
                }
            }

            Spacer(Modifier.height(20.dp))
        }
    }
}

@Composable
private fun SettingsCard(title: String, appearance: CameraAppearance, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = appearance.secondaryText, modifier = Modifier.padding(start = 4.dp))
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .background(appearance.elevatedSurface)
                .border(0.7.dp, appearance.border, RoundedCornerShape(16.dp))
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            content = content
        )
    }
}

@Composable
private fun ToggleRow(
    title: String,
    checked: Boolean,
    appearance: CameraAppearance,
    enabled: Boolean = true,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            title,
            fontSize = 13.5.sp,
            color = if (enabled) appearance.primaryText else appearance.secondaryText.copy(alpha = 0.55f),
            modifier = Modifier.weight(1f)
        )
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedThumbColor = appearance.accentText,
                checkedTrackColor = appearance.accent
            )
        )
    }
}

@Composable
private fun <T> ChipSelectorRow(
    title: String,
    options: List<Pair<T, String>>,
    selected: T,
    appearance: CameraAppearance,
    onSelect: (T) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, fontSize = 13.sp, color = appearance.primaryText)
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(options) { (value, label) ->
                val active = value == selected
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (active) appearance.accent else appearance.panelSurface)
                        .clickable { onSelect(value) }
                        .padding(horizontal = 11.dp, vertical = 6.dp)
                ) {
                    Text(
                        label,
                        fontSize = 11.5.sp,
                        fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                        color = if (active) appearance.accentText else appearance.primaryText
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CaptureReviewSheet(
    thumbnail: Bitmap?,
    exif: PhotoExifSummary?,
    blinkWarning: Boolean,
    appearance: CameraAppearance,
    onOpenCollage: () -> Unit,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var selectedFrame by remember { mutableStateOf(PhotoFrameStyle.NONE) }
    var framedBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var statusText by remember { mutableStateOf("") }

    LaunchedEffect(selectedFrame, thumbnail) {
        if (selectedFrame == PhotoFrameStyle.NONE || thumbnail == null) {
            framedBitmap = null
        } else {
            val summary = exif ?: PhotoExifSummary("Xiaomi 14 Ultra", "", "", "", "", "乐拍", "")
            framedBitmap = withContext(Dispatchers.Default) {
                PhotoProcessor.renderExifFrame(thumbnail, summary, selectedFrame, maxDimension = 2000)
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = appearance.canvasBackground,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.88f)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("最近成片", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = appearance.primaryText)
                Spacer(Modifier.weight(1f))
                Text("完成", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = appearance.accent, modifier = Modifier.clickable(onClick = onDismiss))
            }

            if (blinkWarning) {
                Text(
                    "检测到可能有人眨眼，建议补拍一张",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = appearance.accentText,
                    modifier = Modifier
                        .background(appearance.accent.copy(alpha = 0.92f), CircleShape)
                        .padding(horizontal = 12.dp, vertical = 6.dp)
                )
            }

            val preview = if (selectedFrame == PhotoFrameStyle.NONE) thumbnail else (framedBitmap ?: thumbnail)
            Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (preview != null) {
                    Image(
                        bitmap = preview.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize().clip(RoundedCornerShape(14.dp))
                    )
                } else {
                    Text("暂无成片预览", color = appearance.secondaryText)
                }
            }

            if (exif != null) {
                Text(
                    "${exif.model} · ${exif.compactSubtitle}",
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = appearance.secondaryText,
                    textAlign = TextAlign.Center,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.fillMaxWidth()
                )
            }

            // Live 4-style EXIF photography frame selector
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(PhotoFrameStyle.entries) { style ->
                    val active = style == selectedFrame
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (active) appearance.accent else appearance.panelSurface)
                            .border(0.6.dp, if (active) Color.Transparent else appearance.border, CircleShape)
                            .clickable { selectedFrame = style }
                            .padding(horizontal = 10.dp, vertical = 7.dp)
                    ) {
                        Text(
                            style.title,
                            fontSize = 11.5.sp,
                            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                            color = if (active) appearance.accentText else appearance.primaryText
                        )
                    }
                }
            }

            if (statusText.isNotEmpty()) {
                Text(statusText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = appearance.accent)
            } else {
                Text("原图已存入系统相册（Pictures/乐拍）", fontSize = 12.sp, color = appearance.secondaryText)
            }

            Row(modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (selectedFrame != PhotoFrameStyle.NONE && framedBitmap != null) {
                    Button(
                        onClick = {
                            scope.launch {
                                val saved = withContext(Dispatchers.IO) {
                                    PhotoProcessor.saveBitmapToGallery(
                                        context = context,
                                        bitmap = framedBitmap!!,
                                        prefix = "LePai_Frame",
                                        exifSummary = exif
                                    )
                                }
                                statusText = if (saved != null) "边框版已存入系统相册" else "保存失败"
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText),
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.weight(1f).height(46.dp)
                    ) {
                        Text("保存边框版", fontWeight = FontWeight.Bold)
                    }
                    OutlinedButton(
                        onClick = {
                            val bmp = framedBitmap ?: return@OutlinedButton
                            val file = PhotoProcessor.writeCacheJpegForShare(context, bmp)
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                            val intent = Intent(Intent.ACTION_SEND).apply {
                                type = "image/jpeg"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            context.startActivity(Intent.createChooser(intent, "分享带边框成片"))
                        },
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.height(46.dp)
                    ) {
                        Icon(Icons.Rounded.Share, null, tint = appearance.primaryText)
                    }
                } else {
                    Button(
                        onClick = onOpenCollage,
                        colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText),
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.fillMaxWidth().height(46.dp)
                    ) {
                        Text("制作杂志拼图相纸", fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CollageStudioSheet(
    initialPhotos: List<Bitmap>,
    latestExif: PhotoExifSummary?,
    appearance: CameraAppearance,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var photos by remember { mutableStateOf(initialPhotos.take(4)) }
    var layout by remember { mutableStateOf(CollageLayout.POLAROID) }
    var palette by remember { mutableStateOf(CollagePalette.CREAM) }
    var headline by remember { mutableStateOf("BEAUTIFUL MOMENTS") }
    var subtitle by remember { mutableStateOf("今日出片记录") }
    var includeDate by remember { mutableStateOf(true) }
    var preview by remember { mutableStateOf<Bitmap?>(null) }
    var status by remember { mutableStateOf("") }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(4)) { uris ->
        if (uris.isNotEmpty()) {
            scope.launch(Dispatchers.IO) {
                val loaded = uris.mapNotNull { u ->
                    runCatching { context.contentResolver.openInputStream(u)?.use { BitmapFactory.decodeStream(it) } }.getOrNull()
                }
                withContext(Dispatchers.Main) {
                    photos = (loaded + photos).take(4)
                }
            }
        }
    }

    LaunchedEffect(photos, layout, palette, headline, subtitle, includeDate) {
        preview = if (photos.isEmpty()) null else withContext(Dispatchers.Default) {
            PhotoProcessor.renderCollage(photos, layout, palette, headline, subtitle, includeDate, width = 900)
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = appearance.canvasBackground,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("关闭", color = appearance.primaryText, modifier = Modifier.clickable(onClick = onDismiss))
                Spacer(Modifier.weight(1f))
                Text("美丽时刻 · 拼图", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = appearance.primaryText)
                Spacer(Modifier.weight(1f))
                Text(
                    "选图",
                    color = appearance.accent,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.clickable {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    }
                )
            }

            Box(
                modifier = Modifier.fillMaxWidth().height(310.dp),
                contentAlignment = Alignment.Center
            ) {
                if (preview != null) {
                    Image(
                        bitmap = preview!!.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize().clip(RoundedCornerShape(14.dp))
                    )
                } else {
                    Text("点右上角「选图」挑 1–4 张照片生成杂志相纸", color = appearance.secondaryText, fontSize = 13.sp)
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                for (opt in CollageLayout.entries) {
                    val active = layout == opt
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (active) appearance.accent else appearance.panelSurface)
                            .clickable { layout = opt }
                            .padding(vertical = 9.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(opt.title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = if (active) appearance.accentText else appearance.primaryText)
                    }
                }
            }

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("底色", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = appearance.primaryText)
                for (p in CollagePalette.entries) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(CircleShape)
                            .background(Color(p.bgColor))
                            .border(if (palette == p) 2.5.dp else 1.dp, if (palette == p) appearance.accent else appearance.border, CircleShape)
                            .clickable { palette = p }
                    )
                }
                Spacer(Modifier.weight(1f))
                Text("日期", fontSize = 12.sp, color = appearance.secondaryText)
                Switch(checked = includeDate, onCheckedChange = { includeDate = it })
            }

            OutlinedTextField(
                value = headline,
                onValueChange = { headline = it },
                label = { Text("主标题") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = subtitle,
                    onValueChange = { subtitle = it },
                    label = { Text("副标题") },
                    singleLine = true,
                    modifier = Modifier.weight(1f)
                )
                if (latestExif != null) {
                    Button(
                        onClick = { subtitle = "${latestExif.model} · ${latestExif.compactSubtitle}" },
                        colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText),
                        shape = RoundedCornerShape(10.dp)
                    ) {
                        Text("填入 EXIF", fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
                    }
                }
            }

            if (status.isNotEmpty()) {
                Text(status, color = appearance.accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }

            Button(
                onClick = {
                    if (photos.isEmpty()) return@Button
                    scope.launch {
                        val hd = withContext(Dispatchers.Default) {
                            PhotoProcessor.renderCollage(photos, layout, palette, headline, subtitle, includeDate, width = 1800)
                        }
                        val uri = withContext(Dispatchers.IO) {
                            PhotoProcessor.saveBitmapToGallery(context, hd, "LePai_Collage")
                        }
                        status = if (uri != null) "高清拼图已存入相册" else "保存失败"
                    }
                },
                enabled = photos.isNotEmpty(),
                colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText),
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) {
                Text("保存 1800px 高清拼图到相册", fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}
