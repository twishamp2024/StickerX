package app.stickerx.stickerx_mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.content.UriMatcher
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.io.File

/**
 * Serves StickerX packs to WhatsApp through the public sticker-provider
 * contract used by the official WhatsApp sample app
 * (github.com/WhatsApp/stickers, Android/README.md).
 *
 * Packs are folders written by the Flutter side under
 * `filesDir/whatsapp_packs/<identifier>/` containing `contents.json`,
 * `tray.png` and the sticker `.webp` files. Only those files are served;
 * every path is validated so nothing outside a pack folder can be read.
 *
 * The provider is exported but guarded by
 * `android:readPermission="com.whatsapp.sticker.READ"`, which only WhatsApp holds.
 */
class StickerContentProvider : ContentProvider() {

    companion object {
        const val METADATA = "metadata"
        const val STICKERS = "stickers"
        const val STICKERS_ASSET = "stickers_asset"
        const val PACKS_DIR = "whatsapp_packs"

        // Cursor columns, as defined by the WhatsApp sticker provider contract.
        const val STICKER_PACK_IDENTIFIER_IN_QUERY = "sticker_pack_identifier"
        const val STICKER_PACK_NAME_IN_QUERY = "sticker_pack_name"
        const val STICKER_PACK_PUBLISHER_IN_QUERY = "sticker_pack_publisher"
        const val STICKER_PACK_ICON_IN_QUERY = "sticker_pack_icon"
        const val ANDROID_APP_DOWNLOAD_LINK_IN_QUERY = "android_play_store_link"
        const val IOS_APP_DOWNLOAD_LINK_IN_QUERY = "ios_app_download_link"
        const val PUBLISHER_EMAIL = "sticker_pack_publisher_email"
        const val PUBLISHER_WEBSITE = "sticker_pack_publisher_website"
        const val PRIVACY_POLICY_WEBSITE = "sticker_pack_privacy_policy_website"
        const val LICENSE_AGREEMENT_WEBSITE = "sticker_pack_license_agreement_website"
        const val IMAGE_DATA_VERSION = "image_data_version"
        const val AVOID_CACHE = "whatsapp_will_not_cache_stickers"
        const val ANIMATED_STICKER_PACK = "animated_sticker_pack"

        const val STICKER_FILE_NAME_IN_QUERY = "sticker_file_name"
        const val STICKER_FILE_EMOJI_IN_QUERY = "sticker_emoji"
        const val STICKER_FILE_ACCESSIBILITY_TEXT_IN_QUERY = "sticker_accessibility_text"

        private const val METADATA_CODE = 1
        private const val METADATA_CODE_FOR_SINGLE_PACK = 2
        private const val STICKERS_CODE = 3
        private const val STICKERS_ASSET_CODE = 4

        fun authority(packageName: String) = "$packageName.stickercontentprovider"

        private val FILE_NAME = Regex("^[A-Za-z0-9_.-]{1,128}\\.(webp|png)$")
    }

    private lateinit var authority: String
    private val matcher = UriMatcher(UriMatcher.NO_MATCH)

    override fun onCreate(): Boolean {
        authority = authority(context!!.packageName)
        matcher.addURI(authority, METADATA, METADATA_CODE)
        matcher.addURI(authority, "$METADATA/*", METADATA_CODE_FOR_SINGLE_PACK)
        matcher.addURI(authority, "$STICKERS/*", STICKERS_CODE)
        matcher.addURI(authority, "$STICKERS_ASSET/*/*", STICKERS_ASSET_CODE)
        return true
    }

    private data class Pack(val dir: File, val json: JSONObject) {
        val identifier: String get() = json.getString("identifier")
    }

    private fun packsRoot() = File(context!!.filesDir, PACKS_DIR)

    private fun loadPacks(): List<Pack> {
        val dirs = packsRoot().listFiles { f -> f.isDirectory && !f.name.endsWith(".partial") }
            ?: return emptyList()
        return dirs.sortedBy { it.name }.mapNotNull { dir ->
            try {
                val contents = JSONObject(File(dir, "contents.json").readText())
                val pack = contents.getJSONArray("sticker_packs").getJSONObject(0)
                if (pack.getString("identifier") == dir.name) Pack(dir, pack) else null
            } catch (_: Exception) {
                null // A broken folder never breaks the other packs.
            }
        }
    }

    private fun findPack(identifier: String) = loadPacks().firstOrNull { it.identifier == identifier }

