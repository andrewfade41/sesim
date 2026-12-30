package com.sesim.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.activity.SystemBarStyle
import androidx.compose.runtime.DisposableEffect
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Uygulama açıkken ekran kararmasın / kilitlenmesin (iletişim anında kesilmesin).
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContent {
            val vm: AppViewModel = viewModel()
            val dark = when (vm.appearance) { "koyu" -> true; "sistem" -> isSystemInDarkTheme(); else -> false }
            DisposableEffect(dark) {
                val t = android.graphics.Color.TRANSPARENT
                val bar = if (dark) SystemBarStyle.dark(t) else SystemBarStyle.light(t, t)
                enableEdgeToEdge(statusBarStyle = bar, navigationBarStyle = bar)
                onDispose {}
            }
            SesimTheme(dark) { SesimApp(vm) }
        }
    }
}

private val Green = Color(0xFF2E6B5E)

@Composable
fun SesimTheme(dark: Boolean, content: @Composable () -> Unit) {
    val scheme = if (dark) darkColorScheme(
        primary = Color(0xFF8FD1BF), onPrimary = Color(0xFF00382D),
        secondary = Color(0xFFE5B9A3), onSecondary = Color(0xFF442A1C),
        primaryContainer = Color(0xFF1F4F45), onPrimaryContainer = Color(0xFFD5EEE7),
        tertiaryContainer = Color(0xFF4A3B12), onTertiaryContainer = Color(0xFFFFE6B0),
    ) else lightColorScheme(
        primary = Green, secondary = Color(0xFF8A5A44),
        primaryContainer = Color(0xFFCDE8E0), onPrimaryContainer = Color(0xFF0B2B24),
        tertiaryContainer = Color(0xFFFFF3E0), onTertiaryContainer = Color(0xFF3D2A00),
    )
    MaterialTheme(colorScheme = scheme, content = content)
}

/** İkincil (soluk) metin rengi: açık ve koyu temada okunur kalır. */
private val Muted: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant

private enum class Tab(val title: String, val icon: androidx.compose.ui.graphics.vector.ImageVector) {
    Konus("Konuş", Icons.Filled.PlayArrow),
    Kayitlar("Kayıtlarım", Icons.Filled.Favorite),
    Banka("Ses Bankası", Icons.Filled.List),
    Klon("Klon Ses", Icons.Filled.Face),
    Ayarlar("Ayarlar", Icons.Filled.Settings),
}

@Composable
fun SesimApp(vm: AppViewModel = viewModel()) {
    var tab by rememberSaveable { mutableStateOf(Tab.Konus) }
    var tourStep by rememberSaveable { mutableIntStateOf(if (vm.tourSeen) -1 else 0) }
    LaunchedEffect(tourStep) { if (tourStep in TOUR.indices) tab = TOUR[tourStep].tab }
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(vm.message) {
        vm.message?.let { snackbar.showSnackbar(it); vm.message = null }
    }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbar) },
        bottomBar = {
            NavigationBar {
                Tab.entries.forEach { t ->
                    NavigationBarItem(
                        selected = tab == t,
                        onClick = { tab = t },
                        icon = { Icon(t.icon, contentDescription = null) },
                        label = { Text(t.title, fontSize = 12.sp, maxLines = 1) },
                    )
                }
            }
        },
    ) { pad ->
        Box(Modifier.padding(pad).consumeWindowInsets(pad).imePadding().fillMaxSize()) {
            when (tab) {
                Tab.Konus -> SpeakScreen(vm)
                Tab.Kayitlar -> ClipsScreen(vm)
                Tab.Banka -> BankScreen(vm)
                Tab.Klon -> CloneScreen(vm)
                Tab.Ayarlar -> SettingsScreen(vm, onShowTour = { tourStep = 0 })
            }
            if (tourStep in TOUR.indices) {
                TourOverlay(
                    step = tourStep,
                    onBack = { tourStep-- },
                    onNext = { if (tourStep == TOUR.lastIndex) { tourStep = -1; vm.tourSeen = true; tab = Tab.Konus } else tourStep++ },
                    onSkip = { tourStep = -1; vm.tourSeen = true; tab = Tab.Konus },
                )
            }
        }
    }
}

