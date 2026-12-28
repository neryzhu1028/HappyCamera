package studio.aceskills.qushi.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import studio.aceskills.qushi.camera.CameraViewModel
import studio.aceskills.qushi.model.PoseScene
import studio.aceskills.qushi.model.PoseTemplate

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PoseGallerySheet(
    viewModel: CameraViewModel,
    appearance: CameraAppearance,
    onDismiss: () -> Unit
) {
    val state by viewModel.state.collectAsState()
    var selectedScene by remember { mutableStateOf(PoseScene.ALL) }
    var peopleFilter by remember { mutableStateOf("不限") }
    var query by remember { mutableStateOf("") }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            viewModel.importPoseFromUri(uri)
            onDismiss()
        }
    }

    val sceneCounts = remember(state.templates, state.favorites) {
        PoseScene.entries.associateWith { sc -> state.templates.count { sc.matches(it, state.favorites) } }
    }

    val visiblePoses = remember(state.templates, state.favorites, selectedScene, peopleFilter, query) {
        val terms = query.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        state.templates.filter { t ->
            if (!selectedScene.matches(t, state.favorites)) return@filter false
            if (!t.matchesQuery(terms)) return@filter false
            when (peopleFilter) {
                "单人" -> t.personCount == 1
                "双人" -> t.personCount == 2
                "多人" -> t.personCount >= 3
                "手动" -> t.referenceOnly == true
                else -> true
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
                .fillMaxHeight(0.92f)
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            // Header
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("关闭", color = appearance.primaryText, fontSize = 14.sp, modifier = Modifier.clickable(onClick = onDismiss))
                Spacer(Modifier.weight(1f))
                Text("姿势库", color = appearance.primaryText, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    modifier = Modifier.clickable {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    }
                ) {
                    Icon(Icons.Rounded.Add, null, tint = appearance.primaryText, modifier = Modifier.size(18.dp))
                    Text("导入", color = appearance.primaryText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }

            // Search bar
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = {
                    Text(
                        "搜索场景或动作（情侣、咖啡、夜景、孕妇照）",
                        fontSize = 12.5.sp,
                        color = appearance.secondaryText,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                },
                singleLine = true,
                leadingIcon = { Icon(Icons.Rounded.Search, null, tint = appearance.secondaryText) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { query = "" }) {
                            Icon(Icons.Rounded.Close, null, tint = appearance.secondaryText)
                        }
                    }
                },
                shape = RoundedCornerShape(12.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedContainerColor = appearance.elevatedSurface,
                    unfocusedContainerColor = appearance.elevatedSurface,
                    focusedTextColor = appearance.primaryText,
                    unfocusedTextColor = appearance.primaryText,
                    focusedBorderColor = appearance.accent,
                    unfocusedBorderColor = appearance.border
                ),
                modifier = Modifier.fillMaxWidth()
            )

            // AI Detected current scene quick shortcut
            val detected = state.sceneRecommendation?.detection
            if (detected != null && selectedScene != detected.scene) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(appearance.elevatedSurface)
                        .border(0.9.dp, appearance.accent.copy(alpha = 0.5f), RoundedCornerShape(12.dp))
                        .clickable {
                            viewModel.playTick()
                            selectedScene = detected.scene
                        }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.AutoAwesome, null, tint = appearance.accent, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "AI 识别当前为「${detected.scene.title}」",
                        color = appearance.primaryText,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.weight(1f)
                    )
                    Text(
                        "点此直达",
                        color = appearance.accentText,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier
                            .background(appearance.accent, CircleShape)
                            .padding(horizontal = 9.dp, vertical = 3.dp)
                    )
                }
            }

            // 2-row 13 AI scene chips
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                SceneChipRow(
                    scenes = PoseScene.topRowOrder.filter { it == PoseScene.ALL || it == PoseScene.FAVORITE || (sceneCounts[it] ?: 0) > 0 },
                    selected = selectedScene,
                    counts = sceneCounts,
                    appearance = appearance,
                    onSelect = { viewModel.playTick(); selectedScene = it }
                )
                SceneChipRow(
                    scenes = PoseScene.bottomRowOrder.filter { (sceneCounts[it] ?: 0) > 0 },
                    selected = selectedScene,
                    counts = sceneCounts,
                    appearance = appearance,
                    onSelect = { viewModel.playTick(); selectedScene = it }
                )
            }

            // People count segmented strip + total count
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                for (opt in listOf("不限", "单人", "双人", "多人", "手动")) {
                    val active = peopleFilter == opt
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(30.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(if (active) appearance.accent else appearance.panelSurface)
                            .clickable { viewModel.playTick(); peopleFilter = opt },
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            opt,
                            fontSize = 11.5.sp,
                            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                            color = if (active) appearance.accentText else appearance.primaryText
                        )
                    }
                }
            }

            Text("${visiblePoses.size} 组参考", fontSize = 12.sp, color = appearance.secondaryText)

            // 3-column pose grid
            LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                items(visiblePoses, key = { it.id }) { template ->
                    PoseGridCard(
                        template = template,
                        model = viewModel.resolveAssetFileOrPath(template.image),
                        isChosen = state.poseEnabled && state.selectedPose?.id == template.id,
                        isFavorite = state.favorites.contains(template.id),
                        appearance = appearance,
                        onSelect = {
                            viewModel.playTick()
                            viewModel.selectPose(template, manual = true)
                            onDismiss()
                        },
                        onToggleFav = { viewModel.toggleFavorite(template) }
                    )
                }
            }

            // Bottom quick clear / toggle bar
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally)
            ) {
                Button(
                    onClick = { viewModel.togglePoseEnabled(); onDismiss() },
                    colors = ButtonDefaults.buttonColors(containerColor = appearance.accent, contentColor = appearance.accentText),
                    shape = CircleShape
                ) {
                    Text(if (state.poseEnabled) "暂时关闭姿势参考" else "恢复姿势参考", fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
                }
                OutlinedButton(
                    onClick = { viewModel.selectPose(null); onDismiss() },
                    shape = CircleShape,
                    border = BorderStroke(0.8.dp, appearance.border)
                ) {
                    Text("清除当前参考", fontSize = 12.5.sp, color = appearance.primaryText)
                }
            }
        }
    }
}

