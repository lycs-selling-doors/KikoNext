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

    private data class PendingImport(val file: AsrModelManager.ModelFile, val result: MethodChannel.Result)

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
                "getRuntimeInfo" -> result.success(asr.engine.runtimeInfo())
                "getModelStatus" -> result.success(asr.models.status())
                "startModelDownload" -> result.success(asr.models.start(args))
                "cancelModelDownload" -> {
                    asr.models.cancel()
                    result.success(true)
                }
                "importModelFile" -> pickModel(args, result)
                "deleteModel" -> {
                    asr.engine.cancelActiveRequest()
                    runCommand(result) { asr.engine.deleteModel() }
                }
                "getSettings" -> result.success(asr.settings.get().toMap())
                "updateSettings" -> {
                    val settings = asr.settings.update(args)
                    asr.commands.execute { asr.engine.refreshIdleTimer() }
                    result.success(settings.toMap())
                }
                "runHardwareSelfTest" -> runCommand(result) { asr.engine.runHardwareSelfTest() }
                "enqueueTranscription" -> result.success(asr.jobs.enqueue(args))
                "pauseJob" -> result.success(asr.jobs.pause(jobId(args)))
                "resumeJob" -> result.success(asr.jobs.resume(jobId(args)))
                "cancelJob" -> result.success(asr.jobs.cancel(jobId(args)))
                "getJobs" -> result.success(asr.jobs.get())
                "clearFinishedJobs" -> result.success(asr.jobs.clearFinished())
                "unloadRuntime" -> {
                    asr.engine.cancelActiveRequest()
                    runCommand(result) {
                        asr.engine.unloadRuntime()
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
                val code = if (failure is IllegalStateException) "BUSY" else "ASR_ERROR"
                asr.main.post { result.error(code, failure.message ?: "Local ASR command failed", null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun pickModel(args: Map<*, *>, result: MethodChannel.Result) {
        val file = try {
            AsrModelManager.kind(args["kind"] as? String)
        } catch (invalid: IllegalArgumentException) {
            result.error("INVALID_FILE", invalid.message, null)
            return
        }
        if (pendingImport != null) {
            result.error("INVALID_FILE", "A file picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingImport = PendingImport(file, result)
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
                    val status = asr.models.importFile(pending.file, uri)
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
