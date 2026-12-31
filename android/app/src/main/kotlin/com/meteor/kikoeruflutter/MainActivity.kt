package com.meteor.kikoeruflutter

import android.content.Intent
import android.view.WindowManager
import com.kikonext.asr.LocalAsrPlugin
import com.kikonext.translate.LocalTranslatePlugin
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.URI

class MainActivity : AudioServiceActivity() {
    private var secureStoragePlugin: SecureStoragePlugin? = null
    private var lyricChannel: MethodChannel? = null
    private var floatingLyricPlugin: FloatingLyricPlugin? = null
    private var audioHapticsBridge: AudioHapticsBridge? = null
    private var subtitleDirectoryPicker: SubtitleDirectoryPicker? = null
    private var localAsrPlugin: LocalAsrPlugin? = null
    private var localTranslatePlugin: LocalTranslatePlugin? = null
    private var smartSleepPlugin: SmartSleepPlugin? = null
    private val screenAwakeChannelName = "com.meteor.kikoeruflutter/screen_awake"
    private val systemProxyChannelName = "com.meteor.kikoeruflutter/system_proxy"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // 注册悬浮字幕插件
        floatingLyricPlugin = FloatingLyricPlugin.getInstance(this)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FloatingLyricPlugin.CHANNEL
        )
        floatingLyricPlugin?.attachChannel(channel)
        lyricChannel = channel
        secureStoragePlugin = SecureStoragePlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        audioHapticsBridge = AudioHapticsBridge(
            context = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger
        )
        subtitleDirectoryPicker = SubtitleDirectoryPicker(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger
        )
        localAsrPlugin = LocalAsrPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        localTranslatePlugin = LocalTranslatePlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        smartSleepPlugin = SmartSleepPlugin(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            systemProxyChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSystemProxy" -> result.success(getSystemProxy())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            screenAwakeChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun getSystemProxy(): String? {
        val proxySelector = ProxySelector.getDefault() ?: return null
        val urls = listOf(
            URI("https://api.asmr-200.com/"),
            URI("http://api.asmr-200.com/")
        )

        for (url in urls) {
            try {
                val proxy = proxySelector.select(url).firstOrNull {
                    it.type() == Proxy.Type.HTTP
                } ?: continue
                val address = proxy.address() as? InetSocketAddress ?: continue
                return "${address.hostString}:${address.port}"
            } catch (_: Exception) {
                // Try the next URL, then fall back to the legacy JVM properties.
            }
        }

        val host = System.getProperty("http.proxyHost")
        val port = System.getProperty("http.proxyPort")
        return if (!host.isNullOrBlank() && !port.isNullOrBlank()) {
            "$host:$port"
        } else {
            null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (localAsrPlugin?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        if (localTranslatePlugin?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        if (subtitleDirectoryPicker?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        disposePlugins()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        disposePlugins()
        super.onDestroy()
    }

    private fun disposePlugins() {
        // Keep the overlay alive independently of the engine.
        lyricChannel?.let { floatingLyricPlugin?.detachChannel(it) }
        lyricChannel = null
        floatingLyricPlugin = null
        secureStoragePlugin?.dispose()
        secureStoragePlugin = null
        audioHapticsBridge?.dispose()
        audioHapticsBridge = null
        subtitleDirectoryPicker?.dispose()
        subtitleDirectoryPicker = null
        localAsrPlugin?.dispose()
        localAsrPlugin = null
        localTranslatePlugin?.dispose()
        localTranslatePlugin = null
        smartSleepPlugin?.dispose()
        smartSleepPlugin = null
    }
}