// ------------------------------------------------------------------ Konuş

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SpeakScreen(vm: AppViewModel) {
    var text by rememberSaveable { mutableStateOf("") }
    var toDelete by remember { mutableStateOf<String?>(null) }
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val hideKeyboard = { keyboard?.hide(); focus.clearFocus() }
    var audioFile by remember { mutableStateOf<java.io.File?>(null) }
    var rendering by remember { mutableStateOf(false) }
    val saveAs = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("audio/wav")) { uri ->
        val f = audioFile
        if (uri != null && f != null) {
            runCatching { ctx.contentResolver.openOutputStream(uri)!!.use { out -> f.inputStream().use { it.copyTo(out) } } }
                .onSuccess { vm.message = "Ses kaydedildi" }.onFailure { vm.message = "Kaydedilemedi: ${it.message}" }
        }
        audioFile = null
    }

    Column(Modifier.fillMaxSize().padding(12.dp).pointerInput(Unit) { detectTapGestures { hideKeyboard() } }) {
        if (!vm.ready) {
            Text(vm.status, color = MaterialTheme.colorScheme.error, fontSize = 16.sp)
            LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 6.dp))
        }
        vm.cloneBusy?.let {
            Text(it, fontSize = 16.sp)
            LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 6.dp))
        }
        if (vm.useClone) Text("🎙 Klon ses açık  (🎙 işaretli cümleler anında çalar)", color = MaterialTheme.colorScheme.primary, fontSize = 14.sp)
        vm.pregenProgress?.let { pg ->
            Text(
                "Hazır cümleler klon sesle hazırlanıyor: ${pg.first} / ${pg.second}" +
                    (vm.pregenLastSec?.let { "  (son cümle $it sn)" } ?: "") + ". Uygulamayı açık tut.",
                fontSize = 13.sp, color = Muted,
            )
        }
        vm.cloneWaiting?.let { w ->
            Card(Modifier.fillMaxWidth().padding(vertical = 6.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer)) {
                Column(Modifier.padding(12.dp)) {
                    Text("Klon sesle hazırlanıyor… (telefona göre 20–90 sn)", fontWeight = FontWeight.Bold)
                    Text("\"$w\"", maxLines = 2)
                    LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 6.dp))
                    Button(onClick = { vm.speakWaitingNow() }, modifier = Modifier.fillMaxWidth().height(56.dp)) {
                        Text("Beklemeden standart sesle söyle", fontSize = 18.sp)
                    }
                    Text("Klon kaydı yine de tamamlanıp saklanır; bir dahaki sefere anında çalar.", fontSize = 12.sp, color = Muted)
                }
            }
        }
        OutlinedTextField(
            value = text,
            // Enter yeni satır yerine klavyeyi kapatır (konuşmada satır sonu gerekmez)
            // Yapıştırılan metindeki satır sonları boşluğa çevrilir (kelimeler birleşmesin).
            onValueChange = { v ->
                if ('\n' in v) {
                    val typedEnter = v.length == text.length + 1
                    text = v.replace(Regex("\\s*\\n\\s*"), " ").let { if (typedEnter) it.trimEnd() else it }
                    if (typedEnter) hideKeyboard()
                } else text = v
            },
            modifier = Modifier.fillMaxWidth(),
            textStyle = LocalTextStyle.current.copy(fontSize = 26.sp),
            placeholder = { Text("Söylemek istediğini yaz…", fontSize = 22.sp) },
            // Uzun metin yapıştırılınca alan büyüyüp düğmeleri ekrandan itmesin; içinde kaydırılır.
            minLines = 3,
            maxLines = 5,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { hideKeyboard() }),
            trailingIcon = {
                IconButton(onClick = { hideKeyboard() }) { Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Klavyeyi kapat") }
            },
        )
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = { hideKeyboard(); if (vm.speaking) vm.stopAll() else vm.speak(text) },
                enabled = vm.ready,
                modifier = Modifier.weight(1f).height(72.dp),
                colors = if (vm.speaking) ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error) else ButtonDefaults.buttonColors(),
            ) { Text(if (vm.speaking) "■  Durdur" else "▶  Konuş", fontSize = 26.sp, fontWeight = FontWeight.Bold) }
            FilledTonalButton(onClick = { hideKeyboard(); vm.addPhrase(text) }, modifier = Modifier.height(72.dp), contentPadding = PaddingValues(horizontal = 12.dp)) {
                Text("+ Sakla", fontSize = 18.sp)
            }
            FilledTonalButton(
                onClick = {
                    hideKeyboard()
                    rendering = true
                    scope.launch {
                        runCatching { vm.renderSpeech(text) }
                            .onSuccess { audioFile = it }
                            .onFailure { vm.message = it.message }
                        rendering = false
                    }
                },
                enabled = vm.ready && !rendering && text.isNotBlank(),
                modifier = Modifier.height(72.dp), contentPadding = PaddingValues(horizontal = 12.dp),
            ) { Text(if (rendering) "…" else "⬇", fontSize = 24.sp) }
            FilledTonalButton(onClick = { text = "" }, modifier = Modifier.height(72.dp), contentPadding = PaddingValues(horizontal = 12.dp)) {
                Icon(Icons.Filled.Clear, contentDescription = "Temizle")
            }
        }
        Spacer(Modifier.height(10.dp))
        Text("Hazır cümleler  (silmek ya da öne almak için basılı tut)", fontSize = 14.sp, color = Muted)
        Spacer(Modifier.height(4.dp))
        LazyVerticalGrid(
            columns = GridCells.Adaptive(160.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            items(vm.phrases, key = { it }) { p ->
                Card(
                    modifier = Modifier.fillMaxWidth().heightIn(min = 76.dp)
                        .combinedClickable(onClick = { hideKeyboard(); vm.speak(p) }, onLongClick = { toDelete = p }),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer),
                ) {
                    Box(Modifier.fillMaxWidth().heightIn(min = 76.dp).padding(10.dp), contentAlignment = Alignment.Center) {
                        Text(p, fontSize = 20.sp, textAlign = TextAlign.Center, fontWeight = FontWeight.Medium)
                        if (vm.isCloneCached(p)) Text("🎙", fontSize = 12.sp, modifier = Modifier.align(Alignment.TopEnd))
                    }
                }
            }
        }
    }

    audioFile?.let { f ->
        AlertDialog(
            onDismissRequest = { audioFile = null },
            title = { Text("Ses dosyası hazır") },
            text = { Text("\"${text.trim().take(80)}\" sesi WAV dosyası olarak hazırlandı. Telefona kaydedebilir ya da WhatsApp gibi bir uygulamayla gönderebilirsin.") },
            confirmButton = { TextButton(onClick = { saveAs.launch(f.name) }) { Text("Telefona kaydet") } },
            dismissButton = {
                Row {
                    TextButton(onClick = {
                        val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".files", f)
                        val send = Intent(Intent.ACTION_SEND).setType("audio/wav")
                            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        ctx.startActivity(Intent.createChooser(send, "Sesi gönder"))
                        audioFile = null
                    }) { Text("Paylaş") }
                    TextButton(onClick = { audioFile = null }) { Text("Vazgeç") }
                }
            },
        )
    }

    toDelete?.let { p ->
        AlertDialog(
            onDismissRequest = { toDelete = null },
            title = { Text(p) },
            text = { Text("Bu cümleyle ne yapalım?") },
            confirmButton = { TextButton(onClick = { vm.removePhrase(p); toDelete = null }) { Text("Sil") } },
            dismissButton = {
                Row {
                    TextButton(onClick = { vm.movePhraseUp(p); toDelete = null }) { Text("Öne al") }
                    TextButton(onClick = { toDelete = null }) { Text("Vazgeç") }
                }
            },
        )
    }
}

// ------------------------------------------------------------------ Mikrofon izni

@Composable
private fun rememberMicGate(onGranted: () -> Unit): () -> Unit {
    val ctx = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> if (ok) onGranted() }
    return {
        if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) onGranted()
        else launcher.launch(Manifest.permission.RECORD_AUDIO)
    }
}

// ------------------------------------------------------------------ Kayıtlarım

