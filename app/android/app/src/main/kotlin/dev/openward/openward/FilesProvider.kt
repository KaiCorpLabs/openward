package dev.openward.openward

import android.database.Cursor
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileNotFoundException

/**
 * OpenWard's files in the system's Files app and pickers: the folder where
 * SFTP starts on this side (`LocalFileSystem.home`), which no file manager
 * can open by itself since Android 11. Only that folder: the vault, `~/.ssh`
 * and the rest live in the app's internal storage, out of reach from here.
 *
 * A document's id is its path from the folder; the folder's own is ".".
 */
class FilesProvider : DocumentsProvider() {
    private companion object {
        const val ROOT = "."
        val ROOT_COLUMNS = arrayOf(
            Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY, Root.COLUMN_ICON, Root.COLUMN_FLAGS, Root.COLUMN_AVAILABLE_BYTES,
        )
        val DOCUMENT_COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS,
        )
    }

    override fun onCreate() = true

    /// Null while the storage is not there.
    private fun folder(): File? = context?.getExternalFilesDir(null)?.canonicalFile

    /// A link in the folder may point out of it: the real path decides.
    private fun file(id: String): File {
        val folder = folder() ?: throw FileNotFoundException(id)
        val file = File(folder, id).canonicalFile
        if (file != folder && !file.path.startsWith(folder.path + File.separator)) {
            throw FileNotFoundException(id)
        }
        return file
    }

    private fun id(file: File): String {
        val folder = folder() ?: throw FileNotFoundException(file.name)
        return if (file == folder) ROOT else file.relativeTo(folder).path
    }

    private fun existing(id: String): File =
        file(id).also { if (!it.exists()) throw FileNotFoundException(id) }

    private fun type(file: File): String =
        if (file.isDirectory) {
            Document.MIME_TYPE_DIR
        } else {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
                ?: "application/octet-stream"
        }

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val cursor = MatrixCursor(projection ?: ROOT_COLUMNS)
        val folder = folder() ?: return cursor
        cursor.newRow()
            .add(Root.COLUMN_ROOT_ID, ROOT)
            .add(Root.COLUMN_DOCUMENT_ID, ROOT)
            .add(Root.COLUMN_TITLE, "OpenWard")
            .add(Root.COLUMN_SUMMARY, context?.getString(R.string.files_summary))
            .add(Root.COLUMN_ICON, R.mipmap.ic_launcher)
            .add(
                Root.COLUMN_FLAGS,
                Root.FLAG_LOCAL_ONLY or Root.FLAG_SUPPORTS_CREATE or Root.FLAG_SUPPORTS_IS_CHILD,
            )
            .add(Root.COLUMN_AVAILABLE_BYTES, folder.usableSpace)
        return cursor
    }

    private fun MatrixCursor.add(file: File) {
        val id = id(file)
        val flags = when {
            id == ROOT -> Document.FLAG_DIR_SUPPORTS_CREATE
            file.isDirectory ->
                Document.FLAG_DIR_SUPPORTS_CREATE or Document.FLAG_SUPPORTS_DELETE or
                    Document.FLAG_SUPPORTS_RENAME
            else ->
                Document.FLAG_SUPPORTS_WRITE or Document.FLAG_SUPPORTS_DELETE or
                    Document.FLAG_SUPPORTS_RENAME
        }
        newRow()
            .add(Document.COLUMN_DOCUMENT_ID, id)
            .add(Document.COLUMN_DISPLAY_NAME, if (id == ROOT) "OpenWard" else file.name)
            .add(Document.COLUMN_MIME_TYPE, type(file))
            .add(Document.COLUMN_SIZE, if (file.isDirectory) null else file.length())
            .add(Document.COLUMN_LAST_MODIFIED, file.lastModified())
            .add(Document.COLUMN_FLAGS, flags)
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor =
        MatrixCursor(projection ?: DOCUMENT_COLUMNS).apply { add(existing(documentId)) }

    override fun queryChildDocuments(
        parentDocumentId: String,
        projection: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val cursor = MatrixCursor(projection ?: DOCUMENT_COLUMNS)
        existing(parentDocumentId).listFiles()?.forEach { cursor.add(it) }
        context?.contentResolver?.let { cursor.setNotificationUri(it, children(parentDocumentId)) }
        return cursor
    }

    private fun children(id: String) = DocumentsContract.buildChildDocumentsUri(
        "${context?.packageName}.documents", id,
    )

    private fun changed(folder: File) {
        context?.contentResolver?.notifyChange(children(id(folder)), null)
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean = try {
        file(documentId).path.startsWith(file(parentDocumentId).path + File.separator)
    } catch (_: FileNotFoundException) {
        false
    }

    override fun getDocumentType(documentId: String): String = type(existing(documentId))

    override fun openDocument(
        documentId: String,
        mode: String,
        signal: CancellationSignal?,
    ): ParcelFileDescriptor =
        ParcelFileDescriptor.open(existing(documentId), ParcelFileDescriptor.parseMode(mode))

    override fun createDocument(
        parentDocumentId: String,
        mimeType: String,
        displayName: String,
    ): String {
        val parent = existing(parentDocumentId)
        val made = free(parent, displayName)
        val done = if (mimeType == Document.MIME_TYPE_DIR) made.mkdir() else made.createNewFile()
        if (!done) throw FileNotFoundException(displayName)
        changed(parent)
        return id(made)
    }

    /// Never over something that is there: "name (1).ext", as the app.
    private fun free(parent: File, displayName: String): File {
        val name = displayName.replace(File.separatorChar, '_')
        if (name.isBlank() || name == "." || name == "..") throw FileNotFoundException(displayName)
        var made = File(parent, name)
        var n = 1
        while (made.exists()) {
            val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
            made = File(parent, "${name.substring(0, dot)} (${n++})${name.substring(dot)}")
        }
        return made
    }

    override fun deleteDocument(documentId: String) {
        val file = existing(documentId)
        if (id(file) == ROOT || !file.deleteRecursively()) throw FileNotFoundException(documentId)
        file.parentFile?.let { changed(it) }
    }

    override fun renameDocument(documentId: String, displayName: String): String {
        val file = existing(documentId)
        val parent = file.parentFile
        if (id(file) == ROOT || parent == null) throw FileNotFoundException(documentId)
        val to = free(parent, displayName)
        if (!file.renameTo(to)) throw FileNotFoundException(documentId)
        changed(parent)
        return id(to)
    }
}
