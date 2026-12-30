package com.sesim.app

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/** boralabs.app üzerindeki Sesim destekçileri listesi. */
object SupportersApi {
    private const val BASE = "https://boralabs.app/api/sesim/"

    data class State(val supporters: List<String>, val kurumsal: String?)

    suspend fun load(): State = withContext(Dispatchers.IO) {
        val c = URL(BASE + "destekciler").openConnection() as HttpURLConnection
        c.connectTimeout = 10000; c.readTimeout = 10000
        try {
            val o = JSONObject(c.inputStream.bufferedReader().readText())
            val a = o.getJSONArray("supporters")
            State((0 until a.length()).map { a.getString(it) }, o.optString("kurumsal").takeIf { !o.isNull("kurumsal") && it.isNotBlank() })
        } finally { c.disconnect() }
    }

    /** (başarılı mı, hata kodu) */
    suspend fun post(path: String, body: Map<String, String>): Pair<Boolean, String?> = withContext(Dispatchers.IO) {
        try {
            val c = URL(BASE + path).openConnection() as HttpURLConnection
            c.requestMethod = "POST"; c.doOutput = true
            c.connectTimeout = 10000; c.readTimeout = 15000
            c.setRequestProperty("content-type", "application/json")
            c.outputStream.use { it.write(JSONObject(body).toString().toByteArray()) }
            val stream = if (c.responseCode < 400) c.inputStream else c.errorStream
            val o = JSONObject(stream.bufferedReader().readText())
            c.disconnect()
            o.optBoolean("ok") to o.optString("error").ifBlank { null }
        } catch (e: Exception) { false to "network" }
    }
}

/** Alımdan sonra: teşekkür ve isteğe bağlı olarak adı destekçi listesine yazdırma. */
@Composable
fun SupporterNameDialog(purchase: Pair<String, String>?, onClose: () -> Unit) {
    var name by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var added by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text("Teşekkürler! 💚") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Desteğin sayesinde Sesim herkes için ücretsiz kalmaya devam ediyor.", fontSize = 17.sp)
                if (added) Text("Adın Destekçilerimiz listesine eklendi.", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                else if (purchase != null) {
                    Text(
                        "İstersen adını Ayarlar'daki Destekçilerimiz listesine yazalım. Liste herkese açıktır; ad, takma ad ya da baş harflerini yazabilirsin.",
                        fontSize = 14.sp, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = name, onValueChange = { name = it.take(24) }, singleLine = true,
                        label = { Text("Adın (isteğe bağlı)") },
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 14.sp) }
                    Button(
                        onClick = {
                            sending = true; error = null
                            scope.launch {
                                val (ok, err) = SupportersApi.post(
                                    "destekci",
                                    mapOf("platform" to "android", "productId" to purchase.first, "purchaseToken" to purchase.second, "name" to name),
                                )
                                sending = false
                                if (ok) added = true else error = when (err) {
                                    "name" -> "Bu ad kabul edilmedi. 2–24 karakter; harf, rakam ve boşluk kullanabilirsin."
                                    "network" -> "İnternete bağlanılamadı. Daha sonra tekrar dene."
                                    else -> "Şu an eklenemedi. Daha sonra tekrar dene."
                                }
                            }
                        },
                        enabled = name.trim().length >= 2 && !sending,
                        modifier = Modifier.fillMaxWidth(),
                    ) { if (sending) CircularProgressIndicator(Modifier.padding(2.dp)) else Text("Listeye ekle", fontSize = 17.sp) }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(if (added || purchase == null) "Kapat" else "Hayır, adım görünmesin") } },
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SupportersSection() {
    var state by remember { mutableStateOf<SupportersApi.State?>(null) }
    var failed by remember { mutableStateOf(false) }
    var report by remember { mutableStateOf<String?>(null) }
    var reported by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { try { state = SupportersApi.load() } catch (e: Exception) { failed = true } }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Destekçilerimiz 💚", fontSize = 20.sp, fontWeight = FontWeight.Bold)
        val s = state
        when {
            s != null -> {
                s.kurumsal?.let { Text(it, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }
                if (s.supporters.isEmpty()) Text("Henüz kimse yok. İlk destekçi sen olabilirsin.", fontSize = 14.sp, color = muted)
                else {
                    s.supporters.forEach { n ->
                        Text(n, fontSize = 16.sp, modifier = Modifier.fillMaxWidth().combinedClickable(onClick = {}, onLongClick = { report = n }).padding(vertical = 4.dp))
                    }
                    Text("Uygunsuz bir ad görürsen üzerine basılı tutup bildirebilirsin.", fontSize = 13.sp, color = muted)
                }
            }
            failed -> Text("Liste yüklenemedi (internet gerekir).", fontSize = 14.sp, color = muted)
            else -> CircularProgressIndicator()
        }
    }
    report?.let { n ->
        AlertDialog(
            onDismissRequest = { report = null },
            title = { Text("Bu adı bildir?") },
            text = { Text("\"$n\" adını uygunsuz olarak bildirirsen inceleyip gerekirse kaldıracağız.") },
            confirmButton = { TextButton(onClick = { report = null; scope.launch { SupportersApi.post("bildir", mapOf("name" to n)); reported = true } }) { Text("Bildir") } },
            dismissButton = { TextButton(onClick = { report = null }) { Text("Vazgeç") } },
        )
    }
    if (reported) AlertDialog(
        onDismissRequest = { reported = false },
        title = { Text("Bildirildi") },
        text = { Text("Teşekkürler. Bu adı inceleyip gerekirse kaldıracağız.") },
        confirmButton = { TextButton(onClick = { reported = false }) { Text("Tamam") } },
    )
}