@Composable
private fun ClipsScreen(vm: AppViewModel) {
    var label by rememberSaveable { mutableStateOf("") }
    var toDelete by remember { mutableStateOf<Clip?>(null) }
    val start = rememberMicGate { vm.startClip() }

    Column(Modifier.fillMaxSize().padding(12.dp)) {
        Text(
            "Kendi gerçek sesinle ifadeler kaydet: \"Seni seviyorum\", isimler, gülme… Bunlar olduğu gibi çalınır.",
            fontSize = 16.sp,
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = label, onValueChange = { label = it },
            label = { Text("Ad (boş bırakırsan kayıttan sonra sorulur)") },
            modifier = Modifier.fillMaxWidth(), singleLine = true,
            textStyle = LocalTextStyle.current.copy(fontSize = 20.sp),
        )
        Spacer(Modifier.height(8.dp))
        RecordButton(
            recording = vm.recording,
            onStart = start,
            onStop = { vm.finishClip(label); label = "" },
        )
        Spacer(Modifier.height(10.dp))
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(vm.clips, key = { it.file }) { c ->
                Card(Modifier.fillMaxWidth()) {
                    Row(Modifier.padding(start = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { vm.playClip(c) }, modifier = Modifier.weight(1f).heightIn(min = 64.dp)) {
                            Icon(Icons.Filled.PlayArrow, null, Modifier.size(32.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(c.label, fontSize = 20.sp, modifier = Modifier.fillMaxWidth())
                        }
                        IconButton(onClick = { vm.askClipName(c) }) { Icon(Icons.Filled.Edit, "Adını değiştir") }
                        IconButton(onClick = { toDelete = c }) { Icon(Icons.Filled.Delete, "Sil") }
                    }
                }
            }
        }
    }
    vm.clipToName?.let { c ->
        ClipNameDialog(clip = c, suggestion = vm.clipNameSuggestion, onPlay = { vm.playClip(c) },
            onSave = { vm.renameClip(c, it) }, onDismiss = { vm.dismissClipName() })
    }
    toDelete?.let { c ->
        AlertDialog(
            onDismissRequest = { toDelete = null },
            title = { Text("Kayıt silinsin mi?") },
            text = { Text("\"${c.label}\" kalıcı olarak silinecek. Bu geri alınamaz.") },
            confirmButton = { TextButton(onClick = { vm.removeClip(c); toDelete = null }) { Text("Sil") } },
            dismissButton = { TextButton(onClick = { toDelete = null }) { Text("Vazgeç") } },
        )
    }
}

@Composable
private fun ClipNameDialog(clip: Clip, suggestion: String?, onPlay: () -> Unit, onSave: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember(clip.file) { mutableStateOf(clip.label) }
    var edited by remember(clip.file) { mutableStateOf(false) }
    // Konuşmadan çıkarılan öneri gelince, kullanıcı henüz yazmadıysa kutuya koy.
    LaunchedEffect(suggestion) { if (suggestion != null && !edited) name = suggestion }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Kayda ad ver") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = name, onValueChange = { name = it; edited = true }, singleLine = true,
                    textStyle = LocalTextStyle.current.copy(fontSize = 20.sp), modifier = Modifier.fillMaxWidth(),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { onSave(name) }),
                )
                if (suggestion != null && !edited) Text("Konuşmandan önerildi; istersen değiştir.", fontSize = 13.sp, color = Muted)
                TextButton(onClick = onPlay) { Icon(Icons.Filled.PlayArrow, null); Text("Kaydı dinle") }
            }
        },
        confirmButton = { TextButton(onClick = { onSave(name) }) { Text("Kaydet") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Vazgeç") } },
    )
}

@Composable
private fun RecordButton(recording: Boolean, onStart: () -> Unit, onStop: () -> Unit, modifier: Modifier = Modifier) {
    Button(
        onClick = { if (recording) onStop() else onStart() },
        modifier = modifier.fillMaxWidth().height(72.dp),
        colors = if (recording) ButtonDefaults.buttonColors(containerColor = Color(0xFFC62828), contentColor = Color.White)
            else ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.secondary),
    ) {
        Text(if (recording) "■  Kaydı bitir" else "●  Kaydı başlat", fontSize = 24.sp, fontWeight = FontWeight.Bold)
    }
}

// ------------------------------------------------------------------ Destek

@Composable
private fun SupportCard(vm: AppViewModel) {
    val activity = LocalContext.current as? android.app.Activity
    val v = vm.supportVersion // değişince yeniden çiz
    LaunchedEffect(Unit) { vm.support.connect() }
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Sesim'e destek ol 💚", fontWeight = FontWeight.Bold, fontSize = 18.sp)
            Text(
                "Sesim ücretsizdir ve öyle kalacak. Ses eğitimi bir GPU sunucusunda yapılır ve her eğitimin bize bir maliyeti var. " +
                    "Desteğin bu sunucu masraflarını ve uygulamanın geliştirilmesini karşılar; böylece başka kullanıcılar da seslerini ücretsiz oluşturabilir. " +
                    "Destek olmak isteğe bağlıdır ve hiçbir özelliği açmaz.",
                fontSize = 14.sp,
            )
            key(v) {
                vm.support.error?.let { Text(it, color = Muted, fontSize = 13.sp) }
                vm.support.items.forEach { item ->
                    OutlinedButton(
                        onClick = { activity?.let { vm.support.buy(it, item) } },
                        enabled = !vm.support.busy,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(item.title, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                            Text(item.detail, fontSize = 13.sp, color = Muted)
                        }
                        Text(item.price ?: "…", fontSize = 16.sp, fontWeight = FontWeight.Bold)
                    }
                }
                if (!vm.support.ready && vm.support.error == null) Text("Seçenekler yükleniyor…", color = Muted, fontSize = 13.sp)
            }
        }
    }
    if (key(v) { vm.support.thanks }) {
        SupporterNameDialog(vm.support.lastPurchase) { vm.support.clearThanks() }
    }
}

// ------------------------------------------------------------------ Ses Bankası

