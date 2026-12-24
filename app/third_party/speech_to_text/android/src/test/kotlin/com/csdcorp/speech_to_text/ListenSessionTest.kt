// LinTin: chạy mã Kotlin THẬT của plugin trên JVM (Robolectric): sự kiện trễ của lượt A không đụng tới lượt B (VO-03, VO-05).
// Dùng: ./gradlew :speech_to_text:testDebugUnitTest (trong app/android). Không thay được phép thử trên Galaxy A11.
package com.csdcorp.speech_to_text

import android.Manifest
import android.app.Application
import android.os.Bundle
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.SpeechRecognizer
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.shadows.ShadowLog
import java.nio.ByteBuffer
import java.util.concurrent.TimeUnit

/** Bộ nhận diện giả: nhớ listener đã gắn và lệnh đã nhận; đã hủy rồi vẫn phát được sự kiện trễ. */
@Implements(SpeechRecognizer::class)
class FakeRecognizer {
    @RealObject lateinit var real: SpeechRecognizer
    var listener: RecognitionListener? = null
    val log = mutableListOf<String>()

    @Implementation fun setRecognitionListener(l: RecognitionListener?) { listener = l; all.add(this) }
    @Implementation fun startListening(i: Intent?) { log.add("start") }
    @Implementation fun stopListening() { log.add("stop") }
    @Implementation fun cancel() { log.add("cancel") }
    @Implementation fun destroy() { log.add("destroy") }

    companion object {
        val all = mutableListOf<FakeRecognizer>()
        @JvmStatic @Implementation fun isRecognitionAvailable(c: android.content.Context) = true
        @JvmStatic @Implementation fun isOnDeviceRecognitionAvailable(c: android.content.Context) = false
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29, 34], shadows = [FakeRecognizer::class])
class ListenSessionTest {
    private val sent = mutableListOf<Pair<String?, String>>() // mã phiên, "loại nội dung"
    private lateinit var plugin: SpeechToTextPlugin

