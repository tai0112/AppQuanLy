package com.csdcorp.speech_to_text

import android.Manifest
import android.R.attr.data
import android.annotation.TargetApi
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.*
import android.speech.SpeechRecognizer.createOnDeviceSpeechRecognizer
import android.speech.SpeechRecognizer.createSpeechRecognizer
import android.util.Log
import androidx.annotation.NonNull
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import org.json.JSONArray
import org.json.JSONObject
import java.util.*
import java.util.concurrent.Executors


enum class SpeechToTextErrors {
    multipleRequests,
    unimplemented,
    noLanguageIntent,
    recognizerNotAvailable,
    missingOrInvalidArg,
    missingContext,
    unknown
}

enum class SpeechToTextCallbackMethods {
    textRecognition,
    notifyStatus,
    notifyError,
    soundLevelChange,
}

enum class SpeechToTextStatus {
    listening,
    notListening,
    unavailable,
    available,
    done,
    doneNoResult,
}

enum class ListenMode {
    deviceDefault,
    dictation,
    search,
    confirmation,
}

enum class ResultType {
    partial,
    intermediate,
    finalResult,
}

fun ResultType.intValue(): Int {
    return when (this) {
        ResultType.partial -> 0
        ResultType.intermediate -> 1
        ResultType.finalResult -> 2
    }
}

const val pluginChannelName = "plugin.csdcorp.com/speech_to_text"