@Composable
private fun SceneChipRow(
    scenes: List<PoseScene>,
    selected: PoseScene,
    counts: Map<PoseScene, Int>,
    appearance: CameraAppearance,
    onSelect: (PoseScene) -> Unit
) {
    LazyRow(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        items(scenes) { sc ->
            val active = sc == selected
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (active) appearance.accent else appearance.panelSurface)
                    .clickable { onSelect(sc) }
                    .padding(horizontal = 11.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Text(
                    sc.title,
                    fontSize = 12.sp,
                    fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                    color = if (active) appearance.accentText else appearance.primaryText
                )
                if (sc != PoseScene.ALL) {
                    Text(
                        "${counts[sc] ?: 0}",
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        color = (if (active) appearance.accentText else appearance.secondaryText).copy(alpha = 0.8f)
                    )
                }
            }
        }
    }
}

@Composable
private fun PoseGridCard(
    template: PoseTemplate,
    model: Any?,
    isChosen: Boolean,
    isFavorite: Boolean,
    appearance: CameraAppearance,
    onSelect: () -> Unit,
    onToggleFav: () -> Unit
) {
    Column(modifier = Modifier.clickable(onClick = onSelect)) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(132.dp)
                .clip(RoundedCornerShape(13.dp))
                .background(appearance.panelSurface)
                .border(if (isChosen) 2.2.dp else 0.7.dp, if (isChosen) appearance.accent else appearance.border, RoundedCornerShape(13.dp))
        ) {
            AsyncImage(
                model = model,
                contentDescription = template.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize()
            )
            // Favorite button top-left
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(5.dp)
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.52f))
                    .clickable(onClick = onToggleFav),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    if (isFavorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                    null,
                    tint = if (isFavorite) appearance.accent else Color.White,
                    modifier = Modifier.size(14.dp)
                )
            }
            // Selected or HD badge top-right
            if (isChosen) {
                Icon(
                    Icons.Rounded.CheckCircle,
                    null,
                    tint = appearance.accent,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(5.dp)
                        .size(20.dp)
                        .background(Color.White, CircleShape)
                )
            } else if (!template.isRecordingReference && template.category != "自选") {
                Text(
                    "高清",
                    fontSize = 8.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = appearance.accentText,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(5.dp)
                        .background(appearance.accent.copy(alpha = 0.92f), CircleShape)
                        .padding(horizontal = 5.dp, vertical = 1.5.dp)
                )
            }
        }
        Spacer(Modifier.height(4.dp))
        Text(
            template.title,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = appearance.primaryText,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Text(
            template.category,
            fontSize = 10.sp,
            color = appearance.secondaryText,
            maxLines = 1
        )
    }
}