    private val messenger = object : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            message!!.rewind()
            val c = StandardMethodCodec.INSTANCE.decodeMethodCall(message)
            if (c.method == "soundLevelChange") return
            val a = c.arguments
            if (a is Map<*, *>) sent.add(a["session"] as String to "${c.method} ${a["data"]}") else sent.add(null to "${c.method} $a")
        }
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
    }

    private fun idle(ms: Long = 0) = shadowOf(Looper.getMainLooper()).idleFor(ms, TimeUnit.MILLISECONDS)

    private fun call(method: String, vararg args: Pair<String, Any?>): () -> Any? {
        var got: Any? = null
        plugin.onMethodCall(MethodCall(method, mapOf(*args)), object : MethodChannel.Result {
            override fun success(r: Any?) { got = r }
            override fun error(code: String, m: String?, d: Any?) { got = "error $code" }
            override fun notImplemented() { got = "notImplemented" }
        })
        return { got }
    }

    private fun listen(token: String?) = call("listen", "localeId" to "vi_VN", "partialResults" to true, "onDevice" to false,
        "listenMode" to 1, "pauseFor" to 5000, *(if (token == null) arrayOf() else arrayOf("session" to token)))

    private fun words(s: String) = Bundle().apply { putStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION, arrayListOf(s)) }
    private fun of(token: String?) = sent.filter { it.first == token }.map { it.second }
    private fun r(i: Int) = FakeRecognizer.all[i]

    @Before fun setUp() {
        FakeRecognizer.all.clear()
        ShadowLog.clear()
        val app = RuntimeEnvironment.getApplication() as Application
        shadowOf(app).grantPermissions(Manifest.permission.RECORD_AUDIO)
        plugin = SpeechToTextPlugin()
        val attach = SpeechToTextPlugin::class.java.getDeclaredMethod("onAttachedToEngine", android.content.Context::class.java, BinaryMessenger::class.java)
        attach.isAccessible = true
        attach.invoke(plugin, app, messenger)
        val ok = call("initialize", "noBluetooth" to true)
        idle()
        assertEquals(true, ok())
    }

    @Test fun `A dung khong tra ban cuoi, B chi tra ban cuoi`() {
        listen("A"); idle(); call("stop", "session" to "A"); idle(10)
        val b = listen("B"); idle(100)
        assertEquals(true, b())
        assertEquals(2, FakeRecognizer.all.size)
        assertFalse("hẹn giờ hủy của A không được hủy bộ nhận diện của B", r(1).log.contains("destroy"))
        r(1).listener!!.onResults(words("ăn sáng 35 nghìn")); idle()
        assertEquals(1, of("B").count { it.contains("ăn sáng 35 nghìn") && it.contains("\"resultType\":2") })
    }

    @Test fun `moi su kien tre cua A khi B dang nghe deu bi bo`() {
        listen("A"); idle(); r(0).listener!!.onEndOfSpeech(); call("cancel", "session" to "A"); idle()
        listen("B"); idle()
        val n = sent.size
        val a = r(0).listener!!
        a.onPartialResults(words("câu của A")); a.onResults(words("câu của A")); a.onError(SpeechRecognizer.ERROR_NETWORK); a.onEndOfSpeech(); a.onRmsChanged(5f)
        idle(10_000)
        assertEquals(n, sent.size)
        assertEquals(listOf("start"), r(1).log)
        r(1).listener!!.onError(SpeechRecognizer.ERROR_NETWORK); idle()
        assertTrue(of("B").any { it.contains("error_network") })
    }

    @Test fun `huy A khi dang mo roi mo B ngay, lenh tre cua A khong dung B`() {
        val a = listen("A"); val x = call("cancel", "session" to "A"); val b = listen("B"); idle(100)
        assertEquals(listOf(true, true, true), listOf(a(), x(), b()))
        assertEquals("A chưa từng chạm micro", 1, FakeRecognizer.all.size)
        val late = call("cancel", "session" to "A"); val stop = call("stop", "session" to "A"); idle(100)
        assertEquals(listOf<Any?>(false, false), listOf(late(), stop()))
        assertEquals(listOf("start"), r(0).log)
    }

    @Test fun `dung A van nhan ban cuoi cua A, chi mot lan`() {
        listen("A"); idle(); call("stop", "session" to "A"); val again = call("stop", "session" to "A"); idle()
        r(0).listener!!.onResults(words("cà phê")); r(0).listener!!.onResults(words("cà phê")); idle()
        assertEquals(1, of("A").count { it.startsWith("textRecognition") })
        assertEquals(false, again())
        assertEquals(1, r(0).log.count { it == "stop" })
    }

    @Test fun `huy sau khi da dung thi nha bo nhan dien va bo ket qua`() {
        listen("A"); idle(); call("stop", "session" to "A"); idle(); call("cancel", "session" to "A"); idle()
        assertTrue(r(0).log.containsAll(listOf("cancel", "destroy")) || r(0).log.contains("destroy"))
        r(0).listener!!.onResults(words("cà phê")); idle()
        assertEquals(0, of("A").count { it.startsWith("textRecognition") })
    }

    @Test fun `may tu ngung thu thi bao dung mot lan sau khoang lang`() {
        listen("A"); idle(); r(0).listener!!.onEndOfSpeech(); idle(4_900)
        assertFalse(of("A").contains("notifyStatus notListening"))
        idle(200)
        assertEquals(listOf("notifyStatus listening", "notifyStatus notListening", "notifyStatus doneNoResult"), of("A"))
    }

    @Test fun `ben goi cu khong dua ma phien thi nhan chuoi nhu ban goc`() {
        listen(null); idle(); r(0).listener!!.onPartialResults(words("xin chào")); call("cancel"); idle()
        assertTrue(of(null).first() == "notifyStatus listening" && of(null).last() == "notifyStatus done")
    }

    @Test fun `log khong co loi noi`() {
        listen("A"); idle(); r(0).listener!!.onPartialResults(words("DAUHIEU")); r(0).listener!!.onResults(words("DAUHIEU")); idle()
        assertFalse(ShadowLog.getLogs().any { "${it.msg} ${it.throwable}".contains("DAUHIEU") })
    }
}
