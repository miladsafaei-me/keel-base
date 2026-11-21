package keel.offlinehost

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Modifier

/**
 * The override point OfflineWebActivity.storeClient(): a test build hands the host a stand-in store,
 * and the billing rules treat it exactly as they treat Play.
 */
class StoreClientOverrideTest {

    /** A stand-in as an app's QA build writes it: one active, renewing subscription, at once, offline. */
    private class ActiveStandIn(private val product: String) : StoreClient {
        val launched = mutableListOf<String?>()
        val acknowledged = mutableListOf<String>()
        override val ready = true
        override fun connect(done: (Boolean) -> Unit) = done(true)
        override fun queryPurchases(subscription: Boolean, done: (Boolean, List<OwnedItem>) -> Unit) =
            done(true, listOf(OwnedItem(listOf(product), purchased = true, pending = false, acknowledged = true, token = "qa", autoRenewing = true)))
        override fun queryProduct(productId: String, subscription: Boolean, done: (Boolean, ProductInfo?) -> Unit) =
            done(true, ProductInfo(null, emptyList()))
        override fun acknowledge(token: String) { acknowledged += token }
        override fun launch(host: Any, productId: String, offerToken: String?): Boolean { launched += offerToken; return false }
        override fun end() {}
    }

    /** A store that launches flows and reports their end, as PlayStore does. */
    private class ListeningStore : StoreClient {
        var listener: ((StoreResult, List<OwnedItem>?) -> Unit)? = null
        var items = listOf<OwnedItem>()
        override val ready = true
        override fun connect(done: (Boolean) -> Unit) = done(true)
        override fun queryPurchases(subscription: Boolean, done: (Boolean, List<OwnedItem>) -> Unit) = done(true, items)
        override fun queryProduct(productId: String, subscription: Boolean, done: (Boolean, ProductInfo?) -> Unit) =
            done(true, ProductInfo(null, listOf(Plan("monthly", "$4.00", "P1M", 4_000_000, "USD", "tok-m"))))
        override fun acknowledge(token: String) {}
        override fun launch(host: Any, productId: String, offerToken: String?) = true
        override fun end() {}
        override fun listen(onUpdate: (StoreResult, List<OwnedItem>?) -> Unit) { listener = onUpdate }
    }

    private class MapCache : KeyValue {
        val map = mutableMapOf<String, String?>()
        override fun get(key: String) = map[key]
        override fun put(values: Map<String, String?>) { map.putAll(values) }
    }

    @Test fun storeClientIsAProtectedOpenOverridePoint() {
        val m = OfflineWebActivity::class.java.getDeclaredMethod("storeClient")
        assertTrue("protected", Modifier.isProtected(m.modifiers))
        assertFalse("open", Modifier.isFinal(m.modifiers))
        assertEquals(StoreClient::class.java, m.returnType)
    }

    @Test fun anActiveStandInOpensProWithoutPlay() {
        val store = ActiveStandIn("pro")
        val changes = mutableListOf<String>()
        val core = BillingCore.listening(store, "pro", true, MapCache(), { changes += it }, {})
        core.connect()
        assertEquals(ProState.ACTIVE, core.state)
        assertTrue(core.entitlement().renewing)
        assertTrue(changes.last().startsWith("{\"state\":\"active\",\"subscription\":true"))
        assertTrue("nothing to acknowledge", store.acknowledged.isEmpty())
    }

    @Test fun aStandInThatIgnoresListenStillAnswersAPurchaseTap() {
        // The stand-in prices no plan and launches nothing: the page hears unavailable, the state stays active.
        val store = ActiveStandIn("pro")
        val results = mutableListOf<String>()
        val core = BillingCore.listening(store, "pro", true, MapCache(), {}, { results += it })
        core.connect()
        core.purchase(Any(), "monthly")
        assertEquals(listOf("{\"result\":\"unavailable\"}"), results)
        assertEquals(ProState.ACTIVE, core.state)
    }

    @Test fun listeningWiresTheStoresPurchaseReportToTheCore() {
        val store = ListeningStore()
        val results = mutableListOf<String>()
        val core = BillingCore.listening(store, "pro", true, MapCache(), {}, { results += it })
        core.connect()
        assertEquals(ProState.NONE, core.state)
        val report = store.listener ?: error("listening did not hand the store a listener")
        val bought = listOf(OwnedItem(listOf("pro"), purchased = true, pending = false, acknowledged = true, token = "t", autoRenewing = true))
        store.items = bought
        report(StoreResult.OK, bought)
        assertEquals(ProState.ACTIVE, core.state)
        assertEquals("{\"result\":\"ok\"}", results.last())
    }
}
