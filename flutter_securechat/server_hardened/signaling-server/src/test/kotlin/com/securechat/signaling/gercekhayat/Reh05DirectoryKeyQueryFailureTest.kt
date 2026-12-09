package com.securechat.signaling.gercekhayat

import com.securechat.signaling.DirectoryEligibilityUnavailable
import com.securechat.signaling.DirectorySnapshotCache
import com.securechat.signaling.PrivateDirectoryOprf
import com.securechat.signaling.UserRegistry
import com.securechat.signaling.db.Database
import java.io.File
import java.nio.file.Files
import java.nio.file.Path
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.interfaces.RSAPrivateCrtKey
import java.sql.DriverManager
import java.util.UUID
import org.junit.jupiter.api.AfterAll
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.BeforeAll
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestInstance
import org.testcontainers.DockerClientFactory
import org.testcontainers.containers.PostgreSQLContainer

@TestInstance(TestInstance.Lifecycle.PER_CLASS)
class Reh05DirectoryKeyQueryFailureTest {
    private val postgres = PostgreSQLContainer<Nothing>("postgres:16").apply {
        withDatabaseName("securechat_reh05_test")
        withUsername("securechat_test")
        withPassword("securechat_test_password")
    }
    private lateinit var directory: PrivateDirectoryOprf
    private lateinit var registry: UserRegistry
    private var started = false

    @BeforeAll
    fun setUp() {
        assumeTrue(
            DockerClientFactory.instance().isDockerAvailable,
            "Docker yok; REH-05 PostgreSQL sunucu testi atlandı",
        )
        postgres.start()
        started = true
        DriverManager.getConnection(postgres.jdbcUrl, postgres.username, postgres.password).use { conn ->
            val migrationDir = Path.of(System.getProperty("serverMigrationDir"))
            val lastMigration = File(System.getProperty("serverMigrationDir"))
                .listFiles { f -> f.name.startsWith("V") && f.name.endsWith(".sql") }
                ?.maxOf { it.name.removePrefix("V").substringBefore("__").toInt() }
                ?: error("Migration dizini okunamadı")
            for (version in 1..lastMigration) {
                val migration = Files.list(migrationDir).use { paths ->
                    paths.filter { it.fileName.toString().startsWith("V${version}__") }
                        .findFirst()
                        .orElseThrow()
                }
                conn.createStatement().use { stmt ->
                    stmt.execute(Files.readString(migration))
                }
            }
        }
        val generator = KeyPairGenerator.getInstance("RSA")
        generator.initialize(3072)
        directory = PrivateDirectoryOprf.forTest(
            generator.generateKeyPair().private as RSAPrivateCrtKey,
        )
        Database.init(postgres.jdbcUrl, postgres.username, postgres.password)
        registry = UserRegistry(directory)
    }

    @AfterAll
    fun tearDown() {
        DirectorySnapshotCache.invalidate()
        Database.close()
        if (started) postgres.stop()
    }

    @Test
    fun `REH-05 anahtar sorgusu gecici hata verdiginde anahtarsiz hesap gorunmez ve hata kalkinca gecerli liste doner`() {
        val readyId = UUID.randomUUID().toString()
        val keylessId = UUID.randomUUID().toString()
        val observerId = UUID.randomUUID().toString()

        val readyToken = directory.tokenForPhoneHash(sha256Hex("+905321000001"))
        val keylessToken = directory.tokenForPhoneHash(sha256Hex("+905321000002"))
        val readyLabel = directory.sealUserId(readyToken, readyId).label
        val keylessLabel = directory.sealUserId(keylessToken, keylessId).label

        registry.registerUser(readyId)
        registry.updateOwnDirectoryToken(readyId, readyToken)
        setOlmIdentity(readyId)

        registry.registerUser(keylessId)
        registry.updateOwnDirectoryToken(keylessId, keylessToken)
        // keylessId için olm_identity_key bilinçli olarak NULL bırakılır.

        registry.registerUser(observerId)
        DirectorySnapshotCache.invalidate()

        val t0 = 1_700_000_000_000L

        // 1. Soğuk önbellekte anahtar sorgusu hata verirse (null), anahtarsız hesap
        // sızdırılmaz; DirectoryEligibilityUnavailable fırlatılır (HttpRoutes 503 döner).
        assertThrows(DirectoryEligibilityUnavailable::class.java) {
            DirectorySnapshotCache.snapshotFor(
                requesterId = observerId,
                registry = registry,
                oprf = directory,
                nowMillis = t0,
                keylessUsers = { null },
            )
        }

        // 2. Normal sorgu çalıştığında hazır hesap görünür, anahtarsız hesap görünmez.
        val healthy = DirectorySnapshotCache.snapshotFor(
            requesterId = observerId,
            registry = registry,
            oprf = directory,
            nowMillis = t0,
        )
        val healthyLabels = healthy.entries.map { it.label }.toSet()
        assertTrue(readyLabel in healthyLabels, "Olm kimlikli hesap dizinde görünmeli")
        assertFalse(keylessLabel in healthyLabels, "Anahtarsız hesap mesajlaşılabilir görünmemeli")

        // 3. TTL dolduktan sonra anahtar sorgusu tekrar geçici hata verirse,
        // anahtarsız hesap yine sızdırılmaz (DirectoryEligibilityUnavailable).
        val expiredAt = t0 + DirectorySnapshotCache.TTL_MILLIS + 1L
        assertThrows(DirectoryEligibilityUnavailable::class.java) {
            DirectorySnapshotCache.snapshotFor(
                requesterId = observerId,
                registry = registry,
                oprf = directory,
                nowMillis = expiredAt,
                keylessUsers = { null },
            )
        }

        // 4. Geçici hata bitince geçerli hesaplar eksiksiz, anahtarsız hesap hariç döner.
        val recovered = DirectorySnapshotCache.snapshotFor(
            requesterId = observerId,
            registry = registry,
            oprf = directory,
            nowMillis = expiredAt + 1_000L,
        )
        val recoveredLabels = recovered.entries.map { it.label }.toSet()
        assertTrue(readyLabel in recoveredLabels)
        assertFalse(keylessLabel in recoveredLabels)
    }

    private fun setOlmIdentity(userId: String) {
        Database.getConnection().use { conn ->
            conn.prepareStatement(
                "UPDATE users SET olm_identity_key = ?, signing_public_key = ? WHERE user_id = ?::uuid",
            ).use { stmt ->
                stmt.setBytes(1, ByteArray(32) { 7 })
                stmt.setBytes(2, ByteArray(32) { 9 })
                stmt.setString(3, userId)
                stmt.executeUpdate()
            }
        }
    }

    private fun sha256Hex(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
}
