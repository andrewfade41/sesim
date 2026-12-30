package com.sesim.app

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import java.lang.ref.WeakReference
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.ConsumeParams
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams

/**
 * İsteğe bağlı destek alımları (Google Play Billing, tüketilebilir ürünler).
 * Alımlar hiçbir özelliği açmaz: Sesim ücretsizdir; destek sunucu ve geliştirme masraflarına katkıdır.
 */
class Support(ctx: Context, private val onChange: () -> Unit) {
    data class Item(val id: String, val title: String, val detail: String, val price: String?, val details: ProductDetails?)

    /** Uygulamada görünen sıra ve metinler (mağazadaki adlarla aynı). */
    private val catalog = listOf(
        Triple("tr.sesim.iletisim.destek250", "Sesim'e destek ol", "Sunucu ve geliştirme masraflarına katkı"),
        Triple("tr.sesim.iletisim.destek500", "Bir kişiye ses ol", "Bir kullanıcının ses eğitimini destekle"),
        Triple("tr.sesim.iletisim.destek1500", "Beş kişiye ses ol", "Beş kullanıcının ses eğitimini destekle"),
    )
    private var details: Map<String, ProductDetails> = emptyMap()
    var thanks = false; private set
    /** Son tüketilen alım (ürün, purchaseToken): destekçi listesine ad yazdırmak için. */
    var lastPurchase: Pair<String, String>? = null; private set
    var error: String? = null; private set

    val items: List<Item> get() = catalog.map { (id, t, d) ->
        val pd = details[id]
        Item(id, t, d, pd?.oneTimePurchaseOfferDetails?.formattedPrice, pd)
    }
    val ready get() = details.isNotEmpty()

    private val client: BillingClient = BillingClient.newBuilder(ctx.applicationContext)
        .setListener { result, purchases -> if (result.responseCode == BillingClient.BillingResponseCode.OK) purchases?.forEach(::consume) }
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    private val main = Handler(Looper.getMainLooper())
    private val allLoaded get() = catalog.all { details.containsKey(it.first) }
    /** Ürünler henüz yüklenmeden dokunulan seçenek: yüklenince ödeme ekranı açılır. */
    private var pending: Pair<WeakReference<Activity>, String>? = null
    var busy = false; private set

    /** Bağlanır ve ürünleri çeker; başarısız ya da eksik kalırsa artan aralıklarla yeniden dener. */
    fun connect(attempts: Int = 4) { attempt(0, attempts) }

    private fun attempt(n: Int, max: Int) {
        if (allLoaded) { finish(); return }
        if (n >= max) {
            error = if (ready) null else "Mağazaya şu an ulaşılamadı. Bir seçeneğe dokunarak tekrar deneyebilirsin."
            finish(); return
        }
        val retry = { main.postDelayed({ attempt(n + 1, max) }, 2000L * (n + 1)) }
        if (client.isReady) { load { if (allLoaded) finish() else retry() }; return }
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(r: BillingResult) {
                main.post { if (r.responseCode == BillingClient.BillingResponseCode.OK) load { if (allLoaded) finish() else retry() } else retry() }
            }
            override fun onBillingServiceDisconnected() {}
        })
    }

    private fun finish() {
        busy = false
        if (ready) error = null
        val p = pending; pending = null
        if (p != null) {
            val a = p.first.get(); val pd = details[p.second]
            if (a != null && pd != null) launch(a, pd)
        }
        onChange()
    }

    private fun load(done: () -> Unit) {
        val q = QueryProductDetailsParams.newBuilder().setProductList(catalog.map { (id, _, _) ->
            QueryProductDetailsParams.Product.newBuilder().setProductId(id).setProductType(BillingClient.ProductType.INAPP).build()
        }).build()
        client.queryProductDetailsAsync(q) { r, res ->
            main.post {
                if (r.responseCode == BillingClient.BillingResponseCode.OK) details = details + res.productDetailsList.associateBy { it.productId }
                onChange(); done()
            }
        }
        // Yarım kalmış (tüketilmemiş) alımları tamamla
        client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()) { r, list ->
            if (r.responseCode == BillingClient.BillingResponseCode.OK) list.forEach(::consume)
        }
    }

    fun buy(activity: Activity, item: Item) {
        val pd = details[item.id]
        if (pd != null) { launch(activity, pd); return }
        // Ürün henüz yüklenmedi: yeniden dene, gelirse ödeme ekranını aç.
        if (busy) return
        pending = WeakReference(activity) to item.id
        busy = true; error = null; onChange()
        connect(attempts = 2)
    }

    private fun launch(activity: Activity, pd: ProductDetails) {
        val p = BillingFlowParams.newBuilder().setProductDetailsParamsList(
            listOf(BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(pd).build())
        ).build()
        client.launchBillingFlow(activity, p)
    }

    private fun consume(p: Purchase) {
        if (p.purchaseState != Purchase.PurchaseState.PURCHASED) return
        client.consumeAsync(ConsumeParams.newBuilder().setPurchaseToken(p.purchaseToken).build()) { r, _ ->
            if (r.responseCode == BillingClient.BillingResponseCode.OK) {
                lastPurchase = p.products.firstOrNull()?.let { it to p.purchaseToken }
                thanks = true; onChange()
            }
        }
    }

    fun clearThanks() { thanks = false; onChange() }
}
