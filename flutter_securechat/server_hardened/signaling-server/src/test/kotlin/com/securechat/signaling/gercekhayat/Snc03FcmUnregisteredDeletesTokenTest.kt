package com.securechat.signaling.gercekhayat

import com.google.api.client.http.LowLevelHttpRequest
import com.google.api.client.http.LowLevelHttpResponse
import com.google.api.client.testing.http.MockHttpTransport
import com.google.api.client.testing.http.MockLowLevelHttpRequest
import com.google.api.client.testing.http.MockLowLevelHttpResponse
import com.google.auth.oauth2.AccessToken
import com.google.auth.oauth2.GoogleCredentials
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.Message
import com.securechat.signaling.ApnsVoipPushSender
import com.securechat.signaling.FcmPushSender
import com.securechat.signaling.FcmTokenStore
import com.securechat.signaling.ServerPrivacy
import com.securechat.signaling.db.Database
import java.util.Base64
import java.util.Date
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.BeforeAll
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestInstance
import org.testcontainers.DockerClientFactory
import org.testcontainers.containers.PostgreSQLContainer

@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class Snc03FcmUnregisteredDeletesTokenTest {

    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_snc03_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private lateinit var store: FcmTokenStore
    private var started = false

    @BeforeAll
    fun setUp() {
        assumeTrue(DockerClientFactory.instance().isDockerAvailable, "Docker required")
        postgres.start()
        started = true
        Database.init(postgres.jdbcUrl, postgres.username, postgres.password)
        Database.ensureSchema()
        ServerPrivacy.initialize()
        store = FcmTokenStore()
    }

    @AfterAll
    fun tearDown() {
        if (!started) return
        runCatching { Database.close() }
        postgres.stop()
    }

    private fun newPushSenderWithTransport(
        statusCode: Int,
        errorBody: String,
    ): Pair<FcmPushSender, FirebaseApp> {
        val transport = object : MockHttpTransport() {
            override fun buildRequest(method: String, url: String): LowLevelHttpRequest {
                return object : MockLowLevelHttpRequest() {
                    override fun execute(): LowLevelHttpResponse {
                        return MockLowLevelHttpResponse()
                            .setStatusCode(statusCode)
                            .setContentType("application/json; charset=UTF-8")
                            .setContent(errorBody)
                    }
                }
            }
        }
        val futureExpiry = Date(System.currentTimeMillis() + 3_600_000L)
        val credentials = GoogleCredentials.create(AccessToken("synthetic-local-access-token", futureExpiry))
        val options = FirebaseOptions.builder()
            .setCredentials(credentials)
            .setProjectId("synthetic-local-project")
            .setHttpTransport(transport)
            .build()
        val app = FirebaseApp.initializeApp(options, "snc03-${UUID.randomUUID()}")
        val messaging = FirebaseMessaging.getInstance(app)

        // Uretimdeki FcmPushSender(tokenStore) kurucusuyla birebir ayni
        // registrationLookup + removeRejectedToken baglantisini kullanir,
        // yalniz ag yerine yerel MockHttpTransport uzerinden gercek FirebaseMessaging SDK'sini cagirir.
        val ctor = FcmPushSender::class.java.declaredConstructors.single { it.parameterCount == 7 }
        ctor.isAccessible = true
        val sender = ctor.newInstance(
            { userId: String -> store.getRegistration(userId) },
            { userId: String, rejected: String -> store.removeRejectedToken(userId, rejected) },
            null,
            { message: Message ->
                messaging.send(message)
                Unit
            },
            { _: String -> null },
            { _: String, _: String -> },
            null as ApnsVoipPushSender?,
        ) as FcmPushSender
        return sender to app
    }

    private fun fcmRowsInDb(): Int = Database.getConnection().use { conn ->
        conn.createStatement().use { stmt ->
            stmt.executeQuery("SELECT COUNT(*) FROM fcm_tokens").use { rs ->
                rs.next()
                rs.getInt(1)
            }
        }
    }

    @Test
    fun `SNC-03 FCM UNREGISTERED dondugunde token kaydi onbellekten ve veritabanindan silinir`() = runBlocking {
        val unregisteredUser = UUID.randomUUID().toString()
        val unregisteredToken = "synthetic-fcm-unregistered-token-001"
        val hintKey = Base64.getUrlEncoder().withoutPadding().encodeToString(ByteArray(32) { (it + 3).toByte() })

        store.registerToken(unregisteredUser, unregisteredToken, hintKey)
        assertEquals(unregisteredToken, store.getToken(unregisteredUser))
        assertNotNull(store.getPushHintKey(unregisteredUser))
        val rowsBefore = fcmRowsInDb()

        val unregisteredJson = """
            {
              "error": {
                "code": 404,
                "message": "Requested entity was not found.",
                "status": "NOT_FOUND",
                "details": [
                  {
                    "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
                    "errorCode": "UNREGISTERED"
                  }
                ]
              }
            }
        """.trimIndent()

        val (unregisteredSender, unregisteredApp) = newPushSenderWithTransport(404, unregisteredJson)
        try {
            val sent = unregisteredSender.sendWakeUpPush(unregisteredUser, "encrypted_message")
            assertFalse(sent, "UNREGISTERED donen FCM istegi basarisiz donmeli")
        } finally {
            unregisteredApp.delete()
        }

        // Kayit hem onbellekten hem PostgreSQL tablosundan silinmis olmali.
        assertNull(store.getToken(unregisteredUser), "UNREGISTERED sonrasi onbellekteki token silinmeli")
        assertNull(store.getPushHintKey(unregisteredUser), "UNREGISTERED sonrasi push ipucu anahtari silinmeli")
        assertEquals(rowsBefore - 1, fcmRowsInDb(), "UNREGISTERED sonrasi veritabanindaki kayit silinmeli")

        // Yeni bir FcmTokenStore ornegiyle DB'den yeniden yuklendiginde de kayit bulunmamali.
        val reloadedStore = FcmTokenStore()
        assertNull(reloadedStore.getToken(unregisteredUser), "DB yeniden yuklemesinde de silinmis token donmemeli")

        // Karsilastirma: gecici 503 UNAVAILABLE hatasinda kayit silinmemeli.
        val healthyUser = UUID.randomUUID().toString()
        val healthyToken = "synthetic-fcm-healthy-token-002"
        store.registerToken(healthyUser, healthyToken, hintKey)
        val unavailableJson = """
            {
              "error": {
                "code": 503,
                "message": "Backend unavailable.",
                "status": "UNAVAILABLE",
                "details": [
                  {
                    "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
                    "errorCode": "UNAVAILABLE"
                  }
                ]
              }
            }
        """.trimIndent()
        val (unavailableSender, unavailableApp) = newPushSenderWithTransport(503, unavailableJson)
        try {
            assertFalse(unavailableSender.sendWakeUpPush(healthyUser, "encrypted_message"))
        } finally {
            unavailableApp.delete()
        }
        assertEquals(healthyToken, store.getToken(healthyUser), "Gecici UNAVAILABLE hatasi token kaydini silmemeli")
    }
}
