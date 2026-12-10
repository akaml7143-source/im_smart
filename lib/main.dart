import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ImSmartApp());
}

class ImSmartApp extends StatelessWidget {
  const ImSmartApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'أنا شاطر',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0284C7)),
        useMaterial3: true,
      ),
      home: const ScienceHomePage(),
    );
  }
}

class ScienceHomePage extends StatefulWidget {
  const ScienceHomePage({super.key});

  @override
  State<ScienceHomePage> createState() => _ScienceHomePageState();
}

class _ScienceHomePageState extends State<ScienceHomePage> {
  static const Color _pageBackground = Color(0xFFE0F2FE);

  final FlutterTts _tts = FlutterTts();
  late final WebViewController _webController;

  bool _controllerReady = false;
  bool _pageReady = false;
  int? _activeSpeechId;

  @override
  void initState() {
    super.initState();
    _webController = WebViewController();
    unawaited(_initializeWebView());
    unawaited(_initializeTts());
  }

  Future<void> _initializeTts() async {
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setVolume(1.0);
    } catch (_) {
      // The device's speech engine is checked again when the learner taps
      // the lesson's "read to me" control.
    }
  }

  Future<void> _initializeWebView() async {
    await _webController.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _webController.setBackgroundColor(_pageBackground);
    await _webController.addJavaScriptChannel(
      'NativeTTS',
      onMessageReceived: (JavaScriptMessage message) {
        unawaited(_handleSpeechMessage(message.message));
      },
    );
    await _webController.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) setState(() => _pageReady = false);
        },
        onPageFinished: _onPageFinished,
      ),
    );

    if (!mounted) return;
    setState(() => _controllerReady = true);
    await _webController.loadFlutterAsset('assets/index.html');
  }

  Future<void> _onPageFinished(String url) async {
    try {
      // Android WebView does not consistently expose the browser speech
      // synthesis API. This small adapter routes the original HTML speech
      // calls to Android's installed Arabic text-to-speech engine.
      await _webController.runJavaScript(_speechSynthesisShim);
    } catch (_) {
      // The HTML lessons remain available even if native speech is missing.
    }
    if (mounted) setState(() => _pageReady = true);
  }

  Future<void> _handleSpeechMessage(String rawMessage) async {
    try {
      final data = jsonDecode(rawMessage) as Map<String, dynamic>;
      final action = data['action'] as String?;
      final requestId = (data['id'] as num?)?.toInt();

      if (action == 'stop') {
        if (requestId != null) _activeSpeechId = requestId;
        try {
          await _tts.stop();
        } catch (_) {}
        return;
      }

      if (action != 'speak' || requestId == null) return;

      final text = (data['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) return;

      _activeSpeechId = requestId;
      await _tts.stop();
      if (!mounted || requestId != _activeSpeechId) return;

      final language = (data['lang'] as String?) ?? 'ar-SA';
      final requestedRate = (data['rate'] as num?)?.toDouble() ?? 0.92;
      final requestedPitch = (data['pitch'] as num?)?.toDouble() ?? 1.05;

      await _tts.setLanguage(language);
      // FlutterTts uses a 0-1 rate scale; the original web app requests 0.92.
      await _tts.setSpeechRate((requestedRate * 0.5).clamp(0.1, 1.0).toDouble());
      await _tts.setPitch(requestedPitch.clamp(0.5, 2.0).toDouble());
      await _tts.setVolume(1.0);

      if (requestId != _activeSpeechId) return;
      final result = await _tts.speak(text);
      if (requestId != _activeSpeechId) return;
      await _sendSpeechResult(requestId, result == 1);
    } catch (_) {
      final requestId = _activeSpeechId;
      if (requestId != null) {
        await _sendSpeechResult(requestId, false);
      }
    }
  }

  Future<void> _sendSpeechResult(int requestId, bool succeeded) async {
    try {
      await _webController.runJavaScript(
        'window.__nativeSpeechEnd($requestId, $succeeded);',
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_tts.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _pageBackground,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_controllerReady)
            SafeArea(child: WebViewWidget(controller: _webController)),
          if (!_pageReady)
            ColoredBox(
              color: _pageBackground,
              child: const Center(
                child: CircularProgressIndicator(
                  color: Color(0xFF0284C7),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const String _speechSynthesisShim = r'''
(function () {
  if ("speechSynthesis" in window) return;

  var sequence = 0;
  var activeId = null;
  var activeUtterance = null;

  function NativeSpeechUtterance(text) {
    this.text = String(text == null ? "" : text);
    this.lang = "ar-SA";
    this.rate = 1;
    this.pitch = 1;
    this.volume = 1;
    this.voice = null;
    this.onstart = null;
    this.onend = null;
    this.onerror = null;
  }

  var synthesis = {
    getVoices: function () {
      return [{
        name: "Arabic device voice",
        lang: "ar-SA",
        default: true,
        localService: true,
        voiceURI: "native-arabic"
      }];
    },
    cancel: function () {
      var id = ++sequence;
      activeId = null;
      activeUtterance = null;
      try {
        NativeTTS.postMessage(JSON.stringify({ action: "stop", id: id }));
      } catch (_) {}
    },
    speak: function (utterance) {
      var id = ++sequence;
      activeId = id;
      activeUtterance = utterance;
      try {
        NativeTTS.postMessage(JSON.stringify({
          action: "speak",
          id: id,
          text: utterance.text,
          lang: utterance.lang || "ar-SA",
          rate: utterance.rate || 0.92,
          pitch: utterance.pitch || 1.05
        }));
      } catch (_) {
        if (typeof utterance.onerror === "function") {
          utterance.onerror({ type: "error" });
        }
      }
    },
    pause: function () {},
    resume: function () {}
  };

  Object.defineProperty(synthesis, "speaking", {
    get: function () { return activeId !== null; }
  });
  Object.defineProperty(synthesis, "pending", {
    get: function () { return false; }
  });
  Object.defineProperty(synthesis, "paused", {
    get: function () { return false; }
  });

  Object.defineProperty(window, "SpeechSynthesisUtterance", {
    configurable: true,
    writable: true,
    value: NativeSpeechUtterance
  });
  Object.defineProperty(window, "speechSynthesis", {
    configurable: true,
    writable: true,
    value: synthesis
  });

  window.__nativeSpeechEnd = function (id, succeeded) {
    if (id !== activeId) return;
    var utterance = activeUtterance;
    activeId = null;
    activeUtterance = null;
    if (!utterance) return;
    var callback = succeeded ? utterance.onend : utterance.onerror;
    if (typeof callback === "function") {
      try {
        callback.call(utterance, {
          type: succeeded ? "end" : "error"
        });
      } catch (_) {}
    }
  };
})();
''';