    override fun query(
        uri: Uri, projection: Array<String>?, selection: String?,
        selectionArgs: Array<String>?, sortOrder: String?,
    ): Cursor? = when (matcher.match(uri)) {
        METADATA_CODE -> metadataCursor(loadPacks())
        METADATA_CODE_FOR_SINGLE_PACK -> metadataCursor(listOfNotNull(findPack(uri.lastPathSegment ?: "")))
        STICKERS_CODE -> stickersCursor(findPack(uri.lastPathSegment ?: ""))
        else -> throw IllegalArgumentException("Unknown URI: $uri")
    }

    private fun metadataCursor(packs: List<Pack>): Cursor {
        val c = MatrixCursor(arrayOf(
            STICKER_PACK_IDENTIFIER_IN_QUERY, STICKER_PACK_NAME_IN_QUERY,
            STICKER_PACK_PUBLISHER_IN_QUERY, STICKER_PACK_ICON_IN_QUERY,
            ANDROID_APP_DOWNLOAD_LINK_IN_QUERY, IOS_APP_DOWNLOAD_LINK_IN_QUERY,
            PUBLISHER_EMAIL, PUBLISHER_WEBSITE, PRIVACY_POLICY_WEBSITE,
            LICENSE_AGREEMENT_WEBSITE, IMAGE_DATA_VERSION, AVOID_CACHE, ANIMATED_STICKER_PACK,
        ))
        for (p in packs) {
            val j = p.json
            c.addRow(arrayOf<Any>(
                p.identifier,
                j.optString("name"),
                j.optString("publisher"),
                j.optString("tray_image_file", "tray.png"),
                j.optString("android_play_store_link"),
                j.optString("ios_app_store_link"),
                j.optString("publisher_email"),
                j.optString("publisher_website"),
                j.optString("privacy_policy_website"),
                j.optString("license_agreement_website"),
                j.optString("image_data_version", "1"),
                if (j.optBoolean("avoid_cache", false)) 1 else 0,
                if (j.optBoolean("animated_sticker_pack", false)) 1 else 0,
            ))
        }
        c.setNotificationUri(context!!.contentResolver, Uri.parse("content://$authority/$METADATA"))
        return c
    }

    private fun stickersCursor(pack: Pack?): Cursor {
        val c = MatrixCursor(arrayOf(
            STICKER_FILE_NAME_IN_QUERY, STICKER_FILE_EMOJI_IN_QUERY,
            STICKER_FILE_ACCESSIBILITY_TEXT_IN_QUERY,
        ))
        if (pack != null) {
            val stickers = pack.json.getJSONArray("stickers")
            for (i in 0 until stickers.length()) {
                val s = stickers.getJSONObject(i)
                val emojis = s.optJSONArray("emojis")
                val joined = buildList {
                    if (emojis != null) for (k in 0 until emojis.length()) add(emojis.getString(k))
                }.joinToString(",")
                c.addRow(arrayOf<Any>(s.getString("image_file"), joined, s.optString("accessibility_text")))
            }
        }
        return c
    }

    override fun openAssetFile(uri: Uri, mode: String): AssetFileDescriptor? {
        if (matcher.match(uri) != STICKERS_ASSET_CODE) return null
        val seg = uri.pathSegments
        if (seg.size != 3) return null
        val identifier = seg[1]
        val fileName = seg[2]
        if (!FILE_NAME.matches(fileName)) return null
        val pack = findPack(identifier) ?: return null
        // Only files the pack declares are served.
        val declared = buildSet {
            add(pack.json.optString("tray_image_file", "tray.png"))
            val st = pack.json.getJSONArray("stickers")
            for (i in 0 until st.length()) add(st.getJSONObject(i).getString("image_file"))
        }
        if (fileName !in declared) return null
        val file = File(pack.dir, fileName)
        if (file.canonicalFile.parentFile != pack.dir.canonicalFile || !file.isFile) return null
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        return AssetFileDescriptor(pfd, 0, AssetFileDescriptor.UNKNOWN_LENGTH)
    }

    override fun getType(uri: Uri): String? = when (matcher.match(uri)) {
        METADATA_CODE -> "vnd.android.cursor.dir/vnd.$authority.$METADATA"
        METADATA_CODE_FOR_SINGLE_PACK -> "vnd.android.cursor.item/vnd.$authority.$METADATA"
        STICKERS_CODE -> "vnd.android.cursor.dir/vnd.$authority.$STICKERS"
        STICKERS_ASSET_CODE -> if (uri.lastPathSegment?.endsWith(".png") == true) "image/png" else "image/webp"
        else -> throw IllegalArgumentException("Unknown URI: $uri")
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?): Int =
        throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<String>?): Int =
        throw UnsupportedOperationException()
}
