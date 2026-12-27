package app.usetalq.talq_flutter

import android.app.Activity
import android.content.Context
import app.usetalq.chat.Talq
import app.usetalq.chat.core.TalqError
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Lets the Dart side open and steer the chat, which is all in `TalqChat`. */
class TalqFlutterPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private lateinit var app: Context
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private val scope = MainScope()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        app = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "app.usetalq/talq").also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        Talq.attach(binding.activity)
    }

    override fun onDetachedFromActivity() { activity = null }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    /** An engine without a screen, as for push messages, never calls configure and so never takes these over. */
    private fun listen() {
        Talq.onUnreadChange = { channel?.invokeMethod("unread", it) }
        Talq.onBrandColorChange = { channel?.invokeMethod("brandColor", it) }
        Talq.onClose = { channel?.invokeMethod("closed", null) }
        Talq.onError = { channel?.invokeMethod("error", mapOf("code" to it.code.name, "message" to it.message)) }
    }

    /** Asks the app for a token its server signed. */
    private suspend fun identityToken(): String? = suspendCancellableCoroutine { next ->
        fun fail() { if (next.isActive) next.resumeWithException(TalqError(TalqError.Code.NETWORK)) }
        val channel = channel ?: return@suspendCancellableCoroutine fail()
        channel.invokeMethod("identityToken", null, object : MethodChannel.Result {
            override fun success(result: Any?) { if (next.isActive) next.resume(result as? String) }
            override fun error(code: String, message: String?, details: Any?) = fail()
            override fun notImplemented() = fail()
        })
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        fun text(key: String) = call.argument<String>(key)?.ifEmpty { null }
        when (call.method) {
            "configure" -> {
                val apiKey = text("apiKey") ?: return result.error("INVALID_API_KEY", "The API key is missing.", null)
                Talq.showsBanners = call.argument<Boolean>("banners") ?: true
                Talq.configure(
                    activity ?: app, apiKey, text("server") ?: Talq.DEFAULT_SERVER, text("earlierDeviceId"),
                    if (call.argument<Boolean>("asksForIdentity") == true) ({ identityToken() }) else null,
                )
                listen()
                result.success(Talq.unreadCount)
            }
            "identify" -> {
                Talq.identify(text("email"), text("firstName"), text("lastName"), call.argument<Map<String, String>>("metadata"), text("pushToken"))
                result.success(null)
            }
            "open" -> {
                Talq.appearance = when (text("appearance")) {
                    "light" -> Talq.Appearance.LIGHT
                    "dark" -> Talq.Appearance.DARK
                    else -> Talq.Appearance.SYSTEM
                }
                Talq.open(activity ?: app, text("roomId")) { result.success(it) }
            }
            "screen" -> {
                text("name")?.let(Talq::screen)
                result.success(null)
            }
            "close" -> {
                Talq.close()
                result.success(null)
            }
            "refresh" -> scope.launch {
                Talq.refresh()
                result.success(null)
            }
            "reset" -> {
                Talq.reset()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
