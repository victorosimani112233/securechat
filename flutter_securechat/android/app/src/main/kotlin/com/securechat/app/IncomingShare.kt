package com.securechat.app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.provider.OpenableColumns
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Publish a complete batch only after copying the sender's temporary grants. */
internal class IncomingShare(private val context: Context) {
    val directory get() = File(context.cacheDir, "share-inbox")
    private val maxFile = 100L * 1024 * 1024

    @Suppress("DEPRECATION")
    fun import(intent: Intent) {
        val streams = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> return
        }.ifEmpty {
            val clip = intent.clipData
            require((clip?.itemCount ?: 0) <= 10)
            (0 until (clip?.itemCount ?: 0)).mapNotNull { clip?.getItemAt(it)?.uri }
        }
        require(streams.size <= 10)
        val root = directory.apply { mkdirs() }
        val id = UUID.randomUUID().toString()
        val tmp = File(root, "partial-$id")
        check(tmp.mkdir())
        try {
            val items = JSONArray()
            var total = 0L
            for ((index, uri) in streams.withIndex()) {
                require(uri.scheme == "content")
                val authority = uri.authority.orEmpty().substringAfterLast('@')
                require(authority != "${context.packageName}.fileprovider")
                val provider = context.packageManager.resolveContentProvider(authority, 0)
                require(provider?.applicationInfo?.uid != Process.myUid())
                // A sender may only delegate access it holds. Never use our
                // contacts/media permissions to read an arbitrary supplied URI.
                require(context.checkUriPermission(uri, Process.myPid(), Process.myUid(),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED)
                val resolver = context.contentResolver
                val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "file"
                val mime = resolver.getType(uri) ?: intent.type?.takeUnless { '*' in it }.orEmpty()
                resolver.openInputStream(uri)!!.use { input ->
                    File(tmp, index.toString()).outputStream().buffered().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var size = 0L
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            size += n
                            total += n
                            require(size <= maxFile && total <= 2 * maxFile)
                            output.write(buffer, 0, n)
                        }
                    }
                }
                items.put(JSONObject().put("name", name.take(255)).put("mime", mime))
            }
            if (items.length() == 0) {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                require(!text.isNullOrEmpty() && text.length <= 1_000_000)
                File(tmp, "0").writeText(text)
                items.put(JSONObject().put("name", "text.txt").put("mime", "text/plain"))
            }
            File(tmp, "items.json").writeText(items.toString())
            check(tmp.renameTo(File(root, "ready-$id")))
        } finally {
            if (tmp.exists()) tmp.deleteRecursively()
        }
    }
}