@Composable
private fun TrainingCard(vm: AppViewModel, job: VoiceTraining.Status?, onSend: () -> Unit) {
    var confirmDelete by remember { mutableStateOf(false) }
    val uploading = vm.trainBusy == "upload"
    val downloading = vm.trainBusy == "download"
    val state = if (uploading) "yukleniyor" else job?.state
    Card(
        Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = if (state == "hazir") MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when (state) {
                "yukleniyor" -> {
                    Text(if (uploading) "Kayıtların gönderiliyor…" else "Gönderim yarım kaldı", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    if (uploading) {
                        LinearProgressIndicator(progress = { vm.trainProgress }, modifier = Modifier.fillMaxWidth())
                        Text("%${(vm.trainProgress * 100).toInt()} · Uygulamayı açık tut.", color = Muted)
                        TextButton(onClick = { vm.cancelUpload() }) { Text("Duraklat") }
                    } else {
                        Text("Bağlantı kesildi ya da uygulama kapandı. Kaldığı yerden sürdürebilirsin.", fontSize = 15.sp)
                        Button(onClick = { vm.sendBankToServer() }, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Gönderime devam et", fontSize = 17.sp) }
                    }
                }
                "sirada", "egitiliyor" -> {
                    Text(if (state == "sirada") "Sırada bekliyor" else "Sesin hazırlanıyor", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    LinearProgressIndicator(progress = { job?.progress ?: 0f }, modifier = Modifier.fillMaxWidth())
                    val left = job?.minutesLeft?.let { if (it >= 90) "yaklaşık ${(it + 30) / 60} saat kaldı" else "yaklaşık $it dakika kaldı" }
                    Text(listOfNotNull(job?.message?.takeIf { it.isNotBlank() }, left).joinToString(" · "), color = Muted)
                    Text("Uygulamayı kapatabilirsin. Hazır olunca bu ekranda \"Sesimi kur\" düğmesi çıkar.", fontSize = 14.sp)
                    TextButton(onClick = { vm.refreshTraining() }) { Text("Durumu yenile") }
                }
                "hazir" -> {
                    Text("Sesin hazır! 🎉", fontWeight = FontWeight.Bold, fontSize = 20.sp)
                    if (downloading) {
                        LinearProgressIndicator(progress = { vm.trainProgress }, modifier = Modifier.fillMaxWidth())
                        Text("İndiriliyor… %${(vm.trainProgress * 100).toInt()}", color = Muted)
                    } else {
                        Text("Telefonuna kurulunca Konuş ekranı senin sesinle konuşur. Sunucudaki kopya silinir.", fontSize = 15.sp)
                        Button(onClick = { vm.installTrainedVoice() }, modifier = Modifier.fillMaxWidth().height(60.dp)) {
                            Text("⬇  Sesimi kur" + (job?.modelBytes?.let { " (${"%.0f".format(it / 1e6)} MB)" } ?: ""), fontSize = 18.sp)
                        }
                    }
                }
                "hata" -> {
                    Text("Sesin hazırlanamadı", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    Text(job?.message?.ifBlank { null } ?: "Bir sorun oldu.", fontSize = 15.sp)
                    Button(onClick = { vm.retryTraining() }, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Yeniden dene", fontSize = 17.sp) }
                }
                else -> Text("Durum alınıyor…")
            }
            if (!uploading && !downloading && job != null) {
                TextButton(onClick = { confirmDelete = true }) { Text("Sunucudan sil", color = MaterialTheme.colorScheme.error) }
            }
        }
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Sunucudan silinsin mi?") },
            text = { Text("Sunucudaki kayıtların ve (hazırsa) ses modelin silinir; süren eğitim de iptal edilir. Telefonundaki kayıtların durur.") },
            confirmButton = { TextButton(onClick = { confirmDelete = false; vm.deleteTraining() }) { Text("Sil") } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Vazgeç") } },
        )
    }
}

/** İlk model için gereken en az kayıt sayısı (liste 450 cümleye kadar kaydetmeye izin verir). */
private const val BANK_MIN = 145
/** Kayıtların model eğitimi için gönderildiği adres. */
private const val DEV_EMAIL = "destek@boralabs.app"

@Composable
private fun BankScreen(vm: AppViewModel) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val start = rememberMicGate { vm.startBank() }
    var exporting by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var confirmEmail by remember { mutableStateOf(false) }
    var confirmServer by remember { mutableStateOf(false) }
    var showSupport by remember { mutableStateOf(false) }
    // Ekran açıkken sunucudaki eğitimi yarım dakikada bir yokla
    LaunchedEffect(vm.trainStatus?.state) {
        while (vm.trainStatus?.state in listOf("sirada", "egitiliyor")) {
            kotlinx.coroutines.delay(30_000); vm.refreshTraining()
        }
    }
    // bankVersion değiştikçe yeniden hesapla
    val version = vm.bankVersion
    val done = remember(version) { vm.bankDoneCount() }
    val currentDone = remember(version, vm.bankIndex) { vm.bankDone(vm.bankIndex) }

    if (vm.sentences.isEmpty()) { Text("Cümle listesi boş."); return }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp)) {
        Text("Ses modeli eğitimi için cümleleri sakin ve doğal bir sesle oku.", fontSize = 16.sp)
        Spacer(Modifier.height(6.dp))
        Text("$done / ${vm.sentences.size} cümle kaydedildi", fontWeight = FontWeight.Bold, fontSize = 18.sp)
        LinearProgressIndicator(progress = { done.toFloat() / vm.sentences.size }, modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp))

        Card(
            Modifier.fillMaxWidth().padding(vertical = 8.dp),
            colors = CardDefaults.cardColors(containerColor = if (currentDone) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant),
        ) {
            Column(Modifier.padding(16.dp)) {
                Text("Cümle ${vm.bankIndex + 1}" + if (currentDone) "  ✓ kaydedildi" else "", color = Muted)
                Spacer(Modifier.height(8.dp))
                Text(vm.sentences[vm.bankIndex], fontSize = 30.sp, lineHeight = 38.sp, fontWeight = FontWeight.Medium)
            }
        }

        RecordButton(recording = vm.recording, onStart = start, onStop = { vm.finishBank() })
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { vm.goBank(vm.bankIndex - 1) }, enabled = !vm.recording, modifier = Modifier.weight(1f).height(60.dp)) { Text("◀ Geri", fontSize = 18.sp, maxLines = 1) }
            OutlinedButton(onClick = { vm.playBank() }, enabled = currentDone && !vm.recording, modifier = Modifier.weight(1f).height(60.dp)) { Text("Dinle", fontSize = 18.sp, maxLines = 1) }
            OutlinedButton(onClick = { vm.goBank(vm.bankIndex + 1) }, enabled = !vm.recording, modifier = Modifier.weight(1f).height(60.dp)) { Text("İleri ▶", fontSize = 18.sp, maxLines = 1) }
        }
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = { vm.nextUnrecorded() }, enabled = !vm.recording, modifier = Modifier.weight(1f)) { Text("Sıradaki kaydedilmemiş") }
            TextButton(onClick = { confirmDelete = true }, enabled = currentDone && !vm.recording) { Text("Bu kaydı sil") }
        }

        Spacer(Modifier.height(16.dp))
        Text("İpuçları", fontWeight = FontWeight.Bold)
        Text(
            "• Sessiz bir oda; telefon ağızdan 20–30 cm uzakta ve hep aynı yerde.\n" +
                "• Başlat'a bas, yarım saniye bekle, cümleyi oku, yarım saniye bekle, bitir.\n" +
                "• Takılırsan aynı cümleyi yeniden kaydet; eskisinin yerine geçer.\n" +
                "• Yorulmadan bırak. Her gün biraz kaydetmek en iyisi.",
            fontSize = 15.sp,
        )
        Spacer(Modifier.height(16.dp))
        HorizontalDivider()
        Spacer(Modifier.height(12.dp))
        Text("Ses modelin", fontWeight = FontWeight.Bold, fontSize = 18.sp)
        val unlocked = done >= BANK_MIN
        Text(
            when {
                !unlocked -> "${BANK_MIN - done} cümle daha kaydedince kayıtlarını gönderip kendi ses modelini isteyebilirsin."
                done < vm.sentences.size -> "İlk model için yeterli kayıt var. Gönderebilirsin; ${vm.sentences.size} cümleye tamamlayınca tekrar gönderirsen sesin daha doğal olur."
                else -> "Tüm ${vm.sentences.size} cümle tamam! Tekrar gönder; model bu kayıtlarla yenilenir."
            },
            fontSize = 15.sp,
        )
        Spacer(Modifier.height(8.dp))
        val job = vm.trainStatus
        if (job != null || vm.trainBusy == "upload") {
            TrainingCard(vm, job, onSend = { confirmServer = true })
        } else {
            val rights = vm.trainRights
            val noRights = rights != null && rights.left <= 0
            Button(
                onClick = { confirmServer = true },
                enabled = unlocked && !exporting && !vm.recording && !noRights,
                modifier = Modifier.fillMaxWidth().height(64.dp),
            ) { Text("☁  Sesimi oluştur", fontSize = 19.sp, fontWeight = FontWeight.Bold) }
            if (rights != null) {
                Text(
                    if (noRights) "Bu telefonun ses oluşturma hakkı doldu. Yeni bir hak için destek@boralabs.app adresine yaz ve şu kodu belirt: ${rights.code}"
                    else "Kalan ses oluşturma hakkın: ${rights.left} / ${rights.limit} · ücretsiz",
                    fontSize = 15.sp, fontWeight = if (noRights) FontWeight.Normal else FontWeight.Medium,
                )
            }
            TextButton(onClick = { showSupport = true }) { Text("💚  Sesim'e destek ol", fontSize = 16.sp) }
            Text(
                "Kayıtların güvenli bir sunucuya gönderilir, sesin birkaç saatte hazırlanır ve buradan tek dokunuşla telefonuna kurulur. " +
                    "Her telefona 2 ücretsiz hak verilir: ilkini $BANK_MIN cümlede, ikincisini ${vm.sentences.size} cümleyi tamamlayınca kullanmanı öneririz.",
                fontSize = 13.sp, color = Muted,
            )
        }
        Spacer(Modifier.height(12.dp))
        OutlinedButton(
            onClick = { confirmEmail = true },
            enabled = unlocked && !exporting && !vm.recording,
            modifier = Modifier.fillMaxWidth().height(56.dp),
        ) { Text(if (exporting) "Paketleniyor…" else "✉  E-postayla gönder", fontSize = 17.sp) }
        Spacer(Modifier.height(8.dp))
        OutlinedButton(
            onClick = {
                exporting = true
                scope.launch {
                    try {
                        val zip = vm.exportZip()
                        val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".files", zip)
                        val send = Intent(Intent.ACTION_SEND).setType("application/zip")
                            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        ctx.startActivity(Intent.createChooser(send, "Ses bankasını kaydet / yedekle"))
                    } catch (e: Exception) {
                        vm.message = "Paketlenemedi: ${e.message}"
                    } finally { exporting = false }
                }
            },
            enabled = unlocked && !exporting && !vm.recording,
            modifier = Modifier.fillMaxWidth().height(56.dp),
        ) { Text("⬇  Zip olarak indir / yedekle", fontSize = 17.sp) }
        Text(
            "Zip, ses bankasını (wavs/ + metadata.csv) içerir; yedekte Kayıtlarım da bulunur. Model bu dosyayla eğitilir.",
            fontSize = 13.sp, color = Muted,
        )
    }

    if (showSupport) {
        AlertDialog(
            onDismissRequest = { showSupport = false },
            confirmButton = { TextButton(onClick = { showSupport = false }) { Text("Kapat") } },
            text = { Column(Modifier.verticalScroll(rememberScrollState())) { SupportCard(vm) } },
        )
    }

    if (confirmServer) {
        AlertDialog(
            onDismissRequest = { confirmServer = false },
            title = { Text("Sesin oluşturulsun mu?") },
            text = {
                val left = vm.trainRights?.left
                Text(
                    "Ne olacak: $done cümlelik ses kaydın Sesim'in eğitim sunucusuna (Cloudflare) gönderilecek ve bir GPU sunucusunda (Modal, ABD) " +
                        "yalnızca senin ses modelini eğitmek için kullanılacak. Eğitim 2–3 saat sürer; hazır olunca bu ekranda \"Sesimi kur\" düğmesi çıkar.\n\n" +
                        "Hakların: Her telefonun 2 ücretsiz ses oluşturma hakkı vardır" +
                        (if (left != null) "; bu gönderimle ${left - 1} hakkın kalacak" else "") + ". " +
                        (if (done < vm.sentences.size) "Daha doğal bir ses için ${vm.sentences.size} cümleyi tamamlayıp sonra göndermeyi de seçebilirsin. " else "") +
                        "Eğitim bizim tarafımızda başarısız olursa hakkın geri verilir.\n\n" +
                        "• Kayıtların model hazır olunca hemen silinir.\n" +
                        "• Model, sen indirince sunucudan silinir; indirmezsen en geç 30 günde silinir.\n" +
                        "• Kayıtlarım'daki kişisel kayıtların gönderilmez.\n" +
                        "• İstediğin an \"Sunucudan sil\" ile her şeyi silebilirsin.\n\n" +
                        "Gönderim yaklaşık ${"%.0f".format(vm.bankBytes() / 1e6)} MB; mümkünse Wi-Fi kullan. Eğitim birkaç saat sürer."
                )
            },
            confirmButton = { TextButton(onClick = { confirmServer = false; vm.sendBankToServer() }) { Text("Gönder") } },
            dismissButton = { TextButton(onClick = { confirmServer = false }) { Text("Vazgeç") } },
        )
    }

    if (confirmEmail) {
        AlertDialog(
            onDismissRequest = { confirmEmail = false },
            title = { Text("Kayıtlar gönderilsin mi?") },
            text = {
                Text(
                    "$done cümlelik ses kaydın, e-posta uygulaman açılarak $DEV_EMAIL adresine gönderilecek. " +
                        "Kayıtlar yalnızca senin ses modelini eğitmek için kullanılır; model hazır olunca sana geri gönderilir. " +
                        "Kayıtlarım'daki kişisel kayıtların gönderilmez.\n\n" +
                        "Dosya büyükse (25 MB üstü) e-posta uygulaman onu Drive bağlantısı olarak göndermeyi önerebilir."
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmEmail = false
                    exporting = true
                    scope.launch {
                        try {
                            val zip = vm.exportZip(includeClips = false)
                            val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".files", zip)
                            val mail = Intent(Intent.ACTION_SEND).setType("application/zip")
                                .putExtra(Intent.EXTRA_EMAIL, arrayOf(DEV_EMAIL))
                                .putExtra(Intent.EXTRA_SUBJECT, "Sesim ses bankası – $done cümle")
                                .putExtra(Intent.EXTRA_TEXT, "Merhaba,\n\nSesim ses bankası kayıtlarım ekte ($done cümle, ${"%.1f".format(zip.length() / 1e6)} MB). Ses modelimi hazırlayabilir misiniz?\n")
                                .putExtra(Intent.EXTRA_STREAM, uri)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            // Yalnızca e-posta uygulamalarını göster (mailto: açabilen uygulamalar)
                            val mailApps = ctx.packageManager.queryIntentActivities(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")), 0)
                                .map { it.activityInfo.packageName }.distinct()
                            val targets = mailApps.map { Intent(mail).setPackage(it) }
                            when {
                                targets.size == 1 -> ctx.startActivity(targets[0])
                                targets.size > 1 -> ctx.startActivity(
                                    Intent.createChooser(targets[0], "E-posta uygulamasını seç")
                                        .putExtra(Intent.EXTRA_INITIAL_INTENTS, targets.drop(1).toTypedArray())
                                )
                                else -> ctx.startActivity(Intent.createChooser(mail, "Kayıtları gönder"))
                            }
                        } catch (e: Exception) {
                            vm.message = "Paketlenemedi: ${e.message}"
                        } finally { exporting = false }
                    }
                }) { Text("Gönder") }
            },
            dismissButton = { TextButton(onClick = { confirmEmail = false }) { Text("Vazgeç") } },
        )
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Kayıt silinsin mi?") },
            text = { Text("Cümle ${vm.bankIndex + 1} kaydı kalıcı olarak silinecek.") },
            confirmButton = { TextButton(onClick = { vm.deleteBank(); confirmDelete = false }) { Text("Sil") } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Vazgeç") } },
        )
    }
}

