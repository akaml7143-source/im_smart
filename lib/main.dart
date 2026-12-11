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
  String? _arabicTtsLanguage;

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
      await _tts.setSpeechRate(0.46);
      await _tts.setPitch(1.0);
      // Detect an Arabic voice once at startup; it is rechecked on demand
      // when the learner presses "read to me".
      await _resolveArabicLanguage();
    } catch (_) {}
  }

  bool _isAvailableLanguageResult(dynamic value) {
    // Android TextToSpeech uses 0, 1 and 2 for available locales;
    // negative values indicate missing data or unsupported languages.
    if (value == true) return true;
    if (value is num) return value >= 0;
    return false;
  }

  bool _isSuccessfulLanguageResult(dynamic value) {
    if (value == null || value == true) return true;
    if (value is bool) return value;
    if (value is num) return value >= 0;
    final text = value.toString().toLowerCase();
    return text == 'success' || text == 'true';
  }

  String? _localeFromValue(dynamic value) {
    if (value is Map) {
      value = value['locale'] ?? value['language'] ?? value['name'];
    }
    final locale = value?.toString().trim().replaceAll('_', '-');
    if (locale == null || !locale.toLowerCase().startsWith('ar')) {
      return null;
    }
    return locale;
  }

  Future<List<Map<String, dynamic>>> _readArabicVoices() async {
    try {
      final dynamic result = await _tts.getVoices;
      if (result is Iterable) {
        final voices = <Map<String, dynamic>>[];
        for (final item in result) {
          if (item is Map) {
            final voice = Map<String, dynamic>.from(item);
            if (_localeFromValue(voice) != null) voices.add(voice);
          }
        }
        // Prefer voices that do not require a network connection.
        voices.sort((a, b) {
          final aNetwork = a['network_required'] == true ? 1 : 0;
          final bNetwork = b['network_required'] == true ? 1 : 0;
          return aNetwork.compareTo(bNetwork);
        });
        return voices;
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  Future<List<String>> _readArabicLanguages() async {
    try {
      final dynamic result = await _tts.getLanguages;
      if (result is Iterable) {
        final languages = <String>[];
        for (final item in result) {
          final locale = _localeFromValue(item);
          if (locale != null && !languages.contains(locale)) {
            languages.add(locale);
          }
        }
        return languages;
      }
    } catch (_) {}
    return <String>[];
  }

  Future<String?> _tryArabicOnCurrentEngine() async {
    final voices = await _readArabicVoices();
    final languages = await _readArabicLanguages();
    final candidates = <String>[];

    void addCandidate(String? value) {
      if (value != null &&
          value.toLowerCase().startsWith('ar') &&
          !candidates.any((item) => item.toLowerCase() == value.toLowerCase())) {
        candidates.add(value);
      }
    }

    // Prefer a complete Arabic voice exposed by the installed engine.
    for (final voice in voices) {
      addCandidate(_localeFromValue(voice));
    }
    for (final language in languages) {
      addCandidate(language);
    }

    // Some engines report only a language family and not country variants.
    for (final preferred in const ['ar-IQ', 'ar-SA', 'ar-EG', 'ar']) {
      addCandidate(preferred);
    }

    for (final locale in candidates) {
      try {
        // Do not report speech as ready when the locale is only supported
        // by the engine but its language data has not been installed.
        try {
          final installed = await _tts.isLanguageInstalled(locale);
          if (installed == false) continue;
        } catch (_) {
          // Older engines may not expose the installed-language query.
        }

        final availability = await _tts.isLanguageAvailable(locale);
        if (availability != null &&
            !_isAvailableLanguageResult(availability)) {
          continue;
        }

        final setResult = await _tts.setLanguage(locale);
        if (!_isSuccessfulLanguageResult(setResult)) continue;

        final matchingVoices = voices.where((voice) {
          final voiceLocale = _localeFromValue(voice);
          return voiceLocale != null &&
              voiceLocale.toLowerCase() == locale.toLowerCase();
        }).toList();

        if (matchingVoices.isNotEmpty) {
          final voice = matchingVoices.first;
          final name = voice['name']?.toString();
          final voiceLocale = _localeFromValue(voice);
          if (name != null && name.isNotEmpty && voiceLocale != null) {
            try {
              await _tts.setVoice({'name': name, 'locale': voiceLocale});
            } catch (_) {
              // setLanguage already selected a supported Arabic voice.
            }
          }
        }

        return locale;
      } catch (_) {
        // Continue to the next Arabic locale exposed by this TTS engine.
      }
    }
    return null;
  }

  Future<String?> _resolveArabicLanguage({bool refresh = false}) async {
    if (!refresh && _arabicTtsLanguage != null) {
      return _arabicTtsLanguage;
    }
    _arabicTtsLanguage = null;

    // Check the device's default engine first, then other installed engines.
    // Some Android devices have an engine installed but do not expose Arabic
    // voices until another installed TTS engine is selected.
    final engines = <String>[];
    String? defaultEngine;

    try {
      final dynamic value = await _tts.getDefaultEngine;
      if (value != null && value.toString().trim().isNotEmpty) {
        defaultEngine = value.toString().trim();
        engines.add(defaultEngine);
      }
    } catch (_) {}

    try {
      final dynamic values = await _tts.getEngines;
      if (values is Iterable) {
        for (final item in values) {
          final name = item is Map
              ? (item['name'] ?? item['packageName'] ?? item['engine'])
                    ?.toString()
              : item?.toString();
          if (name != null &&
              name.trim().isNotEmpty &&
              !engines.contains(name.trim())) {
            engines.add(name.trim());
          }
        }
      }
    } catch (_) {}

    // Always try the currently configured engine even if Android does not
    // return a list of installed engines.
    if (engines.isEmpty) engines.add('');

    for (var index = 0; index < engines.length; index++) {
      final engine = engines[index];
      if (engine.isNotEmpty && engine != defaultEngine) {
        try {
          await _tts.setEngine(engine);
          // Allow the Android TTS service to reconnect after engine changes.
          await Future<void>.delayed(const Duration(milliseconds: 250));
        } catch (_) {
          continue;
        }
      }

      final language = await _tryArabicOnCurrentEngine();
      if (language != null) {
        _arabicTtsLanguage = language;
        return language;
      }
    }

    return null;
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
    int? requestId;
    try {
      final data = jsonDecode(rawMessage) as Map<String, dynamic>;
      final action = data['action'] as String?;
      requestId = (data['id'] as num?)?.toInt();

      if (action == 'stop') {
        if (requestId != null) _activeSpeechId = requestId;
        try {
          await _tts.stop();
        } catch (_) {}
        return;
      }

      if (action != 'speak' || requestId == null) return;

      final text = (data['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) {
        await _sendSpeechResult(requestId, false);
        return;
      }

      _activeSpeechId = requestId;
      await _tts.stop();
      if (!mounted || requestId != _activeSpeechId) return;

      var language = await _resolveArabicLanguage();
      if (language == null) {
        await _sendSpeechResult(
          requestId,
          false,
          errorMessage:
              'لم أجد صوتاً عربياً في محرك جهازك. افتح إعدادات تحويل النص إلى كلام وثبّت بيانات الصوت العربي، ثم أعد المحاولة.',
        );
        return;
      }

      final requestedRate = (data['rate'] as num?)?.toDouble() ?? 0.92;
      final requestedPitch = (data['pitch'] as num?)?.toDouble() ?? 1.05;

      var languageResult = await _tts.setLanguage(language);
      if (!_isSuccessfulLanguageResult(languageResult)) {
        language = (await _resolveArabicLanguage(refresh: true)) ?? '';
        if (language.isEmpty) {
          await _sendSpeechResult(
            requestId,
            false,
            errorMessage: 'تعذر تفعيل الصوت العربي على هذا الجهاز.',
          );
          return;
        }
        languageResult = await _tts.setLanguage(language);
        if (!_isSuccessfulLanguageResult(languageResult)) {
          await _sendSpeechResult(
            requestId,
            false,
            errorMessage: 'محرك الصوت لم يقبل اللغة العربية. تحقق من بيانات الصوت.',
          );
          return;
        }
      }

      await _tts.setSpeechRate(
        (requestedRate * 0.5).clamp(0.1, 1.0).toDouble(),
      );
      await _tts.setPitch(requestedPitch.clamp(0.5, 2.0).toDouble());
      await _tts.setVolume(1.0);
      await _tts.setQueueMode(0);

      if (requestId != _activeSpeechId) return;
      final result = await _tts.speak(text, focus: true);
      if (requestId != _activeSpeechId) return;

      await _sendSpeechResult(
        requestId,
        result == 1,
        errorMessage: result == 1
            ? null
            : 'محرك الصوت لم يتمكن من تشغيل القراءة. تحقق من مستوى الصوت ومحرك تحويل النص إلى كلام.',
      );
    } catch (error) {
      final failedId = requestId ?? _activeSpeechId;
      if (failedId != null && failedId == _activeSpeechId) {
        await _sendSpeechResult(
          failedId,
          false,
          errorMessage: 'حدث خطأ في تشغيل الصوت. أعد المحاولة بعد التحقق من إعدادات الصوت.',
        );
      }
    }
  }

  Future<void> _sendSpeechResult(
    int requestId,
    bool succeeded, {
    String? errorMessage,
  }) async {
    try {
      final encodedError = errorMessage == null
          ? 'null'
          : jsonEncode(errorMessage);
      await _webController.runJavaScript(
        'window.__nativeSpeechEnd($requestId, $succeeded, $encodedError);',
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
  if (window.__nativeSpeechShimInstalled === true) return;

  var sequence = 0;
  var activeId = null;
  var activeUtterance = null;

  function NativeSpeechUtterance(text) {
    this.text = String(text == null ? "" : text);
    this.lang = "ar-IQ";
    this.rate = 0.92;
    this.pitch = 1.05;
    this.volume = 1;
    this.voice = null;
    this.onstart = null;
    this.onend = null;
    this.onerror = null;
  }

  function finishWithError(utterance) {
    if (utterance && typeof utterance.onerror === "function") {
      try {
        utterance.onerror.call(utterance, { type: "error" });
      } catch (_) {}
    }
  }

  var synthesis = {
    getVoices: function () {
      return [{
        name: "Arabic device voice",
        lang: "ar-IQ",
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
        if (window.NativeTTS) {
          NativeTTS.postMessage(JSON.stringify({ action: "stop", id: id }));
        }
      } catch (_) {}
    },
    speak: function (utterance) {
      var id = ++sequence;
      activeId = id;
      activeUtterance = utterance;
      try {
        if (!window.NativeTTS) throw new Error("NativeTTS bridge unavailable");
        NativeTTS.postMessage(JSON.stringify({
          action: "speak",
          id: id,
          text: utterance.text,
          lang: utterance.lang || "ar-IQ",
          rate: utterance.rate || 0.92,
          pitch: utterance.pitch || 1.05
        }));
      } catch (_) {
        activeId = null;
        activeUtterance = null;
        finishWithError(utterance);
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

  var installed = false;

  try {
    Object.defineProperty(window, "SpeechSynthesisUtterance", {
      configurable: true,
      writable: true,
      value: NativeSpeechUtterance
    });
    Object.defineProperty(window, "speechSynthesis", {
      configurable: true,
      enumerable: true,
      writable: true,
      value: synthesis
    });
    installed = window.speechSynthesis === synthesis;
  } catch (_) {}

  // Some WebView versions expose speechSynthesis as a protected native object.
  // In that case, replace its methods directly so requests still reach Flutter.
  if (!installed) {
    try {
      var existing = window.speechSynthesis;
      if (existing) {
        existing.speak = synthesis.speak;
        existing.cancel = synthesis.cancel;
        existing.getVoices = synthesis.getVoices;
        existing.pause = synthesis.pause;
        existing.resume = synthesis.resume;
        window.SpeechSynthesisUtterance = NativeSpeechUtterance;
        installed = existing.speak === synthesis.speak &&
          existing.cancel === synthesis.cancel;
      }
    } catch (_) {}
  }

  window.__nativeSpeechEnd = function (id, succeeded, message) {
    if (id !== activeId) return;
    var utterance = activeUtterance;
    activeId = null;
    activeUtterance = null;
    if (!utterance) return;
    var callback = succeeded ? utterance.onend : utterance.onerror;
    if (typeof callback === "function") {
      try {
        callback.call(utterance, {
          type: succeeded ? "end" : "error",
          message: message || ""
        });
      } catch (_) {}
    }
  };

  window.__nativeSpeechShimInstalled = installed;
  if (!installed && typeof showToast === "function") {
    showToast("تعذر تفعيل محرك القراءة الصوتية داخل التطبيق.");
  }
})();
''';
