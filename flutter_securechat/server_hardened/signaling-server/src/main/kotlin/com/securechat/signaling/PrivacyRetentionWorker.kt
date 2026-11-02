package com.securechat.signaling

import com.securechat.signaling.db.Database
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.slf4j.LoggerFactory

private val retentionLog = LoggerFactory.getLogger("PrivacyRetentionWorker")

/**
 * Enforces the bounded persistence contract.
 *
 * Startup cleanup is synchronous and fail-closed. If a periodic cleanup later
 * fails, the privacy health gate closes, live sockets are disconnected and the
 * worker retries every minute. Traffic is admitted again only after a complete
 * transaction succeeds.
 */
object PrivacyRetentionWorker {
    private const val NORMAL_INTERVAL_MILLIS = 6 * 60 * 60 * 1000L
    private const val FAILURE_RETRY_MILLIS = 60 * 1000L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val healthy = AtomicBoolean(false)
    private var job: Job? = null
    private var fcmTokenStore: FcmTokenStore? = null
    private var apnsVoipTokenStore: ApnsVoipTokenStore? = null
    private var unhealthyHandler: (suspend () -> Unit)? = null

    @Synchronized
    fun start(
        fcmTokenStore: FcmTokenStore,
        apnsVoipTokenStore: ApnsVoipTokenStore? = null,
        onUnhealthy: suspend () -> Unit = {},
    ) {
        if (job != null) return
        this.fcmTokenStore = fcmTokenStore
        this.apnsVoipTokenStore = apnsVoipTokenStore
        this.unhealthyHandler = onUnhealthy

        // No listener is created until this transaction succeeds.
        runOnce()

        job = scope.launch {
            var nextDelay = NORMAL_INTERVAL_MILLIS
            while (isActive) {
                delay(nextDelay)
                try {
                    cleanupTransaction(ServerPrivacy.config, fcmTokenStore, apnsVoipTokenStore)
                    healthy.set(true)
                    nextDelay = NORMAL_INTERVAL_MILLIS
                } catch (error: Exception) {
                    val wasHealthy = healthy.getAndSet(false)
                    retentionLog.error(
                        "[Privacy] Retention cleanup failed; traffic gate closed: {}",
                        error.javaClass.simpleName,
                    )
                    if (wasHealthy) {
                        try {
                            unhealthyHandler?.invoke()
                        } catch (handlerError: Exception) {
                            retentionLog.error(
                                "[Privacy] Unhealthy handler failed: {}",
                                handlerError.javaClass.simpleName,
                            )
                        }
                    }
                    nextDelay = FAILURE_RETRY_MILLIS
                }
            }
        }
    }

    fun isHealthy(): Boolean = healthy.get()

    /** Visible for integration tests and operational maintenance commands. */
    fun runOnce(): RetentionResult = try {
        cleanupTransaction(ServerPrivacy.config, fcmTokenStore, apnsVoipTokenStore)
            .also { healthy.set(true) }
    } catch (error: Exception) {
        healthy.set(false)
        throw IllegalStateException("Privacy retention cleanup failed", error)
    }

    /** Explicit-config boundary used by PostgreSQL retention integration tests. */
    internal fun runOnce(config: PrivacyConfig): RetentionResult =
        cleanupTransaction(config, null, null)

    private fun cleanupTransaction(
        config: PrivacyConfig,
        tokenStore: FcmTokenStore?,
        voipTokenStore: ApnsVoipTokenStore?,
    ): RetentionResult {
        return Database.getConnection().use { connection ->
            connection.autoCommit = false
            try {
                AccountRecovery.purgeExpired(connection)
                // Replay penceresi kapanmis registration grant isaretleri.
                RegistrationGrants.purgeExpired(connection)
                // Gecmis gun kovalarindaki rehber kotasi satirlari.
                DirectoryQuota.purgeExpired(connection)
                val abuseReports = AbuseReports.purgeExpired(connection)
                val pushTokens = connection.prepareStatement(
                    "DELETE FROM fcm_tokens WHERE registered_on < CURRENT_DATE - ?",
                ).use { statement ->
                    statement.setInt(1, config.pushTokenRetentionDays)
                    statement.executeUpdate()
                }
                // Kalici VoIP token satirlari ayni pencereye tabidir; silme
                // store instance'i olmadan da yurur, yoksa gonderici
                // kapaliyken satirlar sinirsiz birikirdi.
                val voipTokens = ApnsVoipTokenStore.purgeExpired(
                    connection,
                    config.pushTokenRetentionDays,
                )
                connection.commit()
                val pushCutoff = System.currentTimeMillis() -
                    config.pushTokenRetentionDays * 86_400_000L
                tokenStore?.purgeExpiredMemory(pushCutoff)
                voipTokenStore?.purgeExpiredMemory(pushCutoff)
                RetentionResult(pushTokens, abuseReports, voipTokens)
            } catch (error: Exception) {
                connection.rollback()
                throw error
            } finally {
                connection.autoCommit = true
            }
        }.also { result ->
            if (result.total > 0) {
                retentionLog.info(
                    "[Privacy] Retention cleanup: push_tokens={}, abuse_reports={}, voip_tokens={}",
                    result.pushTokenRows,
                    result.abuseReportRows,
                    result.voipTokenRows,
                )
            }
        }
    }

    suspend fun stop() {
        val active = synchronized(this) {
            val current = job
            job = null
            fcmTokenStore = null
            apnsVoipTokenStore = null
            unhealthyHandler = null
            healthy.set(false)
            current
        }
        active?.cancelAndJoin()
    }
}

data class RetentionResult(
    val pushTokenRows: Int,
    val abuseReportRows: Int,
    val voipTokenRows: Int = 0,
) {
    val total: Int
        get() = pushTokenRows + abuseReportRows + voipTokenRows
}