// ------------------------------------------------------------------ Klon Ses

// Kısa tutulur: model referansı her adımda yeniden işler, uzun referans konuşmayı yavaşlatır.
private const val REF_METIN = "Merhaba, bu benim sesim. Sevdiklerimle konuşmayı çok seviyorum."

@Composable
private fun CloneScreen(vm: AppViewModel) {
    val view = androidx.compose.ui.platform.LocalView.current
    DisposableEffect(vm.downloadProgress != null) {
        view.keepScreenOn = vm.downloadProgress != null
        onDispose { view.keepScreenOn = false }
    }
    var refText by rememberSaveable { mutableStateOf(REF_METIN) }
    var refRecorded by remember { mutableStateOf(vm.refWav.isFile) }
    var confirmDelete by remember { mutableStateOf(false) }
    val startRec = rememberMicGate { vm.startRefRecording() }
    val prefs = androidx.compose.ui.platform.LocalContext.current.getSharedPreferences("klon", android.content.Context.MODE_PRIVATE)
    var consent by remember { mutableStateOf(prefs.getBoolean("izin_onayi", false)) }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Kendi sesinle konuş", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Text(
            "Birkaç saniyelik bir kayıttan, yazdığın her şeyi senin sesine benzeyen bir sesle söyleyen bir \"klon ses\" oluşturulur. " +
                "Eğitim gerekmez, her şey telefonda çalışır. Klon ses üretmek telefonda yavaştır (cümle başına 20–90 sn); " +
                "bu yüzden hazır cümleler önceden hazırlanıp saklanır ve anında çalar.",
            fontSize = 15.sp,
        )
        if (!vm.cloneSupported) {
            Text("Bu telefon 32 bit olduğu için ses klonlamayı çalıştıramıyor. Standart ses ve Kayıtlarım kullanılabilir.", color = MaterialTheme.colorScheme.error)
            return@Column
        }

        // 1) Model
        HorizontalDivider()
        Text("1. Klon modeli", fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Text("Telefon belleği: ${"%.1f".format(vm.ramGb)} GB", fontSize = 14.sp, color = Muted)
        ClonePack.entries.forEach { p ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                RadioButton(selected = vm.clonePack == p, onClick = { vm.selectPack(p) }, enabled = vm.downloadProgress == null)
                Column {
                    Text(p.title, fontSize = 16.sp)
                    val warn = if (vm.ramGb < p.minRamGb) "  – bu telefon için ağır olabilir" else ""
                    Text("Önerilen bellek: ${p.minRamGb} GB+$warn", fontSize = 12.sp, color = if (warn.isEmpty()) Color.Gray else MaterialTheme.colorScheme.error)
                }
            }
        }
        val prog = vm.downloadProgress
        when {
            prog != null -> {
                Text("İndiriliyor… %${(prog * 100).toInt()}  (uygulamayı açık tutun)", fontSize = 15.sp)
                LinearProgressIndicator(progress = { prog }, modifier = Modifier.fillMaxWidth())
                OutlinedButton(onClick = { vm.cancelDownload() }) { Text("Durdur (sonra kaldığı yerden devam eder)") }
            }
            vm.cloneDownloaded -> Row(verticalAlignment = Alignment.CenterVertically) {
                Text("✓ İndirildi", color = MaterialTheme.colorScheme.primary, fontSize = 16.sp, modifier = Modifier.weight(1f))
                TextButton(onClick = { confirmDelete = true }) { Text("Modeli sil") }
            }
            else -> {
                Text(
                    "Model: OmniVoice (CC-BY-NC 4.0, yalnızca ticari olmayan kullanım). İndirme Hugging Face'ten yapılır; Wi-Fi önerilir.",
                    fontSize = 12.sp, color = Muted,
                )
                Button(onClick = { vm.downloadPack() }, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Modeli indir", fontSize = 18.sp) }
            }
        }

        // 2) Referans kaydı
        HorizontalDivider()
        Text("2. Sesini kaydet", fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Text("Aşağıdaki cümleyi sessiz bir odada, doğal sesinle oku (5–8 saniye). Metni değiştirirsen, okuduğunla aynı olsun.", fontSize = 14.sp)
        OutlinedTextField(value = refText, onValueChange = { refText = it }, modifier = Modifier.fillMaxWidth(),
            textStyle = LocalTextStyle.current.copy(fontSize = 20.sp, lineHeight = 28.sp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked = consent, onCheckedChange = { consent = it; prefs.edit().putBoolean("izin_onayi", it).apply() })
            Text("Bu ses benim, ya da sesi kaydedilen kişi buna açıkça izin verdi. Klon sesi kimseyi taklit etmek ya da yanıltmak için kullanmayacağım.", fontSize = 14.sp)
        }
        RecordButton(recording = vm.recording, onStart = startRec, onStop = { vm.finishRefRecording(); refRecorded = vm.refWav.isFile })
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { vm.playRef() }, enabled = refRecorded && !vm.recording) { Text("Kaydı dinle") }
            Button(
                onClick = { vm.createCloneVoice(refText) },
                enabled = consent && refRecorded && vm.cloneDownloaded && !vm.recording && vm.cloneBusy == null,
            ) { Text("Klon sesi oluştur") }
        }
        vm.cloneBusy?.let { Text(it); LinearProgressIndicator(Modifier.fillMaxWidth()) }

        // 3) Kullanım
        HorizontalDivider()
        Text("3. Kullan", fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Konuşurken klon sesi kullan", fontSize = 16.sp, modifier = Modifier.weight(1f))
            Switch(checked = vm.useClone, onCheckedChange = { vm.toggleClone(it) }, enabled = vm.hasCloneVoice && vm.cloneDownloaded)
        }
        Text("Hız ↔ kalite: ${vm.cloneSteps} adım", fontSize = 15.sp)
        Slider(value = vm.cloneSteps.toFloat(), onValueChange = { vm.updateCloneSteps(it.toInt()) }, valueRange = 8f..32f, steps = 5)
        Text("Az adım daha hızlı ama daha az net; 16 önerilir. Değiştirirsen hazır cümlelerin yeniden hazırlanması gerekir.", fontSize = 12.sp, color = Muted)
        val pg = vm.pregenProgress
        if (pg != null) {
            Text("Hazır cümleler klon sesle hazırlanıyor: ${pg.first} / ${pg.second}" + (vm.pregenLastSec?.let { "  (son cümle $it sn sürdü)" } ?: ""), fontSize = 15.sp)
            LinearProgressIndicator(progress = { if (pg.second == 0) 0f else pg.first.toFloat() / pg.second }, modifier = Modifier.fillMaxWidth())
            Text("Her cümle telefona göre 20–90 sn (zayıf telefonlarda daha uzun) sürer; toplamı 10–30 dakikayı bulabilir. Uygulama açık kalmalı (açıkken ekran kapanmaz). Uygulamadan çıkarsan ya da telefonu kilitlersen hazırlık çok yavaşlar ya da durur; geri dönünce kaldığı yerden sürer. Hazır olanlar Konuş ekranında 🎙 ile işaretlenir.", fontSize = 12.sp, color = Muted)
            OutlinedButton(onClick = { vm.stopPregen() }) { Text("Durdur") }
        } else {
            OutlinedButton(onClick = { vm.pregenPhrases() }, enabled = vm.hasCloneVoice && vm.cloneDownloaded) {
                Text("Hazır cümleleri klon sesle hazırla")
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { vm.speak("Merhaba, bu benim klon sesim. Nasıl olmuş?") }, enabled = vm.useClone && !vm.speaking) { Text("Klonu dene") }
            if (vm.hasCloneVoice) TextButton(onClick = { vm.deleteCloneVoice() }) { Text("Klon sesi sil") }
        }
        HorizontalDivider()
        Text(
            "Klon ses yalnızca sesin sahibinin izniyle ve onun iletişimi için kullanılmalıdır. Tüm işlemler telefonda yapılır; kayıtlar hiçbir yere gönderilmez.",
            fontSize = 12.sp, color = Muted,
        )
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Model silinsin mi?") },
            text = { Text("${vm.clonePack.title} paketi telefondan silinecek; tekrar kullanmak için yeniden indirmeniz gerekir. Klon ses kaydınız silinmez.") },
            confirmButton = { TextButton(onClick = { vm.deletePack(); confirmDelete = false }) { Text("Sil") } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Vazgeç") } },
        )
    }
}

