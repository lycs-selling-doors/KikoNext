package com.kikonext.translate

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.function.Consumer

class LocalTranslatePlugin(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val IMPORT_PLAMO_MODEL = 0x4b43
        private const val METHODS = "com.kikonext.app/local_translate"
        private const val EVENTS = "com.kikonext.app/local_translate_events"
    }

    private data class PendingImport(val modelId: String?, val result: MethodChannel.Result)

    private val env = PlamoEnvironment.get(activity)
    private val methods = MethodChannel(messenger, METHODS)
    private val events = EventChannel(messenger, EVENTS)
    private var subscription: Consumer<Map<String, Any>>? = null
    private var pendingImport: PendingImport? = null

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
            when (call.method) {
                "getStatus" -> result.success(env.status())
                "selectModel" -> runCommand(result) {
                    val id = (args["modelId"] as? String)?.takeIf { it.isNotBlank() }
                        ?: throw IllegalArgumentException("Missing modelId")
                    env.selectModel(id)
                }
                "startModelDownload" -> runCommand(result) {
                    val id = (args["modelId"] as? String)?.takeIf { it.isNotBlank() }
                    val mirrorMode = (args["mirrorMode"] as? String)?.takeIf { it.isNotBlank() }
                    val customBaseUrl = args["customBaseUrl"] as? String
                    env.startModelDownload(id, mirrorMode, customBaseUrl)
                }
                "cancelModelDownload" -> {
                    result.success(env.cancelModelDownload())
                }
                "updateSettings" -> runCommand(result) { env.updateSettings(args) }
                "importModel" -> {
                    val modelId = (args["modelId"] as? String)?.takeIf { it.isNotBlank() }
                    if (modelId != null) env.models.requireSpec(modelId)
                    pickGguf(PendingImport(modelId, result))
                }
                "deleteModel" -> {
                    val id = (args["modelId"] as? String)?.takeIf { it.isNotBlank() }
                        ?: throw IllegalArgumentException("Missing modelId")
                    runCommand(result) { env.deleteModel(id) }
                }
                "translate" -> runCommand(result) {
                    val text = args["text"] as? String ?: ""
                    val prev = args["prevContext"] as? String
                    val useGlossary = args["useGlossary"] as? Boolean
                    env.translate(text, prev, useGlossary)
                }
                "cancelActiveTranslation" -> {
                    env.cancelActiveTranslation()
                    result.success(true)
                }
                "matchGlossary" -> {
                    val text = args["text"] as? String ?: ""
                    result.success(env.matchGlossary(text))
                }
                "getGlossaryTerms" -> {
                    val query = args["query"] as? String
                    val limit = (args["limit"] as? Number)?.toInt() ?: 600
                    result.success(env.searchGlossary(query, limit))
                }
                "runSelfTest" -> runCommand(result) { env.selfTest() }
                "unloadRuntime" -> {
                    env.cancelActiveTranslation()
                    runCommand(result) {
                        env.unloadRuntime()
                        true
                    }
                }
                "getLogs" -> {
                    val limit = (args["limit"] as? Number)?.toInt() ?: 200
                    result.success(env.log.snapshot(limit))
                }
                "clearLogs" -> {
                    env.log.clear()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (invalid: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", invalid.message, null)
        } catch (busy: IllegalStateException) {
            result.error("BUSY", busy.message, null)
        }
    }

    private fun runCommand(result: MethodChannel.Result, command: () -> Any?) {
        env.commands.execute {
            try {
                val value = command()
                env.main.post { result.success(value) }
            } catch (failure: Exception) {
                val code = when (failure) {
                    is IllegalStateException -> "BUSY"
                    is IllegalArgumentException -> "INVALID_ARGUMENT"
                    is java.util.concurrent.CancellationException -> "CANCELLED"
                    else -> "TRANSLATE_ERROR"
                }
                env.main.post {
                    result.error(code, failure.message ?: "Local translation command failed", null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun pickGguf(pending: PendingImport) {
        if (pendingImport != null) {
            pending.result.error("BUSY", "文件选择器已打开", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingImport = pending
        try {
            activity.startActivityForResult(intent, IMPORT_PLAMO_MODEL)
        } catch (_: RuntimeException) {
            pendingImport = null
            pending.result.error("INVALID_FILE", "无法打开 Android 文件选择器", null)
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != IMPORT_PLAMO_MODEL) return false
        val pending = pendingImport ?: return true
        pendingImport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK) {
            pending.result.error("CANCELLED", "已取消导入", null)
        } else if (uri == null) {
            pending.result.error("INVALID_FILE", "未选择有效文件", null)
        } else {
            env.imports.execute {
                try {
                    env.unloadRuntime()
                    env.models.importModel(pending.modelId, uri)
                    val fullStatus = env.status()
                    env.main.post { pending.result.success(fullStatus) }
                } catch (failure: PlamoModelManager.ImportError) {
                    env.main.post { pending.result.error(failure.code, failure.message, null) }
                } catch (_: IOException) {
                    env.main.post { pending.result.error("INVALID_FILE", "无法读取所选 GGUF 文件", null) }
                } catch (_: RuntimeException) {
                    env.main.post { pending.result.error("INVALID_FILE", "导入 GGUF 文件失败", null) }
                }
            }
        }
        return true
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        val listener = Consumer<Map<String, Any>> { sink.success(it) }
        subscription = listener
        env.setListener(listener)
    }

    override fun onCancel(arguments: Any?) {
        subscription?.let(env::clearListener)
        subscription = null
    }

    fun dispose() {
        onCancel(null)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        pendingImport?.result?.error("CANCELLED", "已取消导入", null)
        pendingImport = null
    }
}
