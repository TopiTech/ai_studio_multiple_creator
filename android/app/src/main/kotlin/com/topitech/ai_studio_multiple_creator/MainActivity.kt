package com.topitech.ai_studio_multiple_creator

import android.net.Uri
import android.provider.DocumentsContract
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.io.InterruptedIOException
import java.util.LinkedHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    companion object {
        private const val SAF_EXPORT_CHANNEL =
            "com.topitech.ai_studio_multiple_creator/saf_export"
        private const val GENERATED_IMAGES_DIR = "generated_images"
        private const val MAX_FILE_NAME_LENGTH = 200
        private const val MAX_INLINE_WRITE_BYTES = 10 * 1024 * 1024
        private const val MAX_CANCELLED_WRITES = 128
        private val INVALID_FILE_NAME_CHARS = setOf(
            '/', '\\', ':', '*', '?', '"', '<', '>', '|',
            '\u200B', '\u200C', '\u200D', '\u200E', '\u200F',
            '\u202A', '\u202B', '\u202C', '\u202D', '\u202E',
            '\u2066', '\u2067', '\u2068', '\u2069',
            '\uFEFF',
        )
        private val MIME_TYPE_REGEX =
            Regex("^[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]{0,63}/[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]{0,63}$")
    }

    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val deleteExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val isEngineAttached = AtomicBoolean(false)
    private val cancelledWritesLock = Any()
    private val cancelledWrites = LinkedHashMap<String, AtomicBoolean>()
    private var safExportChannel: MethodChannel? = null

    private fun markWriteCancelled(requestId: String) {
        synchronized(cancelledWritesLock) {
            val existing = cancelledWrites[requestId]
            if (existing != null) {
                existing.set(true)
            } else {
                cancelledWrites[requestId] = AtomicBoolean(true)
                if (cancelledWrites.size > MAX_CANCELLED_WRITES) {
                    val iter = cancelledWrites.entries.iterator()
                    while (iter.hasNext() && cancelledWrites.size > MAX_CANCELLED_WRITES) {
                        if (iter.next().value.get()) {
                            iter.remove()
                        }
                    }
                }
            }
        }
    }

    private fun getOrCreateWriteCancelFlag(requestId: String): AtomicBoolean {
        synchronized(cancelledWritesLock) {
            return cancelledWrites.getOrPut(requestId) { AtomicBoolean(false) }
        }
    }

    private fun removeWriteCancelFlag(requestId: String) {
        synchronized(cancelledWritesLock) {
            cancelledWrites.remove(requestId)
        }
    }

    private fun cancelAndClearAllWrites() {
        synchronized(cancelledWritesLock) {
            cancelledWrites.values.forEach { it.set(true) }
            cancelledWrites.clear()
        }
    }

    private fun safeArgsMap(raw: Any?): Map<*, *>? = raw as? Map<*, *>

    private fun safeStringArg(args: Map<*, *>?, key: String): String? =
        args?.get(key) as? String

    private fun safeBytesArg(args: Map<*, *>?, key: String): ByteArray? =
        args?.get(key) as? ByteArray

    private fun isWriteCancelled(cancelFlag: AtomicBoolean?): Boolean {
        return (cancelFlag?.get() == true) ||
            Thread.currentThread().isInterrupted ||
            !isEngineAttached.get() ||
            isDestroyed
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        isEngineAttached.set(true)

        safExportChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SAF_EXPORT_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                val args = safeArgsMap(call.arguments)
                if (call.method == "cancelWrite") {
                    val requestId = safeStringArg(args, "requestId")?.trim()
                    if (requestId.isNullOrEmpty()) {
                        result.error("INVALID_ARGS", "Invalid requestId", null)
                        return@setMethodCallHandler
                    }
                    markWriteCancelled(requestId)
                    result.success(true)
                    return@setMethodCallHandler
                }

                if (call.method == "deleteDocument") {
                    val docUriRaw = safeStringArg(args, "documentUri")
                    val parsedDocUri = docUriRaw?.let { runCatching { Uri.parse(it) }.getOrNull() }
                    if (docUriRaw.isNullOrBlank() ||
                        parsedDocUri == null ||
                        parsedDocUri.scheme != "content" ||
                        !runCatching {
                            DocumentsContract.isDocumentUri(this, parsedDocUri)
                        }.getOrDefault(false)
                    ) {
                        result.error("INVALID_ARGS", "Invalid documentUri", null)
                        return@setMethodCallHandler
                    }
                    try {
                        deleteExecutor.execute {
                            if (!isEngineAttached.get() || isDestroyed) {
                                return@execute
                            }
                            try {
                                val deleted = DocumentsContract.deleteDocument(
                                    contentResolver,
                                    parsedDocUri,
                                )
                                runOnUiThread {
                                    if (isEngineAttached.get() && !isDestroyed) {
                                        result.success(deleted)
                                    }
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    if (isEngineAttached.get() && !isDestroyed) {
                                        result.error(
                                            "SAF_DELETE_FAILED",
                                            e.message ?: e.javaClass.simpleName,
                                            null,
                                        )
                                    }
                                }
                            }
                        }
                    } catch (e: RejectedExecutionException) {
                        result.error(
                            "SAF_EXECUTOR_SHUTDOWN",
                            e.message ?: "Executor is shut down",
                            null,
                        )
                    }
                    return@setMethodCallHandler
                }

                val isStreamFromFile = call.method == "writeFileToTree"
                if (call.method != "writeDocumentToTree" && !isStreamFromFile) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val requestId = safeStringArg(args, "requestId")?.trim()?.takeIf { it.isNotEmpty() }
                val treeUriRaw = safeStringArg(args, "treeUri")
                val rawFileName = safeStringArg(args, "fileName")
                val mimeType = safeStringArg(args, "mimeType")?.trim()
                val bytes = if (isStreamFromFile) null else safeBytesArg(args, "bytes")
                val sourceFilePath = if (isStreamFromFile) {
                    safeStringArg(args, "sourceFilePath")?.trim()
                } else {
                    null
                }
                val parsedTreeUri = treeUriRaw?.let { runCatching { Uri.parse(it) }.getOrNull() }

                val invalidPayload = if (isStreamFromFile) {
                    sourceFilePath.isNullOrEmpty()
                } else {
                    bytes == null || bytes.isEmpty() || bytes.size > MAX_INLINE_WRITE_BYTES
                }
                if (treeUriRaw.isNullOrBlank() ||
                    parsedTreeUri == null ||
                    parsedTreeUri.scheme != "content" ||
                    !runCatching {
                        DocumentsContract.isTreeUri(parsedTreeUri)
                    }.getOrDefault(false) ||
                    rawFileName == null ||
                    !isValidFileName(rawFileName) ||
                    mimeType.isNullOrEmpty() ||
                    !MIME_TYPE_REGEX.matches(mimeType) ||
                    invalidPayload
                ) {
                    if (requestId != null) {
                        removeWriteCancelFlag(requestId)
                    }
                    result.error(
                        "INVALID_ARGS",
                        "Invalid treeUri, fileName, mimeType, or payload",
                        null,
                    )
                    return@setMethodCallHandler
                }

                val safeFileName = rawFileName
                val cancelFlag = requestId?.let { getOrCreateWriteCancelFlag(it) }

                try {
                    ioExecutor.execute {
                        if (isWriteCancelled(cancelFlag)) {
                            if (requestId != null) {
                                removeWriteCancelFlag(requestId)
                            }
                            runOnUiThread {
                                if (isEngineAttached.get() && !isDestroyed) {
                                    result.error("SAF_EXPORT_CANCELLED", "SAF export cancelled", null)
                                }
                            }
                            return@execute
                        }
                        var createdUri: Uri? = null
                        try {
                            val sourceFile = if (isStreamFromFile) {
                                resolveAllowedSourceFile(sourceFilePath!!)
                            } else {
                                null
                            }
                            if (isWriteCancelled(cancelFlag)) {
                                throw InterruptedIOException("SAF export cancelled")
                            }
                            val treeDocId = DocumentsContract.getTreeDocumentId(parsedTreeUri)
                            val parentUri = DocumentsContract.buildDocumentUriUsingTree(
                                parsedTreeUri,
                                treeDocId,
                            )
                            val targetUri = DocumentsContract.createDocument(
                                contentResolver,
                                parentUri,
                                mimeType,
                                safeFileName,
                            ) ?: throw IOException("Failed to create SAF document: $safeFileName")
                            createdUri = targetUri
                            if (isWriteCancelled(cancelFlag)) {
                                throw InterruptedIOException("SAF export cancelled")
                            }

                            val outputStream = try {
                                contentResolver.openOutputStream(targetUri, "wt")
                            } catch (_: UnsupportedOperationException) {
                                contentResolver.openOutputStream(targetUri, "w")
                            } catch (_: IllegalArgumentException) {
                                contentResolver.openOutputStream(targetUri, "w")
                            } ?: throw IOException("Failed to open SAF output stream: $targetUri")

                            outputStream.use { output ->
                                if (sourceFile != null) {
                                    val buffer = ByteArray(64 * 1024)
                                    FileInputStream(sourceFile).use { input ->
                                        while (true) {
                                            if (isWriteCancelled(cancelFlag)) {
                                                throw InterruptedIOException("SAF export cancelled")
                                            }
                                            val read = input.read(buffer)
                                            if (read < 0) break
                                            if (read > 0) {
                                                output.write(buffer, 0, read)
                                            }
                                        }
                                    }
                                } else {
                                    if (isWriteCancelled(cancelFlag)) {
                                        throw InterruptedIOException("SAF export cancelled")
                                    }
                                    output.write(bytes!!)
                                }
                                output.flush()
                            }

                            if (isWriteCancelled(cancelFlag)) {
                                throw InterruptedIOException("SAF export cancelled")
                            }

                            runOnUiThread {
                                if (isEngineAttached.get() && !isDestroyed) {
                                    result.success(targetUri.toString())
                                }
                            }
                        } catch (e: Exception) {
                            createdUri?.let { orphanUri ->
                                val wasInterrupted = Thread.interrupted()
                                try {
                                    DocumentsContract.deleteDocument(contentResolver, orphanUri)
                                } catch (_: Exception) {
                                } finally {
                                    if (wasInterrupted) {
                                        Thread.currentThread().interrupt()
                                    }
                                }
                            }
                            runOnUiThread {
                                if (isEngineAttached.get() && !isDestroyed) {
                                    val code = if (e is InterruptedIOException) {
                                        "SAF_EXPORT_CANCELLED"
                                    } else {
                                        "SAF_EXPORT_FAILED"
                                    }
                                    result.error(
                                        code,
                                        e.message ?: e.javaClass.simpleName,
                                        null,
                                    )
                                }
                            }
                        } finally {
                            if (requestId != null) {
                                removeWriteCancelFlag(requestId)
                            }
                        }
                    }
                } catch (e: RejectedExecutionException) {
                    if (requestId != null) {
                        removeWriteCancelFlag(requestId)
                    }
                    result.error(
                        "SAF_EXECUTOR_SHUTDOWN",
                        e.message ?: "Executor is shut down",
                        null,
                    )
                }
            }
        }
    }

    private fun isValidFileName(fileName: String?): Boolean {
        if (fileName.isNullOrEmpty() || fileName.length > MAX_FILE_NAME_LENGTH) {
            return false
        }
        if (fileName != fileName.trim()) {
            return false
        }
        if (fileName == "." || fileName == ".." || fileName.endsWith('.')) {
            return false
        }
        return fileName.none { ch ->
            ch.code < 0x20 ||
                (ch.code in 0x7F..0x9F) ||
                ch in INVALID_FILE_NAME_CHARS
        }
    }

    private fun isSymbolicLink(file: File): Boolean {
        return try {
            OsConstants.S_ISLNK(Os.lstat(file.path).st_mode)
        } catch (e: ErrnoException) {
            if (e.errno == OsConstants.ENOENT) {
                false
            } else {
                true
            }
        }
    }

    private fun resolveAllowedSourceFile(sourceFilePath: String): File {
        val rawSource = File(sourceFilePath)
        if (!rawSource.isAbsolute) {
            throw SecurityException("Source file path must be absolute")
        }
        if (isSymbolicLink(rawSource)) {
            throw SecurityException("Source file must not be a symbolic link")
        }
        val allowedRoot = File(filesDir, GENERATED_IMAGES_DIR).canonicalFile
        val canonicalSource = rawSource.canonicalFile
        val allowedPrefix = allowedRoot.path + File.separator
        if (!canonicalSource.path.startsWith(allowedPrefix)) {
            throw SecurityException("Source file is outside allowed directory")
        }
        var walk: File? = rawSource.parentFile
        while (walk != null &&
            walk.canonicalFile.path.startsWith(allowedPrefix)) {
            if (isSymbolicLink(walk)) {
                throw SecurityException("Source directory must not contain symbolic links")
            }
            walk = walk.parentFile
        }
        if (!canonicalSource.exists() || !canonicalSource.isFile || canonicalSource.length() <= 0L) {
            throw IOException("Source file is missing or empty: ${canonicalSource.name}")
        }
        return canonicalSource
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        isEngineAttached.set(false)
        cancelAndClearAllWrites()
        safExportChannel?.setMethodCallHandler(null)
        safExportChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        isEngineAttached.set(false)
        cancelAndClearAllWrites()
        ioExecutor.shutdownNow()
        deleteExecutor.shutdownNow()
        super.onDestroy()
    }
}