// ------------------------------------------------------------------ Ayarlar

@Composable
private fun SettingsScreen(vm: AppViewModel, onShowTour: () -> Unit) {
    var pendingUri by remember { mutableStateOf<Uri?>(null) }
    var renaming by remember { mutableStateOf<Pair<String, String>?>(null) }
    var deleting by remember { mutableStateOf<Pair<String, String>?>(null) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> pendingUri = uri }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Konuşma hızı: ${"%.1f".format(vm.speed)}×", fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Slider(value = vm.speed, onValueChange = { vm.updateSpeed(it) }, valueRange = 0.6f..2.0f, steps = 13)
        Button(onClick = { vm.speak("Merhaba, bu benim sesim. Konuşma hızı böyle.") }, enabled = vm.ready) { Text("Hızı dene") }

        HorizontalDivider()
        Text("Görünüm", fontSize = 20.sp, fontWeight = FontWeight.Bold)
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            val opts = listOf("acik" to "Açık", "koyu" to "Koyu", "sistem" to "Sistem")
            opts.forEachIndexed { i, (k, label) ->
                SegmentedButton(
                    selected = vm.appearance == k, onClick = { vm.updateAppearance(k) },
                    shape = SegmentedButtonDefaults.itemShape(i, opts.size),
                ) { Text(label, fontSize = 16.sp) }
            }
        }

        HorizontalDivider()
        Text("Ses modeli", fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Text("Durum: ${vm.status}", fontSize = 14.sp, color = Muted)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(vertical = 4.dp)) {
                Row(Modifier.fillMaxWidth().clickable(enabled = vm.ready) { vm.selectModel(null) }.padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = vm.activeModel == null, onClick = { vm.selectModel(null) }, enabled = vm.ready)
                    Text("Varsayılan Türkçe ses (Fahrettin)", fontSize = 16.sp, modifier = Modifier.weight(1f))
                }
                vm.customModels.forEach { m ->
                    Row(Modifier.fillMaxWidth().clickable(enabled = vm.ready) { vm.selectModel(m.first) }.padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(selected = vm.activeModel == m.first, onClick = { vm.selectModel(m.first) }, enabled = vm.ready)
                        Text(m.second, fontSize = 16.sp, modifier = Modifier.weight(1f))
                        IconButton(onClick = { renaming = m }) { Icon(Icons.Filled.Edit, "Adını değiştir") }
                        IconButton(onClick = { deleting = m }, enabled = vm.ready) { Icon(Icons.Filled.Delete, "Sil") }
                    }
                }
            }
        }
        Button(onClick = { pick.launchZipPicker() }, enabled = vm.ready) { Text("Ses modeli içe aktar (.zip)") }
        Text(
            "Ses bankası kayıtlarınla eğitilen model hazır olduğunda (.onnx + tokens.txt içeren zip) buradan yükle ve bir ad ver. " +
                "Yenilenmiş bir model gelirse onu da yükleyip eskisini silebilirsin. " +
                "Konuşma ve metinler yalnızca telefonda işlenir. İnternet yalnızca isteğe bağlı klon modelini indirmek, (sen \"Sesimi oluştur\" dersen) ses bankanı eğitime göndermek ve destekçi listesini göstermek için kullanılır.",
            fontSize = 14.sp, color = Muted,
        )
        HorizontalDivider()
        SupportCard(vm)
        HorizontalDivider()
        SupportersSection()
        Spacer(Modifier.height(16.dp))
        OutlinedButton(onClick = onShowTour) { Text("Tanıtım turunu yeniden göster") }
        HorizontalDivider()
        Text(
            "Varsayılan ses: Piper tr_TR \"fahrettin\" (CC0). Konuşma motoru: sherpa-onnx (Apache-2.0). " +
                "Ses klonlama: OmniVoice modeli (Han Zhu ve ark., CC-BY-NC 4.0; GGUF: Serveurperso), omnivoice.cpp ve ggml (MIT).",
            fontSize = 12.sp, color = Muted,
        )
    }

    pendingUri?.let { uri ->
        NameDialog(
            title = "Ses modeline ad ver",
            initial = vm.suggestModelName(),
            confirm = "İçe aktar",
            onConfirm = { vm.importModel(uri, it); pendingUri = null },
            onDismiss = { pendingUri = null },
        )
    }
    renaming?.let { m ->
        NameDialog(title = "Adını değiştir", initial = m.second, confirm = "Kaydet",
            onConfirm = { vm.renameModel(m.first, it); renaming = null }, onDismiss = { renaming = null })
    }
    deleting?.let { m ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text("\"${m.second}\" silinsin mi?") },
            text = { Text("Bu ses modeli telefondan silinecek. Tekrar kullanmak için zip dosyasını yeniden içe aktarman gerekir.") },
            confirmButton = { TextButton(onClick = { vm.deleteModel(m.first); deleting = null }) { Text("Sil") } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("Vazgeç") } },
        )
    }
}

