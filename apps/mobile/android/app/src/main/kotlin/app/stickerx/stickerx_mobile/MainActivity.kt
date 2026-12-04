package app.stickerx.stickerx_mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hosts Flutter and implements two platform channels:
 *
 *  * `app.stickerx/whatsapp` — official WhatsApp "add sticker pack" flow:
 *    `ENABLE_STICKER_PACK` intent + whitelist check via WhatsApp's public
 *    provider. No private APIs are used.
 *  * `app.stickerx/share_in` — images shared *into* StickerX from other apps
 *    (ACTION_SEND / ACTION_SEND_MULTIPLE). Streams are copied to the cache
 *    directory and their paths handed to Flutter.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val ADD_PACK_REQUEST = 200
        private const val CONSUMER_PACKAGE = "com.whatsapp"
        private const val BUSINESS_PACKAGE = "com.whatsapp.w4b"
        private const val CONSUMER_WHITELIST_AUTHORITY = "com.whatsapp.provider.sticker_whitelist_check"
        private const val BUSINESS_WHITELIST_AUTHORITY = "com.whatsapp.w4b.provider.sticker_whitelist_check"
    }

    private var pendingAdd: MethodChannel.Result? = null
    private var shareChannel: MethodChannel? = null
    private val pendingShared = mutableListOf<String>()
    private var sharedUnreadable = 0
    private var sharedUnsupported = 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "app.stickerx/whatsapp").setMethodCallHandler { call, result ->
            when (call.method) {
                "packsDirectory" -> result.success(File(filesDir, StickerContentProvider.PACKS_DIR).absolutePath)
                "status" -> {
                    val id = call.argument<String>("identifier") ?: ""
                    result.success(mapOf(
                        "consumerInstalled" to isInstalled(CONSUMER_PACKAGE),
                        "businessInstalled" to isInstalled(BUSINESS_PACKAGE),
                        "consumerAdded" to isWhitelisted(CONSUMER_WHITELIST_AUTHORITY, id),
                        "businessAdded" to isWhitelisted(BUSINESS_WHITELIST_AUTHORITY, id),
                    ))
                }
                "notifyChanged" -> {
                    contentResolver.notifyChange(
                        Uri.parse("content://${StickerContentProvider.authority(packageName)}/${StickerContentProvider.METADATA}"), null)
                    result.success(null)
                }
                "addPack" -> addPack(
                    call.argument<String>("identifier") ?: "",
                    call.argument<String>("name") ?: "",
                    call.argument<String>("target"),
                    result,
                )
                else -> result.notImplemented()
            }
        }

        shareChannel = MethodChannel(messenger, "app.stickerx/share_in").also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method == "takeShared") {
                    result.success(mapOf(
                        "paths" to pendingShared.toList(),
                        "unreadable" to sharedUnreadable,
                        "unsupported" to sharedUnsupported,
                    ))
                    pendingShared.clear()
                    sharedUnreadable = 0
                    sharedUnsupported = 0
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) collectShared(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (collectShared(intent)) shareChannel?.invokeMethod("sharedAvailable", null)
    }

    // ------------------------------------------------------------ WhatsApp

    private fun isInstalled(pkg: String): Boolean = try {
        if (Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION") packageManager.getPackageInfo(pkg, 0)
        }
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    /** Asks WhatsApp's public whitelist provider whether a pack was added. */
    private fun isWhitelisted(whitelistAuthority: String, identifier: String): Boolean {
        if (identifier.isEmpty()) return false
        return try {
            val uri = Uri.Builder().scheme("content").authority(whitelistAuthority)
                .appendPath("is_whitelisted")
                .appendQueryParameter("authority", StickerContentProvider.authority(packageName))
                .appendQueryParameter("identifier", identifier)
                .build()
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                c.moveToFirst() && c.getInt(c.getColumnIndexOrThrow("result")) == 1
            } ?: false
        } catch (_: Exception) {
            false
        }
    }

    private fun addPack(identifier: String, name: String, target: String?, result: MethodChannel.Result) {
        if (pendingAdd != null) {
            result.error("busy", "Another pack is being added.", null)
            return
        }
        val intent = Intent("com.whatsapp.intent.action.ENABLE_STICKER_PACK").apply {
            putExtra("sticker_pack_id", identifier)
            putExtra("sticker_pack_authority", StickerContentProvider.authority(packageName))
            putExtra("sticker_pack_name", name)
        }
        val consumer = isInstalled(CONSUMER_PACKAGE)
        val business = isInstalled(BUSINESS_PACKAGE)
        val launch: Intent = when {
            target == "consumer" && consumer -> intent.setPackage(CONSUMER_PACKAGE)
            target == "business" && business -> intent.setPackage(BUSINESS_PACKAGE)
            consumer && business -> Intent.createChooser(intent, "Add to WhatsApp")
            consumer -> intent.setPackage(CONSUMER_PACKAGE)
            business -> intent.setPackage(BUSINESS_PACKAGE)
            else -> {
                result.error("not_installed", "WhatsApp is not installed on this device.", null)
                return
            }
        }
        try {
            pendingAdd = result
            @Suppress("DEPRECATION") startActivityForResult(launch, ADD_PACK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingAdd = null
            result.error("not_installed", "WhatsApp could not be opened.", null)
        }
    }

    @Deprecated("Uses the activity-result API required by the WhatsApp intent contract.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ADD_PACK_REQUEST) return
        val r = pendingAdd ?: return
        pendingAdd = null
        val validationError = data?.getStringExtra("validation_error")
        r.success(mapOf(
            "ok" to (resultCode == Activity.RESULT_OK),
            "cancelled" to (resultCode == Activity.RESULT_CANCELED && validationError == null),
            "validationError" to validationError,
        ))
    }

    // ------------------------------------------------------------ share-in

    private fun collectShared(intent: Intent?): Boolean {
        if (intent == null) return false
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> streamExtra(intent)?.let { uris.add(it) }
            Intent.ACTION_SEND_MULTIPLE -> uris.addAll(streamListExtra(intent))
            else -> return false
        }
        val dir = File(cacheDir, "shared_in").apply { mkdirs() }
        if (uris.isEmpty()) return false
        for ((i, u) in uris.take(50).withIndex()) {
            try {
                val type = contentResolver.getType(u) ?: ""
                if (!type.startsWith("image/")) {
                    sharedUnsupported++
                    continue
                }
                val out = File(dir, "shared_${System.currentTimeMillis()}_$i")
                val stream = contentResolver.openInputStream(u)
                if (stream == null) {
                    sharedUnreadable++
                    continue
                }
                stream.use { input -> out.outputStream().use { input.copyTo(it) } }
                pendingShared.add(out.absolutePath)
            } catch (e: Exception) {
                // Usually a missing URI permission from the sending app.
                Log.w("StickerX", "Could not read shared item: ${e.javaClass.simpleName}")
                sharedUnreadable++
            }
        }
        sharedUnsupported += (uris.size - 50).coerceAtLeast(0)
        // Report even when nothing was readable, so the user hears why.
        return true
    }

    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM)

    private fun streamListExtra(intent: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else @Suppress("DEPRECATION") intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)) ?: emptyList()
}
