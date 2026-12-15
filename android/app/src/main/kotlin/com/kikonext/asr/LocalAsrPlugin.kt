package com.kikonext.asr

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.function.Consumer

class LocalAsrPlugin(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val IMPORT_MODEL = 0x4b42
        private const val METHODS = "com.kikonext.app/local_asr"
        private const val EVENTS = "com.kikonext.app/local_asr_events"
    }

    private data class PendingImport(val modelId: String?, val kind: String?, val result: MethodChannel.Result)

    private val asr = AsrEnvironment.get(activity)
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
                "getRuntimeInfo" -> result.success(asr.runtimeInfo())
                "getModelStatus" -> result.success(asr.models.status())
                "startModelDownload" -> result.success(asr.models.start(args))
                "cancelModelDownload" -> {
                    asr.models.cancel()
                    result.success(true)
                }
                "importModelFile", "importCustomModelFile" -> pickModel(args, result)
                "importCustomVadModel" -> pickDocument(PendingImport(null, null, result))
                "resetVadModel" -> runCommand(result) { asr.models.resetVadModel().also { asr.invalidateVad() } }
                "selectModel" -> runCommand(result) {
                    synchronized(asr.runtimeLock) {
                        asr.models.selectModel(modelId(args, required = true)).also { asr.publishRuntime() }
                    }
                }
                "createCustomModel" -> runCommand(result) {
                    asr.models.createCustomModel(args["displayName"] as? String, args["format"] as? String,
                        args["customPrompt"] as? String).toMap()
                }
                "deleteModel", "deleteCustomModel" -> {
                    val custom = call.method == "deleteCustomModel"
                    val id = modelId(args, required = custom)
                    if (asr.usesModel(id)) asr.engine.cancelActiveRequest()
                    runCommand(result) {
                        synchronized(asr.runtimeLock) {
                            if (asr.usesModel(id)) asr.unloadRuntime()
                            val status = if (custom) asr.models.deleteCustomModel(id) else asr.models.deleteModel(id)
                            asr.publishRuntime()
                            status
                        }
                    }
                }
                "getSettings" -> result.success(asr.settings.get().toMap())
                "updateSettings" -> {
                    val settings = asr.models.updateSettings(args)
                    asr.refreshIdleTimers()
                    asr.jobs.refreshNotification()
                    asr.publishRuntime()
                    result.success(settings.toMap())
                }
                "runHardwareSelfTest" -> runCommand(result) {
                    synchronized(asr.runtimeLock) {
                        val settings = asr.settings.get()
                        val modelId = asr.models.activeModel(settings.activeModelId()).id()
                        asr.backend(settings).selfTest(settings) {} + ("modelId" to modelId)
                    }
                }
                "enqueueTranscription" -> result.success(asr.jobs.enqueue(args))
                "pauseJob" -> result.success(asr.jobs.pause(jobId(args)))
                "resumeJob" -> result.success(asr.jobs.resume(jobId(args)))
                "endPreview" -> result.success(asr.jobs.endPreview(jobId(args)))
                "cancelJob" -> result.success(asr.jobs.cancel(jobId(args)))
                "pauseAllJobs" -> result.success(asr.jobs.pauseAll())
                "resumeAllJobs" -> result.success(asr.jobs.resumeAll())
                "cancelPendingJobs" -> result.success(asr.jobs.cancelPending())
                "getJobs" -> result.success(asr.jobs.get())
                "clearFinishedJobs" -> result.success(asr.jobs.clearFinished())
                "unloadRuntime" -> {
                    asr.engine.cancelActiveRequest()
                    runCommand(result) {
                        asr.unloadRuntime()
                        true
                    }
                }
                "getLogs" -> result.success(asr.log.snapshot((args["limit"] as? Number)?.toInt() ?: 200))
                "clearLogs" -> {
                    asr.log.clear()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (failure: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", failure.message, null)
        } catch (failure: IllegalStateException) {
            result.error("BUSY", failure.message, null)
        }
    }

    private fun jobId(args: Map<*, *>): String =
        (args["jobId"] as? String)?.takeIf { it.isNotBlank() } ?: throw IllegalArgumentException("Missing jobId")

    private fun runCommand(result: MethodChannel.Result, command: () -> Any?) {
        asr.commands.execute {
            try {
                val value = command()
                asr.main.post { result.success(value) }
            } catch (failure: Exception) {
                val code = when (failure) {
                    is IllegalStateException -> "BUSY"
                    is IllegalArgumentException -> "INVALID_ARGUMENT"
                    else -> "ASR_ERROR"
                }
                asr.main.post { result.error(code, failure.message ?: "Local ASR command failed", null) }
            }
        }
    }

    private fun modelId(args: Map<*, *>, required: Boolean = false): String? {
        val value = args["modelId"]
        if (value == null && !required) return null
        return (value as? String)?.takeIf { it.isNotBlank() } ?: throw IllegalArgumentException("Missing or invalid modelId")
    }

    private fun pickModel(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val kind = args["kind"] as? String ?: throw IllegalArgumentException("Missing model file kind")
            val target = asr.models.importTarget(modelId(args), kind)
            pickDocument(PendingImport(target, kind, result))
        } catch (invalid: IllegalArgumentException) {
            result.error("INVALID_FILE", invalid.message, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun pickDocument(pending: PendingImport) {
        val result = pending.result
        if (pendingImport != null) {
            result.error("INVALID_FILE", "A file picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingImport = pending
        try {
            activity.startActivityForResult(intent, IMPORT_MODEL)
        } catch (_: RuntimeException) {
            pendingImport = null
            result.error("INVALID_FILE", "Android could not open the document picker", null)
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != IMPORT_MODEL) return false
        val pending = pendingImport ?: return true
        pendingImport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK) {
            pending.result.error("CANCELLED", "Model import was cancelled", null)
        } else if (uri == null) {
            pending.result.error("INVALID_FILE", "The document picker returned no file", null)
        } else {
            asr.imports.execute {
                try {
                    val status = if (pending.kind == null) asr.models.importCustomVadModel(uri).also { asr.invalidateVad() }
                    else asr.models.importModelFile(pending.modelId, pending.kind, uri, asr::validateNano)
                    asr.main.post { pending.result.success(status) }
                } catch (failure: AsrModelManager.ImportError) {
                    asr.main.post { pending.result.error(failure.code, failure.message, null) }
                } catch (_: IOException) {
                    invalidDocument(pending)
                } catch (_: RuntimeException) {
                    invalidDocument(pending)
                }
            }
        }
        return true
    }

    private fun invalidDocument(pending: PendingImport) {
        asr.main.post { pending.result.error("INVALID_FILE", "The selected file could not be imported", null) }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        val listener = Consumer<Map<String, Any>> { sink.success(it) }
        subscription = listener
        asr.setListener(listener)
    }

    override fun onCancel(arguments: Any?) {
        subscription?.let(asr::clearListener)
        subscription = null
    }

    fun dispose() {
        onCancel(null)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        pendingImport?.result?.error("CANCELLED", "Model import was cancelled", null)
        pendingImport = null
    }
}