@Composable
private fun NameDialog(title: String, initial: String, confirm: String, onConfirm: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                value = name, onValueChange = { name = it }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                textStyle = LocalTextStyle.current.copy(fontSize = 20.sp),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { if (name.isNotBlank()) onConfirm(name) }),
            )
        },
        confirmButton = { TextButton(onClick = { onConfirm(name) }, enabled = name.isNotBlank()) { Text(confirm) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Vazgeç") } },
    )
}

// ------------------------------------------------------------------ Tanıtım turu

private class TourStep(val tab: Tab, val title: String, val text: String)

private val TOUR = listOf(
    TourStep(Tab.Konus, "Sesim'e hoş geldin 👋",
        "Sesim, konuşmak zorlaştığında yazdıklarını senin yerine söyler. İnternet gerekmez; her şey telefonda çalışır. Kısa bir tur yapalım."),
    TourStep(Tab.Konus, "Konuş",
        "Söylemek istediğini yaz ve ▶ Konuş'a bas. ⌄ ya da boş bir yere dokunmak klavyeyi kapatır.\n\n" +
            "+ Sakla: cümleyi aşağıdaki hazır düğmelere ekler.\n⬇: yazdığının sesini dosya olarak kaydeder ya da gönderir.\n" +
            "Hazır bir cümleye basılı tutarak silebilir ya da öne alabilirsin."),
    TourStep(Tab.Kayitlar, "Kayıtlarım",
        "\"Seni seviyorum\", isimler, gülme… Kendi gerçek sesinle kaydettiklerin olduğu gibi çalınır. " +
            "Kayıttan sonra bir ad verirsin; ✎ ile adını sonradan değiştirebilirsin."),
    TourStep(Tab.Banka, "Ses Bankası: kalıcı kendi sesin",
        "Ekrandaki cümleleri tek tek, sakin bir sesle oku. $BANK_MIN cümleye ulaşınca \"Sesimi oluştur\"a bas; " +
            "bu kayıtlarla senin sesine özel bir ses modeli eğitilir (birkaç saat sürer) ve hazır olunca buradan tek dokunuşla telefonuna kurulur.\n\n" +
            "450 cümleye kadar devam edip tekrar gönderirsen model yenilenir, sesin daha doğal olur."),
    TourStep(Tab.Klon, "Klon Ses: hemen, ama yavaş",
        "Klon ses için eğitim gerekmez: 5–8 saniyelik tek bir kayıt yeter, ses birkaç dakikada telefonda oluşturulur.\n\n" +
            "Ama her yeni cümleyi üretmek 20–90 saniye sürer ve yalnızca 64 bit telefonlarda çalışır. " +
            "Bu yüzden hazır cümleler önceden hazırlanıp saklanır; onlar anında çalar."),
    TourStep(Tab.Klon, "Hangisini kullanmalıyım?",
        "Klon Ses → hemen başlamak için. Tek kayıt, eğitim yok; sese benzerlik orta, yeni cümleler yavaş, 32 bit telefonda çalışmaz.\n\n" +
            "Ses Bankası → uzun vadede asıl çözüm. 145–450 cümle kaydı ve bir eğitim gerekir; " +
            "sonuç sana çok daha fazla benzer, her cümleyi 1–2 saniyede söyler ve her telefonda internetsiz çalışır.\n\n" +
            "Öneri: sesin henüz yerindeyken Ses Bankası'nı tamamla; beklerken Klon Ses'i kullanabilirsin."),
    TourStep(Tab.Ayarlar, "Ayarlar",
        "Konuşma hızını ayarla. Kendi sesin hazır olunca burada görünür; sesler arasında buradan geçiş yapabilirsin. Bu turu buradan yeniden açabilirsin."),
)

@Composable
private fun TourOverlay(step: Int, onBack: () -> Unit, onNext: () -> Unit, onSkip: () -> Unit) {
    val s = TOUR[step]
    Box(
        Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f))
            // Arkadaki ekranla etkileşimi engelle
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {},
        contentAlignment = Alignment.BottomCenter,
    ) {
        Card(Modifier.fillMaxWidth().padding(12.dp), elevation = CardDefaults.cardElevation(8.dp)) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("${step + 1} / ${TOUR.size}", fontSize = 13.sp, color = Muted)
                Text(s.title, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                Text(s.text, fontSize = 17.sp, lineHeight = 24.sp, modifier = Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState()))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = onSkip) { Text("Atla") }
                    Spacer(Modifier.weight(1f))
                    if (step > 0) OutlinedButton(onClick = onBack) { Text("Geri") }
                    Spacer(Modifier.width(8.dp))
                    Button(onClick = onNext) { Text(if (step == TOUR.lastIndex) "Başlayalım" else "İleri", fontSize = 17.sp) }
                }
            }
        }
    }
}

private fun androidx.activity.compose.ManagedActivityResultLauncher<Array<String>, android.net.Uri?>.launchZipPicker() =
    launch(arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"))
