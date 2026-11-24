package com.securechat.app

import android.Manifest
import android.os.Build
import android.os.SystemClock
import android.provider.CallLog.Calls
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SystemCallHistoryTest {
    @Test
    fun telecomLogsAppCallsWithoutWritingTheAccountOrPhone() {
        // A physical test phone must explicitly opt in to temporary Phone entries.
        val physicalTest = InstrumentationRegistry.getArguments().getString("physicalCallHistoryTest") == "true"
        assumeTrue(Build.VERSION.SDK_INT >= 29 && (physicalTest || Build.HARDWARE in setOf("ranchu", "goldfish")))
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val resolver = context.contentResolver
        for (type in listOf(Calls.INCOMING_TYPE, Calls.OUTGOING_TYPE, Calls.MISSED_TYPE)) {
            val id = UUID.randomUUID().toString()
            val label = "Recents" + id.take(8)
            val info = NativeCallInfo(id, "private", label, false, false)
            try {
                instrumentation.runOnMainSync {
                    if (type == Calls.OUTGOING_TYPE) SecureChatNativeCallController.reportOutgoing(context, info)
                    else SecureChatNativeCallController.reportIncoming(context, info, false)
                }
                val deadline = SystemClock.elapsedRealtime() + 10_000
                while (NativeCallRegistry.connectionFor(id) == null && SystemClock.elapsedRealtime() < deadline) {
                    SystemClock.sleep(50)
                }
                assertTrue("Telecom did not bind the call", NativeCallRegistry.connectionFor(id) != null)
                instrumentation.runOnMainSync {
                    when (type) {
                        Calls.INCOMING_TYPE -> NativeCallRegistry.answer(id)
                        Calls.OUTGOING_TYPE -> NativeCallRegistry.setActive(id)
                    }
                }
            } finally {
                instrumentation.runOnMainSync { NativeCallRegistry.end(id, missed = type == Calls.MISSED_TYPE) }
            }
            val ui = instrumentation.uiAutomation
            ui.adoptShellPermissionIdentity(Manifest.permission.READ_CALL_LOG, Manifest.permission.WRITE_CALL_LOG)
            try {
                val deadline = SystemClock.elapsedRealtime() + 8_000
                var row: Long? = null
                while (row == null && SystemClock.elapsedRealtime() < deadline) {
                    resolver.query(Calls.CONTENT_URI, arrayOf(Calls._ID), "number=? AND type=?",
                        arrayOf("$label@elcim.invalid", type.toString()), null)?.use {
                        if (it.moveToFirst()) row = it.getLong(0)
                    }
                    if (row == null) SystemClock.sleep(100)
                }
                val recorded = requireNotNull(row) { "No Phone history entry for call type $type" }
                resolver.delete(Calls.CONTENT_URI, "_id=? AND number=?", arrayOf(recorded.toString(), "$label@elcim.invalid"))
            } finally {
                ui.dropShellPermissionIdentity()
            }
        }
    }
}