@TargetApi(8)
/** SpeechToTextPlugin */
public class SpeechToTextPlugin :
        MethodCallHandler,
        PluginRegistry.RequestPermissionsResultListener, FlutterPlugin,
        ActivityAware {
    private var pluginContext: Context? = null
    private var channel: MethodChannel? = null
    private val minSdkForSpeechSupport = 21
    private val brokenStopSdk = 29
    private val minSdkForOnDeviceSpeechSupport = 31
    private val speechToTextPermissionCode = 28521
    private val missingConfidence: Double = -1.0
    private var speechThresholdRms = 9
    private val logTag = "SpeechToTextPlugin"
    private var recognizerStops = true
    private var currentActivity: Activity? = null
    private var activeResult: Result? = null
    private var initializedSuccessfully: Boolean = false
    private var permissionToRecordAudio: Boolean = false
    private var debugLogging: Boolean = false
    private var alwaysUseStop: Boolean = false
    private var intentLookup: Boolean = false
    private var noBluetoothOpt: Boolean = false // user-defined option
    private var bluetoothDisabled = true // final bluetooth state (combines user-defined option and permissions)
    // LinTin: lượt nghe mới nhất. Mọi thứ của một lượt nằm trong ListenSession, không dùng chung giữa các lượt.
    private var session: ListenSession? = null
    private var recognizerIntent: Intent? = null
    private var bluetoothAdapter: android.bluetooth.BluetoothAdapter? = null
    private var pairedDevices: Set<android.bluetooth.BluetoothDevice>? = null
    private var activeBluetooth: android.bluetooth.BluetoothDevice? = null
    private var bluetoothHeadset: BluetoothHeadset? = null
    private var previousRecognizerLang: String? = null
    private var previousPartialResults: Boolean = true
    private var previousListenMode: ListenMode = ListenMode.deviceDefault
    private var previousPauseFor: Int? = null
    private val handler: Handler = Handler(Looper.getMainLooper())
    private val defaultLanguageTag: String = Locale.getDefault().toLanguageTag()

    override fun onAttachedToEngine(@NonNull flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {

        onAttachedToEngine(flutterPluginBinding.getApplicationContext(), flutterPluginBinding.getBinaryMessenger());
    }

    private fun onAttachedToEngine(applicationContext: Context, messenger: BinaryMessenger) {
        this.pluginContext = applicationContext;
        channel = MethodChannel(messenger, pluginChannelName)
        channel?.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        session?.close()
        session = null
        this.pluginContext = null;
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onDetachedFromActivity() {
        currentActivity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        currentActivity = binding.activity
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        currentActivity = binding.activity
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        currentActivity = null
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull rawrResult: Result) {
        val result = ChannelResultWrapper(rawrResult)
        try {
            when (call.method) {
                "has_permission" -> hasPermission(result)
                "initialize" -> {
                    var dlog = call.argument<Boolean>("debugLogging")
                    if (null != dlog) {
                        debugLogging = dlog
                    }
                    var ausOpt = call.argument<Boolean>("alwaysUseStop")
                    if (null != ausOpt) {
                        alwaysUseStop = ausOpt == true
                    }
                    var iOpt = call.argument<Boolean>("intentLookup")
                    if (null != iOpt) {
                        intentLookup = iOpt == true
                    }
                    var noBtOpt = call.argument<Boolean>("noBluetooth")
                    if (null != noBtOpt) {
                        noBluetoothOpt = noBtOpt == true
                    }
                    initialize(result)
                }
                "listen" -> {
                    var localeId = call.argument<String>("localeId")
                    if (null == localeId) {
                        localeId = defaultLanguageTag
                    }
                    localeId = localeId.replace( '_', '-')
                    var partialResults = call.argument<Boolean>("partialResults")
                    if (null == partialResults) {
                        partialResults = true
                    }
                    var onDevice = call.argument<Boolean>("onDevice")
                    if ( null == onDevice ) {
                        onDevice = false
                    }
                    val listenModeIndex = call.argument<Int>("listenMode")
                    if ( null == listenModeIndex ) {
                        result.error(SpeechToTextErrors.missingOrInvalidArg.name,
                                "listenMode is required", null)
                        return
                    }
                    val pauseFor =
                        call.argument<Int?>("pauseFor")
                    startListening(result, localeId, partialResults, listenModeIndex, onDevice, pauseFor,
                        call.argument<String>("session"))
                }
                "stop" -> stopListening(result, call.argument<String>("session"))
                "cancel" -> cancelListening(result, call.argument<String>("session"))
                "locales" -> locales(result)
                else -> result.notImplemented()
            }
        } catch (exc: Exception) {
            Log.e(logTag, "Unexpected exception", exc)
            result.error(SpeechToTextErrors.unknown.name,
                    "Unexpected exception", exc.localizedMessage)
        }
    }

    private fun hasPermission(result: Result) {
        if (sdkVersionTooLow()) {
            result.success(false)
            return
        }
        debugLog("Start has_permission")
        val localContext = pluginContext
        if (localContext != null) {
            val hasPerm = ContextCompat.checkSelfPermission(localContext,
                    Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
            result.success(hasPerm)
        }
    }

    private fun initialize(result: Result) {
        if (sdkVersionTooLow()) {
            result.success(false)
            return
        }
        recognizerStops = Build.VERSION.SDK_INT != brokenStopSdk || alwaysUseStop
        debugLog("Start initialize")
        if (null != activeResult) {
            result.error(SpeechToTextErrors.multipleRequests.name,
                    "Only one initialize at a time", null)
            return
        }
        activeResult = result
        initializeIfPermitted(pluginContext)
    }

    private fun sdkVersionTooLow(): Boolean {
        if (Build.VERSION.SDK_INT < minSdkForSpeechSupport) {
            return true;
        }
        return false;
    }

    private fun isNotInitialized(): Boolean {
        return !initializedSuccessfully
    }

    private fun isListening(): Boolean {
        return session?.listening == true
    }

    private fun startListening(result: Result, languageTag: String, partialResults: Boolean,
                               listenModeIndex: Int, onDevice: Boolean, pauseFor: Int?, token: String?) {
        if (sdkVersionTooLow() || isNotInitialized() || isListening()) {
            result.success(false)
            return
        }
        var listenMode = enumValues<ListenMode>()[listenModeIndex]

        // LinTin: lượt trước đã dừng thu nhưng còn nợ kết quả cuối thì bỏ hẳn, rồi mở lượt mới với bộ nhận diện riêng.
        session?.close()
        val current = ListenSession(token, pauseFor)
        session = current
        createRecognizer(current, onDevice)
        debugLog("Start listening")

        optionallyStartBluetooth()
        setupRecognizerIntent(languageTag, partialResults, listenMode, onDevice, pauseFor )
        handler.post {
            run {
                if (!current.closed) current.recognizer?.startListening(recognizerIntent)
            }
        }
        current.notifyListening(isRecording = true)
        result.success(true)
        debugLog("Start listening done")
    }

    private fun optionallyStartBluetooth() {
        if ( bluetoothDisabled ) return
        val context = pluginContext
        val lbt = bluetoothAdapter
        val lpaired = pairedDevices
        val lhead = bluetoothHeadset
        if (null != lbt && null!= lhead && null != lpaired && lbt.isEnabled) {
            for (tryDevice in lpaired) {
                //This loop tries to start VoiceRecognition mode on every paired device until it finds one that works(which will be the currently in use bluetooth headset)
                if (lhead.startVoiceRecognition(tryDevice)) {
                    debugLog("Starting bluetooth voice recognition")
                    activeBluetooth = tryDevice;
                    break
                }
            }
        }
    }

    /** LinTin: lệnh có mã phiên chỉ tác động lên đúng lượt đó, tới muộn thì không đụng lượt sau. */
    private fun sessionFor(token: String?): ListenSession? =
        session?.takeIf { !it.closed && (token == null || token == it.token) }

    private fun stopListening(result: Result, token: String?) {
        val current = sessionFor(token)
        if (sdkVersionTooLow() || isNotInitialized() || current == null || !current.listening) {
            result.success(false)
            return
        }
        debugLog("Stop listening")
        handler.post {
            run {
                current.recognizer?.stopListening()
            }
        }
        if ( !recognizerStops ) {
            handler.postDelayed({ current.destroyRecognizer() }, 50)
        }
        current.notifyListening(isRecording = false)
        result.success(true)
        debugLog("Stop listening done")
    }

    private fun cancelListening(result: Result, token: String?) {
        val current = sessionFor(token)
        if (sdkVersionTooLow() || isNotInitialized() || current == null) {
            result.success(false)
            return
        }
        debugLog("Cancel listening")
        // LinTin: hủy được cả lượt đã dừng thu mà còn chờ kết quả. Lượt có mã phiên bị vô hiệu trước khi gọi tới bộ nhận diện;
        // lượt không có mã (bên gọi cũ) vẫn được báo trạng thái như bản gốc.
        if (current.token == null) current.notifyListening(isRecording = false)
        current.close()
        result.success(true)
        debugLog("Cancel listening done")
    }

    private fun locales(result: Result) {
        if (sdkVersionTooLow()) {
            result.success(false)
            return
        }
        var hasPermission = ContextCompat.checkSelfPermission(pluginContext!!,
            Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (Build.VERSION.SDK_INT >= 33 && hasPermission) {
            if ( SpeechRecognizer.isOnDeviceRecognitionAvailable(pluginContext!!)) {
                // after much experimentation this was the only working iteration of the
                // checkRecognitionSupport that works.
            var recognizer = createOnDeviceSpeechRecognizer(pluginContext!!)
            var recognizerIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
//            var recognizer = createSpeechRecognizer(pluginContext!!)
//            var recognizerIntent = Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS)
            recognizer?.checkRecognitionSupport(recognizerIntent, Executors.newSingleThreadExecutor(),
                object : RecognitionSupportCallback {
                    override fun onSupportResult(recognitionSupport: RecognitionSupport) {
                        var details = LanguageDetailsChecker( result, debugLogging )
                        details.createResponse(recognitionSupport.supportedOnDeviceLanguages )
                        recognizer?.destroy()
                    }
                    override fun onError(error: Int) {
                        debugLog("error from checkRecognitionSupport: " + error)
                        recognizer?.destroy()
                    }
                })
            }
        } else {
            var detailsIntent = RecognizerIntent.getVoiceDetailsIntent(pluginContext)
            if (null == detailsIntent) {
                detailsIntent = Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS)
                detailsIntent.setPackage("com.google.android.googlequicksearchbox")
            }
            pluginContext?.sendOrderedBroadcast(
                    detailsIntent, null, LanguageDetailsChecker(result, debugLogging),
                    null, Activity.RESULT_OK, null, null)
        }
    }

    private fun optionallyStopBluetooth() {
        if ( bluetoothDisabled ) return
        val lactive = activeBluetooth
        val lbt = bluetoothHeadset
        if (null != lactive && null != lbt ) {
            debugLog("Stopping bluetooth voice recognition")
            lbt.stopVoiceRecognition(lactive)
            activeBluetooth = null
        }
    }

    private fun initializeIfPermitted(context: Context?) {
        val localContext = context
        if (null == localContext) {
            completeInitialize()
            return
        }
        permissionToRecordAudio = ContextCompat.checkSelfPermission(localContext,
                Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        val permissionToEnableBluetooth = ContextCompat.checkSelfPermission(localContext,
                Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        bluetoothDisabled = !permissionToEnableBluetooth || noBluetoothOpt
        debugLog("Checked permission")
        if (!permissionToRecordAudio) {
            val localActivity = currentActivity
            if (null != localActivity) {
                debugLog("Requesting permission")
                var requiredPermissions = arrayOf(Manifest.permission.RECORD_AUDIO)
                if ( !noBluetoothOpt ) {
                    requiredPermissions = requiredPermissions.plus(Manifest.permission.BLUETOOTH_CONNECT)
                }
                ActivityCompat.requestPermissions(localActivity, requiredPermissions, speechToTextPermissionCode)
            } else {
                debugLog("no permission, no activity, completing")
                completeInitialize()
            }
        } else {
            debugLog("has permission, completing")
            completeInitialize()
        }
        debugLog("leaving initializeIfPermitted")
    }

    private fun completeInitialize() {

        debugLog("completeInitialize")
        if (permissionToRecordAudio) {
            debugLog("Testing recognition availability")
            val localContext = pluginContext
            if (localContext != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    if (!SpeechRecognizer.isRecognitionAvailable(localContext) && !SpeechRecognizer.isOnDeviceRecognitionAvailable(
                            localContext
                        )
                    ) {
                        Log.e(logTag, "Speech recognition not available on this device")
                        activeResult?.error(
                            SpeechToTextErrors.recognizerNotAvailable.name,
                            "Speech recognition not available on this device", ""
                        )
                        activeResult = null
                        return
                    }
                } else {
                    if (!SpeechRecognizer.isRecognitionAvailable(localContext)) {
                        Log.e(logTag, "Speech recognition not available on this device")
                        activeResult?.error(
                            SpeechToTextErrors.recognizerNotAvailable.name,
                            "Speech recognition not available on this device", ""
                        )
                        activeResult = null
                        return
                    }
                }
                setupBluetooth()
            } else {
                debugLog("null context during initialization")
                activeResult?.success(false)
                activeResult?.error(
                        SpeechToTextErrors.missingContext.name,
                        "context unexpectedly null, initialization failed", "")
                activeResult = null
                return
            }
        }

        initializedSuccessfully = permissionToRecordAudio
        debugLog("sending result")
        activeResult?.success(permissionToRecordAudio)
        debugLog("leaving complete")
        activeResult = null
    }

    private fun setupBluetooth() {
        if ( bluetoothDisabled ) return
        bluetoothAdapter = BluetoothAdapter.getDefaultAdapter()
        pairedDevices = bluetoothAdapter?.getBondedDevices()

        val mProfileListener: BluetoothProfile.ServiceListener = object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                if (profile == BluetoothProfile.HEADSET) {
                    bluetoothHeadset = proxy as BluetoothHeadset
                    debugLog("Found a headset: " + bluetoothHeadset.toString())
                }
            }

            override fun onServiceDisconnected(profile: Int) {
                if (profile == BluetoothProfile.HEADSET) {
                    debugLog("Clearing headset: ")
                    bluetoothHeadset = null
                }
            }
        }
        bluetoothAdapter?.getProfileProxy(pluginContext, mProfileListener, BluetoothProfile.HEADSET)
    }

    private fun Context.findComponentName(): ComponentName? {
        val list: List<ResolveInfo> = packageManager.queryIntentServices(Intent(RecognitionService.SERVICE_INTERFACE), 0)
        debugLog("RecognitionService, found: ${list.size}")
        list.forEach() { it.serviceInfo?.let { it1 -> debugLog("RecognitionService: packageName: ${it1.packageName}, name: ${it1.name}") } }
        return list.firstOrNull()?.serviceInfo?.let { ComponentName(it.packageName, it.name) }
    }

    private fun createRecognizer(current: ListenSession, onDevice: Boolean) {
        handler.post {
            run {
                if (current.closed) return@post
                debugLog("Creating recognizer")
                if (intentLookup) {
                    current.recognizer = createSpeechRecognizer(
                        pluginContext,
                        pluginContext?.findComponentName()
                    )
                } else {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && onDevice
                            && SpeechRecognizer.isOnDeviceRecognitionAvailable(pluginContext!!)) {
                        current.recognizer = createOnDeviceSpeechRecognizer(pluginContext!!)
                    }
                    if ( null == current.recognizer) {
                        current.recognizer = createSpeechRecognizer(pluginContext)
                    }
                }
                current.recognizer?.setRecognitionListener(current)
            }
        }
    }

    private fun setupRecognizerIntent(languageTag: String, partialResults: Boolean, listenMode: ListenMode, onDevice: Boolean, pauseFor: Int? ) {
        debugLog("setupRecognizerIntent")
        if (previousRecognizerLang == null ||
                previousRecognizerLang != languageTag ||
                partialResults != previousPartialResults || previousListenMode != listenMode ||
                previousPauseFor != pauseFor ) {
            previousRecognizerLang = languageTag;
            previousPartialResults = partialResults
            previousListenMode = listenMode
            previousPauseFor = pauseFor
            handler.post {
                run {
                    recognizerIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        debugLog("In RecognizerIntent apply")
                        if (listenMode == ListenMode.search) {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_WEB_SEARCH)
                        }
                        else {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        }
                        debugLog("put model")
                        val localContext = pluginContext
                        if (null != localContext) {
                            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE,
                                    localContext.applicationInfo.packageName)
                        }
                        debugLog("put package")
                        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, partialResults)
                        debugLog("put partial")
                        if (languageTag != Locale.getDefault().toLanguageTag()) {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE, languageTag);
                            debugLog("put languageTag")
                        }
                        if ( onDevice ) {
                            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, onDevice );
                        }
                        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS,10)

                        pauseFor?.also {
                            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, it)
                        }
                    }
                }
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        when (requestCode) {
            speechToTextPermissionCode -> {
                permissionToRecordAudio = grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED
                bluetoothDisabled = (grantResults.isEmpty() || grantResults.size == 1 ||
                        grantResults[1] != PackageManager.PERMISSION_GRANTED) ||
                        noBluetoothOpt
                completeInitialize()
                return true
            }
        }
        return false
    }

    private fun debugLog( msg: String ) {
        if ( debugLogging ) {
            Log.d( logTag, msg )
        }
    }

    /**
     * LinTin: một lượt nghe. Bản gốc dùng một bộ nhận diện, một listener (chính plugin) và một bộ trạng thái cho mọi lượt, nên kết quả,
     * lỗi, hẹn giờ và lệnh hủy trễ của lượt trước rơi vào lượt sau. Ở đây mỗi lượt có bộ nhận diện, listener, hẹn giờ và mã phiên riêng:
     * sự kiện mang mã của chính lượt đã tạo ra listener, không đọc biến "lượt hiện hành".
     * Chỉ chạy trên luồng chính (SpeechRecognizer gọi listener ở đó).
     */
    private inner class ListenSession(val token: String?, private val pauseFor: Int?) : RecognitionListener {
        var recognizer: SpeechRecognizer? = null
        var listening = false
            private set
        /** Đã hủy hoặc bị lượt khác thay: không gửi gì nữa, không mở micro nữa. */
        var closed = false
            private set
        private var resultSent = false
        private var finalSent = false
        private var minRms: Float = 1000.0F
        private var maxRms: Float = -100.0F
        private var endTimer: Runnable? = null
        private val startTime = System.currentTimeMillis()

        /** Vô hiệu lượt này TRƯỚC, rồi mới hủy và nhả bộ nhận diện của chính nó. */
        fun close() {
            if (closed) return
            closed = true
            listening = false
            cancelEndTimer()
            recognizer?.cancel()
            destroyRecognizer()
            optionallyStopBluetooth()
        }

        fun destroyRecognizer() {
            debugLog("Recognizer destroy")
            recognizer?.destroy()
            recognizer = null
        }

        private fun send(method: SpeechToTextCallbackMethods, data: Any) {
            if (closed) return
            channel?.invokeMethod(method.name, if (token == null) data else mapOf("session" to token, "data" to data))
        }

        private fun cancelEndTimer() {
            endTimer?.let { handler.removeCallbacks(it) }
            endTimer = null
        }

        fun notifyListening(isRecording: Boolean) {
            if ( closed || listening == isRecording ) return
            listening = isRecording
            val status = when (isRecording) {
                true -> SpeechToTextStatus.listening.name
                false -> SpeechToTextStatus.notListening.name
            }
            debugLog("Notify status:" + status)
            send(SpeechToTextCallbackMethods.notifyStatus, status)
            if ( !isRecording ) {
                cancelEndTimer()
                val doneStatus = when( resultSent) {
                    false -> SpeechToTextStatus.doneNoResult.name
                    else -> SpeechToTextStatus.done.name
                }
                debugLog("Notify status:" + doneStatus )
                optionallyStopBluetooth();
                send(SpeechToTextCallbackMethods.notifyStatus, doneStatus)
            }
        }

        private fun updateResults(speechBundle: Bundle?, isFinal: Boolean) {
            if (closed) return
            if (finalSent) {
                debugLog("Discarding result after final")
                return
            }
            val userSaid = speechBundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            if (null != userSaid && userSaid.isNotEmpty()) {
                val speechResult = JSONObject()
                val finalResult = speechBundle.getBoolean("final_result", false)
                val resultType = if (isFinal) {
                    ResultType.finalResult
                } else if (finalResult) {
                    ResultType.intermediate
                } else {
                    ResultType.partial
                }
                speechResult.put("resultType", resultType.intValue())
                val confidence = speechBundle.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                val alternates = JSONArray()
                for (resultIndex in 0..userSaid.size - 1) {
                    val speechWords = JSONObject()
                    speechWords.put("recognizedWords", userSaid[resultIndex])
                    if (null != confidence && confidence.size >= userSaid.size) {
                        speechWords.put("confidence", confidence[resultIndex])
                    } else {
                        speechWords.put("confidence", missingConfidence)
                    }
                    alternates.put(speechWords)
                }
                speechResult.put("alternates", alternates)
                val jsonResult = speechResult.toString()
                debugLog("Calling results callback")
                resultSent = true
                finalSent = isFinal
                send(SpeechToTextCallbackMethods.textRecognition, jsonResult)
            } else {
                debugLog("Results null or empty")
            }
        }

        override fun onPartialResults(results: Bundle?) = updateResults(results, false)
        override fun onResults(results: Bundle?) = updateResults(results, true)
        override fun onBeginningOfSpeech() = cancelEndTimer()

        override fun onEndOfSpeech() {
            // LinTin: đã dừng rồi thì không hẹn giờ báo dừng nữa.
            if (closed || !listening) return
            cancelEndTimer()
            val end = Runnable {
                endTimer = null
                notifyListening(isRecording = false)
            }
            endTimer = end
            handler.postDelayed(end, (pauseFor ?: 1000).toLong())
        }

        override fun onError(errorCode: Int) {
            if (closed) return
            val delta = System.currentTimeMillis() - startTime
            var errorReturn = errorCode
            if ( SpeechRecognizer.ERROR_NO_MATCH == errorCode && maxRms < speechThresholdRms ) {
                errorReturn = SpeechRecognizer.ERROR_SPEECH_TIMEOUT
            }
            debugLog( "Error $errorCode after start at $delta $minRms / $maxRms")
            val errorMsg = when (errorReturn) {
                SpeechRecognizer.ERROR_AUDIO -> "error_audio_error"
                SpeechRecognizer.ERROR_CLIENT -> "error_client"
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "error_permission"
                SpeechRecognizer.ERROR_NETWORK -> "error_network"
                SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "error_network_timeout"
                SpeechRecognizer.ERROR_NO_MATCH -> "error_no_match"
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "error_busy"
                SpeechRecognizer.ERROR_SERVER -> "error_server"
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "error_speech_timeout"
                SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "error_language_not_supported"
                SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "error_language_unavailable"
                SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "error_server_disconnected"
                SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "error_too_many_requests"
                else -> "error_unknown ($errorCode)"
            }

            sendError(errorMsg)
            notifyListening(false)
        }

        private fun sendError(errorMsg: String) {
            val speechError = JSONObject()
            speechError.put("errorMsg", errorMsg)
            speechError.put("permanent", true)
            handler.post {
                run {
                    send(SpeechToTextCallbackMethods.notifyError, speechError.toString())
                }
            }
        }

        override fun onRmsChanged(rmsdB: Float) {
            if ( rmsdB < minRms ) {
                minRms = rmsdB
            }
            if ( rmsdB > maxRms ) {
                maxRms = rmsdB
            }
            debugLog("rmsDB $minRms / $maxRms")
            handler.post {
                run {
                    send(SpeechToTextCallbackMethods.soundLevelChange, rmsdB)
                }
            }
        }

        override fun onReadyForSpeech(p0: Bundle?) {}
        override fun onBufferReceived(p0: ByteArray?) {}
        override fun onEvent(p0: Int, p1: Bundle?) {}
    }
}

