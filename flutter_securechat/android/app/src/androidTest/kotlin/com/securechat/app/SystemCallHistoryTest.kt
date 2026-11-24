package com.securechat.app

import android.Manifest
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.CallLog.Calls
import android.telecom.DisconnectCause
import android.telecom.TelecomManager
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
        val scenarios = listOf(Calls.INCOMING_TYPE to false, Calls.OUTGOING_TYPE to false,
            Calls.MISSED_TYPE to false, Calls.REJECTED_TYPE to false, Calls.REJECTED_TYPE to true)
        for ((type, immediately) in scenarios) {
            val id = "offer-" + UUID.randomUUID()
            val label = "Recents" + id.takeLast(8)
            val info = NativeCallInfo(id, "private", label, false, false)
            try {
                instrumentation.runOnMainSync {
                    if (type == Calls.OUTGOING_TYPE) SecureChatNativeCallController.reportOutgoing(context, info)
                    else SecureChatNativeCallController.reportIncoming(context, info, false)
                    if (immediately) assertTrue(NativeCallRegistry.declineFromNotification(id))
                }
                if (!immediately) {
                    val deadline = SystemClock.elapsedRealtime() + 10_000
                    while (NativeCallRegistry.connectionFor(id) == null && SystemClock.elapsedRealtime() < deadline) {
                        SystemClock.sleep(50)
                    }
                    assertTrue("Telecom did not bind the call", NativeCallRegistry.connectionFor(id) != null)
                    instrumentation.runOnMainSync {
                        when (type) {
                            Calls.INCOMING_TYPE -> NativeCallRegistry.answer(id)
                            Calls.OUTGOING_TYPE -> NativeCallRegistry.setActive(id)
                            Calls.REJECTED_TYPE -> assertTrue(NativeCallRegistry.declineFromNotification(id))
                        }
                    }
                }
            } finally {
                if (type != Calls.REJECTED_TYPE) instrumentation.runOnMainSync {
                    NativeCallRegistry.end(id, if (type == Calls.MISSED_TYPE) DisconnectCause.MISSED else DisconnectCause.LOCAL)
                }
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
                val recorded = requireNotNull(row) { "No Phone history entry for type $type (early=$immediately)" }
                try {
                    if (immediately && InstrumentationRegistry.getArguments().getString("checkDialerUi") == "true") {
                        val dialer = context.getSystemService(TelecomManager::class.java).defaultDialerPackage
                        val launch = ui.executeShellCommand("am start -W -a android.intent.action.VIEW -t vnd.android.cursor.dir/calls -p $dialer")
                        ParcelFileDescriptor.AutoCloseInputStream(launch).use { it.readBytes() }
                        val until = SystemClock.elapsedRealtime() + 12_000
                        var shown = false
                        while (!shown && SystemClock.elapsedRealtime() < until) {
                            val root = ui.rootInActiveWindow
                            shown = root != null && root.packageName == dialer &&
                                !root.findAccessibilityNodeInfosByText(label).isNullOrEmpty()
                            if (!shown) SystemClock.sleep(200)
                        }
                        assertTrue("Phone Recents did not display the rejected test call", shown)
                    }
                } finally {
                    resolver.delete(Calls.CONTENT_URI, "_id=? AND number=?", arrayOf(recorded.toString(), "$label@elcim.invalid"))
                }
            } finally {
                ui.dropShellPermissionIdentity()
            }
        }
    }
}