// See https://stackoverflow.com/questions/10538791/how-to-set-the-language-in-speech-recognition-on-android/10548680#10548680
class LanguageDetailsChecker(flutterResult: Result, logging: Boolean ) : BroadcastReceiver() {
    private val logTag = "SpeechToTextPlugin"
    private val result: Result = flutterResult
    private val debugLogging: Boolean = logging
    private var supportedLanguages: List<String>? = null

    private var languagePreference: String? = null

    override fun onReceive(context: Context, intent: Intent) {
        debugLog( "Received extra language broadcast" )
        val results = getResultExtras(true)
        if (results.containsKey(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE)) {
            languagePreference = results.getString(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE)
        }
        if (results.containsKey(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES)) {
            debugLog( "Extra supported languages" )
            supportedLanguages = results.getStringArrayList(
                    RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES)
            createResponse(supportedLanguages)
        }
        else {
            debugLog(  "No extra supported languages" )
            createResponse( ArrayList<String>())
        }
    }

    public fun createResponse(supportedLanguages: List<String>?) {
        val currentLocale = Locale.getDefault()
        val localeNames = ArrayList<String>()
        localeNames.add(buildIdNameForLocale(currentLocale))
        if (null != supportedLanguages) {
            for (lang in supportedLanguages) {
                if (currentLocale.toLanguageTag() == lang) {
                    continue
                }
                val locale = Locale.forLanguageTag(lang)
                localeNames.add(buildIdNameForLocale(locale))
            }
        }
        result.success(localeNames)

    }

    private fun buildIdNameForLocale(locale: Locale): String {
        val name = locale.displayName.replace(':', ' ')
        return "${locale.language}_${locale.country}:$name"
    }

    private fun debugLog( msg: String ) {
        if ( debugLogging ) {
            Log.d( logTag, msg )
        }
    }
}

private class ChannelResultWrapper(result: Result) : Result {
    // Caller handler
    val handler: Handler = Handler(Looper.getMainLooper())
    val result: Result = result

    // make sure to respond in the caller thread
    override fun success(results: Any?) {

        handler.post {
            run {
                result.success(results);
            }
        }
    }

    override fun error(errorCode: String, errorMessage: String?, data: Any?) {
        handler.post {
            run {
                result.error(errorCode, errorMessage, data);
            }
        }
    }

    override fun notImplemented() {
        handler.post {
            run {
                result.notImplemented();
            }
        }
    }
}