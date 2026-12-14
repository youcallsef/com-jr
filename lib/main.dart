// ============================================================================
// متصفح عربي مبني على Flutter + flutter_inappwebview
// كل الكود في ملف واحد: lib/main.dart
// ============================================================================

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// ثوابت
// ---------------------------------------------------------------------------

const String kAppTitle = 'متصفحي';
const String kGoogleSearchUrl = 'https://www.google.com/search?q=';
const String kGeminiBaseUrl = 'https://generativelanguage.googleapis.com';
const String kDefaultGeminiModel = 'gemini-3.5-flash-lite';
const int kMaxSummaryChars = 12000;
const int kMaxSavedHtmlChars = 2000000;

// ---------------------------------------------------------------------------
// تحويل ما يكتبه المستخدم في شريط العنوان إلى رابط أو بحث
// ---------------------------------------------------------------------------

class PageInput {
  const PageInput._();

  static const Set<String> allowedSchemes = <String>{
    'http',
    'https',
    'file',
    'about',
    'data',
  };

  static String searchUrl(String query) =>
      '$kGoogleSearchUrl${Uri.encodeQueryComponent(query)}';

  /// هل النص شكله دومين زي example.com أو localhost:8080؟
  static bool looksLikeHost(String text) {
    final String value = text.trim();
    if (value.isEmpty) return false;
    if (value.contains(' ')) return false;
    final String hostPart = value.split('/').first.split('?').first;
    if (hostPart.isEmpty) return false;
    final String host =
        hostPart.contains(':') ? hostPart.split(':').first : hostPart;
    if (host.isEmpty) return false;
    if (host.toLowerCase() == 'localhost') return true;
    final int dot = host.lastIndexOf('.');
    if (dot <= 0 || dot == host.length - 1) return false;
    final String tld = host.substring(dot + 1);
    if (tld.isEmpty || tld.length > 24) return false;
    if (RegExp(r'^[0-9]+$').hasMatch(tld)) return true;
    return RegExp(r'^[a-zA-Z]{2,24}$').hasMatch(tld);
  }

  /// النتيجة النهائية: رابط كامل أو رابط بحث جوجل. النص الفاضي يرجّع ''.
  static String toUrl(String raw) {
    final String value = raw.trim();
    if (value.isEmpty) return '';
    final String lower = value.toLowerCase();
    for (final String scheme in allowedSchemes) {
      if (lower.startsWith('$scheme:')) {
        return value;
      }
    }
    if (looksLikeHost(value)) {
      return 'https://$value';
    }
    return searchUrl(value);
  }

  /// النص اللي يتحط في شريط العنوان للعرض.
  static String displayText(String? url) {
    if (url == null || url.isEmpty) return '';
    try {
      final Uri uri = Uri.parse(url);
      if (uri.scheme == 'https' || uri.scheme == 'http') {
        final String host = uri.host.replaceFirst('www.', '');
        final String path = uri.path == '/' ? '' : uri.path;
        final String query = uri.hasQuery ? '?${uri.query}' : '';
        return '$host$path$query';
      }
    } catch (_) {
      // نص مش رابط صالح، نعرضه زي ما هو.
    }
    return url;
  }
}

// ---------------------------------------------------------------------------
// مانع الإعلانات والمتتبعات
// ---------------------------------------------------------------------------

class AdBlocker {
  AdBlocker(this.hosts);

  final Set<String> hosts;

  static const List<String> defaultHosts = <String>[
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'googletagservices.com',
    'googletagmanager.com',
    'google-analytics.com',
    'adservice.google.com',
    '2mdn.net',
    'adnxs.com',
    'adsrvr.org',
    'amazon-adsystem.com',
    'applovin.com',
    'appnexus.com',
    'bidswitch.net',
    'casalemedia.com',
    'criteo.com',
    'criteo.net',
    'connect.facebook.net',
    'facebook.net',
    'moatads.com',
    'openx.net',
    'outbrain.com',
    'pubmatic.com',
    'quantserve.com',
    'rubiconproject.com',
    'scorecardresearch.com',
    'sharethrough.com',
    'smartadserver.com',
    'taboola.com',
    'teads.tv',
    'tribalfusion.com',
    'zedo.com',
    'mgid.com',
    'revcontent.com',
    'zergnet.com',
    'popads.net',
    'popcash.net',
    'propellerads.com',
    'adsterra.com',
    'hilltopads.net',
    'exoclick.com',
    'juicyads.com',
    'trafficjunky.com',
    'onclickads.net',
    'clickadu.com',
    'hotjar.com',
    'fullstory.com',
    'mouseflow.com',
    'clarity.ms',
    'mixpanel.com',
    'segment.io',
    'amplitude.com',
    'branch.io',
    'adjust.com',
    'appsflyer.com',
    'newrelic.com',
    'bugsnag.com',
    'sentry-cdn.com',
    'taboola.com',
    'adroll.com',
    'bluekai.com',
    'demdex.net',
    'krxd.net',
    'mathtag.com',
    'ml314.com',
    'nexac.com',
    'rlcdn.com',
    'tapad.com',
    'tradedoubler.com',
    'turn.com',
    'yieldmo.com',
    '3lift.com',
    '33across.com',
    'adsafeprotected.com',
    'advertising.com',
    'contextweb.com',
    'conversantmedia.com',
    'dotomi.com',
    'emxdgt.com',
    'gumgum.com',
    'indexww.com',
    'innovid.com',
    'lijit.com',
    'loopme.me',
    'media.net',
    'nativeads.com',
    'onetag-sys.com',
    'smaato.net',
    'sonobi.com',
    'spotxchange.com',
    'teads.tv',
    'tremorhub.com',
    'undertone.com',
    'vidible.tv',
    'yieldlab.net',
  ];

  factory AdBlocker.standard() => AdBlocker(defaultHosts.toSet());

  factory AdBlocker.disabled() => AdBlocker(const <String>{});

  bool get isEmpty => hosts.isEmpty;

  bool isBlockedHost(String host) {
    final String value = host.toLowerCase();
    if (value.isEmpty) return false;
    if (hosts.contains(value)) return true;
    int index = value.indexOf('.');
    while (index >= 0 && index < value.length - 1) {
      if (hosts.contains(value.substring(index + 1))) return true;
      index = value.indexOf('.', index + 1);
    }
    return false;
  }

  /// الصفحة نفسها (main frame) ما بتتحجبش أبداً، عشان ما نكسرش التصفح.
  bool shouldBlock(Uri uri, {bool isMainFrame = false}) {
    if (isEmpty || isMainFrame) return false;
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    return isBlockedHost(uri.host);
  }
}

// ---------------------------------------------------------------------------
// السكربتات (userscripts)
// ---------------------------------------------------------------------------

class Userscript {
  Userscript({
    required this.id,
    required this.name,
    required this.matches,
    required this.source,
    this.enabled = true,
  });

  final String id;
  String name;
  List<String> matches;
  String source;
  bool enabled;

  static Userscript fromJson(Map<String, dynamic> json) => Userscript(
        id: (json['id'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        matches: ((json['matches'] ?? <dynamic>[]) as List<dynamic>)
            .map((dynamic e) => e.toString())
            .toList(),
        source: (json['source'] ?? '') as String,
        enabled: (json['enabled'] ?? true) as bool,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'matches': matches,
        'source': source,
        'enabled': enabled,
      };

  /// تحويل نمط @match إلى نص regex. نفس الدالة بتتستخدم في Dart وفي JS.
  static String jsPatternSource(String pattern) {
    final String value = pattern.trim();
    if (value.isEmpty) return '';
    if (value == '<all_urls>' || value == '*') return '.*';
    if (value.length > 2 && value.startsWith('/') && value.endsWith('/')) {
      return value.substring(1, value.length - 1);
    }
    final StringBuffer buffer = StringBuffer();
    int index = 0;
    while (index < value.length) {
      final String char = value[index];
      if (char == '*' && value.startsWith('*.', index)) {
        // *.example.com بيغطي example.com نفسها كمان، زي معيار match patterns.
        buffer.write(r'(?:[^/]*\.)?');
        index += 2;
        continue;
      }
      if (char == '*') {
        buffer.write('.*');
        index += 1;
        continue;
      }
      buffer.write(RegExp.escape(char));
      index += 1;
    }
    return buffer.toString();
  }

  static bool matchesPattern(String pattern, String url) {
    final String source = jsPatternSource(pattern);
    if (source.isEmpty) return false;
    try {
      return RegExp(source, caseSensitive: false).hasMatch(url);
    } catch (_) {
      return false;
    }
  }

  bool matchesUrl(String url) {
    if (matches.isEmpty) return false;
    for (final String pattern in matches) {
      if (matchesPattern(pattern, url)) return true;
    }
    return false;
  }

  /// قراءة @name و @match و @include من أول سطور السكربت.
  static Userscript fromSource(String id, String source) {
    String name = '';
    final List<String> patterns = <String>[];
    final List<String> lines = source.split('\n');
    final int limit = lines.length > 60 ? 60 : lines.length;
    final RegExp meta = RegExp(r'//\s*@(name|match|include)\s+(.+)$');
    for (int i = 0; i < limit; i++) {
      final RegExpMatch? match = meta.firstMatch(lines[i].trim());
      if (match == null) continue;
      final String key = match.group(1) ?? '';
      final String value = (match.group(2) ?? '').trim();
      if (value.isEmpty) continue;
      if (key == 'name' && name.isEmpty) {
        name = value;
      } else if (key == 'match' || key == 'include') {
        if (!patterns.contains(value)) patterns.add(value);
      }
    }
    return Userscript(
      id: id,
      name: name.isEmpty ? 'سكربت بدون اسم' : name,
      matches: patterns,
      source: source,
    );
  }
}

/// bootstrap بسيط للـ GM_* functions. بيتحط قبل أي سكربت.
String buildGmBootstrapJs(Map<String, String> values) {
  final String store = jsonEncode(values);
  return '''
(function () {
  if (window.__gmReady) { return; }
  window.__gmReady = true;
  var store = $store;
  function push(name, payload) {
    try {
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        window.flutter_inappwebview.callHandler(name, payload);
      }
    } catch (e) {}
  }
  window.__gmStore = store;
  window.GM_getValue = function (key, fallback) {
    var value = store[key];
    if (value === undefined || value === null) { return fallback; }
    return value;
  };
  window.GM_setValue = function (key, value) {
    store[key] = String(value);
    push('gmSet', { key: String(key), value: String(value) });
  };
  window.GM_deleteValue = function (key) {
    delete store[key];
    push('gmDelete', { key: String(key) });
  };
  window.GM_addStyle = function (css) {
    var style = document.createElement('style');
    style.textContent = String(css);
    (document.head || document.documentElement).appendChild(style);
    return style;
  };
  window.GM_log = function () {
    try { console.log.apply(console, arguments); } catch (e) {}
  };
  window.unsafeWindow = window;
})();
''';
}

/// تغليف سكربت المستخدم: فحص @match ثم تشغيل الكود.
String buildUserscriptWrapper(Userscript script) {
  final String patterns =
      jsonEncode(script.matches.map(Userscript.jsPatternSource).toList());
  final String source = script.source;
  return '''
(function () {
  try {
    var patterns = $patterns;
    var href = String(location.href);
    var allowed = patterns.length === 0;
    for (var i = 0; i < patterns.length; i++) {
      try {
        if (new RegExp(patterns[i], 'i').test(href)) { allowed = true; break; }
      } catch (e) {}
    }
    if (!allowed) { return; }
    try {
$source
    } catch (e) { console.error('userscript', e); }
  } catch (e) { console.error(e); }
})();
''';
}

// ---------------------------------------------------------------------------
// الصفحات المحفوظة للأوفلاين
// ---------------------------------------------------------------------------

class SavedPage {
  SavedPage({
    required this.id,
    required this.title,
    required this.url,
    required this.html,
    required this.savedAt,
  });

  final String id;
  final String title;
  final String url;
  final String html;
  final DateTime savedAt;

  static SavedPage fromJson(Map<String, dynamic> json) => SavedPage(
        id: (json['id'] ?? '') as String,
        title: (json['title'] ?? '') as String,
        url: (json['url'] ?? '') as String,
        html: (json['html'] ?? '') as String,
        savedAt: DateTime.tryParse((json['savedAt'] ?? '') as String) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'url': url,
        'html': html,
        'savedAt': savedAt.toIso8601String(),
      };

  String get host {
    try {
      return Uri.parse(url).host.replaceFirst('www.', '');
    } catch (_) {
      return url;
    }
  }

  int get sizeKb => (html.length / 1024).round();
}

// ---------------------------------------------------------------------------
// سجل التصفح
// ---------------------------------------------------------------------------

class HistoryEntry {
  HistoryEntry({
    required this.id,
    required this.title,
    required this.url,
    required this.visitedAt,
  });

  final String id;
  final String title;
  final String url;
  final DateTime visitedAt;

  static HistoryEntry fromJson(Map<String, dynamic> json) => HistoryEntry(
        id: (json['id'] ?? '') as String,
        title: (json['title'] ?? '') as String,
        url: (json['url'] ?? '') as String,
        visitedAt: DateTime.tryParse((json['visitedAt'] ?? '') as String) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'url': url,
        'visitedAt': visitedAt.toIso8601String(),
      };

  String get host {
    try {
      return Uri.parse(url).host.replaceFirst('www.', '');
    } catch (_) {
      return url;
    }
  }
}

String twoDigits(int value) => value < 10 ? '0$value' : '$value';

/// وقت الزيارة بشكل مقروء.
String formatVisitTime(DateTime time, {DateTime? now}) {
  final DateTime reference = now ?? DateTime.now();
  final Duration diff = reference.difference(time);
  if (diff.inSeconds < 60) return 'دلوقتي';
  if (diff.inMinutes < 60) return 'من ${diff.inMinutes} دقيقة';
  final String clock = '${twoDigits(time.hour)}:${twoDigits(time.minute)}';
  if (reference.year == time.year &&
      reference.month == time.month &&
      reference.day == time.day) {
    return 'النهاردة $clock';
  }
  return '${twoDigits(time.day)}/${twoDigits(time.month)} $clock';
}

// ---------------------------------------------------------------------------
// وضع القراءة
// ---------------------------------------------------------------------------

class ReaderArticle {
  ReaderArticle({
    required this.title,
    required this.url,
    required this.text,
    this.byline = '',
  });

  final String title;
  final String url;
  final String text;
  final String byline;

  int get charCount => text.length;

  int get wordCount {
    if (text.trim().isEmpty) return 0;
    return text.trim().split(RegExp(r'\s+')).length;
  }

  /// نتيجة الـ JS بترجع JSON كنص. أقل من 200 حرف يعني مفيش مقال نستخرجه.
  static ReaderArticle? fromJsResult(dynamic raw) {
    if (raw == null) return null;
    Map<String, dynamic>? data;
    if (raw is String) {
      if (raw.trim().isEmpty) return null;
      try {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) data = decoded;
      } catch (_) {
        return null;
      }
    } else if (raw is Map) {
      data = raw.map((dynamic k, dynamic v) => MapEntry<String, dynamic>(
            k.toString(),
            v,
          ));
    }
    if (data == null) return null;
    final String text = ((data['text'] ?? '') as String).trim();
    if (text.length < 200) return null;
    return ReaderArticle(
      title: ((data['title'] ?? '') as String).trim(),
      url: ((data['url'] ?? '') as String).trim(),
      text: text,
      byline: ((data['byline'] ?? '') as String).trim(),
    );
  }
}

// ---------------------------------------------------------------------------
// جيميني: تلخيص الصفحة بمفتاح المستخدم
// ---------------------------------------------------------------------------

class GeminiException implements Exception {
  GeminiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get isModelNotFound => statusCode == 404;

  @override
  String toString() => message;
}

class GeminiMessage {
  const GeminiMessage(this.role, this.text);

  /// user أو model
  final String role;
  final String text;
}

class GeminiClient {
  GeminiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String chatSystemInstruction =
      'إنت مساعد ذكي جوه متصفح. رد بالعربي، باختصار وبفايدة، ومن غير مقدمات.';

  static const String _instructions =
      'لخص الصفحة دي في 5 نقاط قصيرة بالعربي، واذكر أهم معلومة أو رقم فيها. '
      'لو الصفحة مش فيها محتوى مفيد قول كده بصراحة.';

  static Uri endpoint(String model) {
    final String safeModel =
        model.trim().isEmpty ? kDefaultGeminiModel : model.trim();
    return Uri.parse(
      '$kGeminiBaseUrl/v1beta/models/${Uri.encodeComponent(safeModel)}:generateContent',
    );
  }

  static Map<String, dynamic> buildRequestBody({
    required String pageTitle,
    required String pageText,
    String url = '',
  }) {
    final String trimmed = pageText.length > kMaxSummaryChars
        ? pageText.substring(0, kMaxSummaryChars)
        : pageText;
    final StringBuffer prompt = StringBuffer();
    prompt.writeln('العنوان: ${pageTitle.trim().isEmpty ? 'بدون عنوان' : pageTitle.trim()}');
    if (url.isNotEmpty) {
      prompt.writeln('الرابط: $url');
    }
    prompt.writeln('النص:');
    prompt.writeln(trimmed);
    return <String, dynamic>{
      'systemInstruction': <String, dynamic>{
        'parts': <dynamic>[
          <String, dynamic>{'text': _instructions},
        ],
      },
      'contents': <dynamic>[
        <String, dynamic>{
          'role': 'user',
          'parts': <dynamic>[
            <String, dynamic>{'text': prompt.toString()},
          ],
        },
      ],
      'generationConfig': <String, dynamic>{
        'temperature': 0.4,
        'maxOutputTokens': 800,
      },
    };
  }

  static String parseText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw GeminiException('رد جوجل مش JSON مفهوم.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw GeminiException('رد جوجل مش بالشكل المتوقع.');
    }
    final dynamic candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw GeminiException('جوجل رجّع رد فاضي.');
    }
    final StringBuffer buffer = StringBuffer();
    for (final dynamic candidate in candidates) {
      if (candidate is! Map) continue;
      final dynamic content = candidate['content'];
      if (content is! Map) continue;
      final dynamic parts = content['parts'];
      if (parts is! List) continue;
      for (final dynamic part in parts) {
        if (part is Map && part['text'] is String) {
          buffer.write(part['text'] as String);
        }
      }
    }
    final String text = buffer.toString().trim();
    if (text.isEmpty) {
      throw GeminiException('جوجل رجّع رد من غير نص. جرّب تاني.');
    }
    return text;
  }

  static String describeError(int status, String body) {
    final String lower = body.toLowerCase();
    if (status == 400) {
      if (lower.contains('api key not valid') ||
          lower.contains('api_key_invalid') ||
          lower.contains('api key expired')) {
        return 'المفتاح مش صحيح. اتأكد إنك نسخته كامل من AI Studio.';
      }
      return 'جوجل رفض الطلب (400). جرّب اسم موديل تاني من الإعدادات.';
    }
    if (status == 401 || status == 403) {
      return 'المفتاح مرفوض ($status). اعمل مفتاح جديد من AI Studio.';
    }
    if (status == 404) {
      return 'اسم الموديل غلط (404). جرّب gemini-3.5-flash-lite من الإعدادات.';
    }
    if (status == 429) {
      return 'خلصت الحصة المجانية (429). استنى دقيقة وجرّب تاني.';
    }
    if (status >= 500) {
      return 'سيرفر جوجل واقع ($status). جرّب بعد شوية.';
    }
    return 'جوجل رجّع خطأ $status.';
  }

  static Map<String, dynamic> buildChatRequestBody(
    List<GeminiMessage> messages, {
    String systemInstruction = chatSystemInstruction,
  }) {
    final List<Map<String, dynamic>> contents = messages
        .where((GeminiMessage message) => message.text.trim().isNotEmpty)
        .map(
          (GeminiMessage message) => <String, dynamic>{
            'role': message.role == 'model' ? 'model' : 'user',
            'parts': <dynamic>[
              <String, dynamic>{'text': message.text},
            ],
          },
        )
        .toList();
    return <String, dynamic>{
      if (systemInstruction.isNotEmpty)
        'systemInstruction': <String, dynamic>{
          'parts': <dynamic>[
            <String, dynamic>{'text': systemInstruction},
          ],
        },
      'contents': contents,
      'generationConfig': <String, dynamic>{
        'temperature': 0.6,
        'maxOutputTokens': 1024,
      },
    };
  }

  /// لو اسم الموديل اللي في الإعدادات مش موجود (404)، بنجرب الأسماء دي.
  static const List<String> fallbackModels = <String>[
    'gemini-4-hydrogen',
    'gemini-3.5-flash-lite',
  ];

  /// آخر موديل رد فعلاً، عشان الواجهة تقدر تقوله للمستخدم.
  String? lastModelUsed;

  Future<String> _postWithFallback({
    required String apiKey,
    required String model,
    required Map<String, dynamic> body,
  }) async {
    try {
      final String answer = await _post(apiKey: apiKey, model: model, body: body);
      lastModelUsed = model;
      return answer;
    } on GeminiException catch (error) {
      if (!error.isModelNotFound) rethrow;
      for (final String fallback in fallbackModels) {
        if (fallback == model) continue;
        try {
          final String answer =
              await _post(apiKey: apiKey, model: fallback, body: body);
          lastModelUsed = fallback;
          return answer;
        } on GeminiException {
          continue;
        }
      }
      rethrow;
    }
  }

  /// محادثة كاملة مع الموديل: بيتبعت التاريخ كله كل مرة عشان يفتكر السياق.
  Future<String> chat({
    required String apiKey,
    required String model,
    required List<GeminiMessage> messages,
  }) async {
    if (messages.isEmpty) {
      throw GeminiException('مفيش رسالة تتبعت.');
    }
    return _postWithFallback(
      apiKey: apiKey,
      model: model,
      body: buildChatRequestBody(messages),
    );
  }

  Future<String> _post({
    required String apiKey,
    required String model,
    required Map<String, dynamic> body,
  }) async {
    final String key = apiKey.trim();
    if (key.isEmpty) {
      throw GeminiException('مفيش مفتاح Gemini محفوظ في الإعدادات.');
    }
    http.Response response;
    try {
      response = await _client
          .post(
            endpoint(model),
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': key,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw GeminiException('جوجل ماردش في وقت معقول. جرّب تاني.');
    } on SocketException {
      throw GeminiException('مفيش اتصال بالنت. اتأكد من الشبكة وجرّب تاني.');
    } on http.ClientException {
      throw GeminiException('الاتصال اتقطع قبل ما جوجل يرد. جرّب تاني.');
    }
    final String payload =
        utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      throw GeminiException(
        describeError(response.statusCode, payload),
        statusCode: response.statusCode,
      );
    }
    return parseText(payload);
  }

  Future<String> summarize({
    required String apiKey,
    required String model,
    required String pageTitle,
    required String pageText,
    String url = '',
  }) async {
    if (pageText.trim().length < 50) {
      throw GeminiException('الصفحة مفيهاش نص كفاية للتلخيص.');
    }
    return _postWithFallback(
      apiKey: apiKey,
      model: model,
      body: buildRequestBody(pageTitle: pageTitle, pageText: pageText, url: url),
    );
  }
}

// ---------------------------------------------------------------------------
// إعدادات التطبيق
// ---------------------------------------------------------------------------

class AppSettings {
  const AppSettings({
    this.blockAds = true,
    this.geminiKey = '',
    this.geminiModel = kDefaultGeminiModel,
  });

  final bool blockAds;
  final String geminiKey;
  final String geminiModel;

  AppSettings copyWith({
    bool? blockAds,
    String? geminiKey,
    String? geminiModel,
  }) =>
      AppSettings(
        blockAds: blockAds ?? this.blockAds,
        geminiKey: geminiKey ?? this.geminiKey,
        geminiModel: geminiModel ?? this.geminiModel,
      );

  static AppSettings fromJson(Map<String, dynamic> json) => AppSettings(
        blockAds: (json['blockAds'] ?? true) as bool,
        geminiKey: (json['geminiKey'] ?? '') as String,
        geminiModel: (json['geminiModel'] ?? kDefaultGeminiModel) as String,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'blockAds': blockAds,
        'geminiKey': geminiKey,
        'geminiModel': geminiModel,
      };
}

// ---------------------------------------------------------------------------
// أكواد JavaScript اللي بتشتغل جوه الصفحة
// ---------------------------------------------------------------------------

/// استخراج نص المقال لوضع القراءة.
const String kReaderExtractJs = r'''
(function () {
  function clean(value) {
    return String(value || '')
      .replace(/\u00a0/g, ' ')
      .replace(/[ \t]+/g, ' ')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
  }
  try {
    var clone = document.cloneNode(true);
    var remove = ['script', 'style', 'noscript', 'iframe', 'svg', 'canvas', 'form',
      'nav', 'header', 'footer', 'aside', 'button', 'select', 'input', 'textarea',
      'video', 'audio', 'template'];
    for (var i = 0; i < remove.length; i++) {
      var nodes = clone.querySelectorAll(remove[i]);
      for (var j = 0; j < nodes.length; j++) {
        if (nodes[j].parentNode) { nodes[j].parentNode.removeChild(nodes[j]); }
      }
    }
    var junk = clone.querySelectorAll(
      '[class*=ad],[class*=Ad],[id*=ad],[class*=cookie],[class*=share],' +
      '[class*=social],[class*=comment],[class*=sidebar],[class*=nav],' +
      '[class*=banner],[aria-hidden=true]');
    for (var k = 0; k < junk.length; k++) {
      if (junk[k].parentNode) { junk[k].parentNode.removeChild(junk[k]); }
    }
    var best = null;
    var bestScore = 0;
    var candidates = clone.querySelectorAll('article, main, [role=main], div, section, td');
    for (var c = 0; c < candidates.length; c++) {
      var element = candidates[c];
      var paragraphs = element.getElementsByTagName('p');
      var score = 0;
      for (var p = 0; p < paragraphs.length; p++) {
        var chunk = paragraphs[p].textContent || '';
        if (chunk.length > 40) { score += chunk.length; }
      }
      if (score > bestScore) { bestScore = score; best = element; }
    }
    if (!best) { best = clone.body || clone.documentElement; }
    var blocks = best.querySelectorAll('p, h1, h2, h3, h4, h5, h6, li, blockquote, pre, td');
    var parts = [];
    for (var b = 0; b < blocks.length; b++) {
      var blockText = clean(blocks[b].textContent);
      if (blockText.length > 1) { parts.push(blockText); }
    }
    var text = parts.length > 3 ? parts.join('\n\n') : clean(best.textContent || '');
    var byline = '';
    var meta = document.querySelector('meta[name=author]');
    if (meta) { byline = meta.getAttribute('content') || ''; }
    return JSON.stringify({
      title: document.title || '',
      byline: byline,
      url: location.href,
      text: text
    });
  } catch (e) {
    return JSON.stringify({
      title: document.title || '',
      byline: '',
      url: location.href,
      text: '',
      error: String(e)
    });
  }
})();
''';

/// نص الصفحة كامل، لتلخيص جيميني.
const String kPageTextJs = r'''
(function () {
  try {
    var body = document.body;
    if (!body) { return ''; }
    var text = String(body.innerText || body.textContent || '');
    return text.replace(/[ \t]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
  } catch (e) {
    return '';
  }
})();
''';

/// حفظ الصفحة للأوفلاين.
const String kPageHtmlJs = r'''
(function () {
  try {
    var html = '<!DOCTYPE html>\n' + document.documentElement.outerHTML;
    return html.slice(0, 2000000);
  } catch (e) {
    return '';
  }
})();
''';

// ---------------------------------------------------------------------------
// التخزين المحلي
// ---------------------------------------------------------------------------

class BrowserStore {
  BrowserStore(this._prefs);

  final SharedPreferences _prefs;

  static const String settingsKey = 'browser_settings_v1';
  static const String userscriptsKey = 'browser_userscripts_v1';
  static const String savedPagesKey = 'browser_saved_pages_v1';
  static const String gmValuesKey = 'browser_gm_values_v1';
  static const String historyKey = 'browser_history_v1';
  static const String welcomeKey = 'browser_welcome_done_v1';

  static Future<BrowserStore> open() async =>
      BrowserStore(await SharedPreferences.getInstance());

  AppSettings loadSettings() {
    final String? raw = _prefs.getString(settingsKey);
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return AppSettings.fromJson(decoded);
    } catch (_) {
      // إعدادات قديمة تالفة: نرجع الافتراضي بدل ما نكسر التطبيق.
    }
    return const AppSettings();
  }

  Future<void> saveSettings(AppSettings settings) =>
      _prefs.setString(settingsKey, jsonEncode(settings.toJson()));

  List<Userscript> loadUserscripts() {
    final String? raw = _prefs.getString(userscriptsKey);
    if (raw == null || raw.isEmpty) return <Userscript>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<dynamic, dynamic>>()
            .map((Map<dynamic, dynamic> item) => Userscript.fromJson(
                  item.map((dynamic k, dynamic v) =>
                      MapEntry<String, dynamic>(k.toString(), v)),
                ))
            .toList();
      }
    } catch (_) {
      // قائمة تالفة: نبدأ من فاضي.
    }
    return <Userscript>[];
  }

  Future<void> saveUserscripts(List<Userscript> scripts) => _prefs.setString(
        userscriptsKey,
        jsonEncode(scripts.map((Userscript s) => s.toJson()).toList()),
      );

  List<SavedPage> loadSavedPages() {
    final String? raw = _prefs.getString(savedPagesKey);
    if (raw == null || raw.isEmpty) return <SavedPage>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<dynamic, dynamic>>()
            .map((Map<dynamic, dynamic> item) => SavedPage.fromJson(
                  item.map((dynamic k, dynamic v) =>
                      MapEntry<String, dynamic>(k.toString(), v)),
                ))
            .toList();
      }
    } catch (_) {
      // صفحات محفوظة تالفة: نبدأ من فاضي.
    }
    return <SavedPage>[];
  }

  Future<void> saveSavedPages(List<SavedPage> pages) => _prefs.setString(
        savedPagesKey,
        jsonEncode(pages.map((SavedPage p) => p.toJson()).toList()),
      );

  Map<String, String> loadGmValues() {
    final String? raw = _prefs.getString(gmValuesKey);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((dynamic k, dynamic v) =>
            MapEntry<String, String>(k.toString(), v.toString()));
      }
    } catch (_) {
      // تخزين سكربتات تالف: نبدأ من فاضي.
    }
    return <String, String>{};
  }

  Future<void> saveGmValues(Map<String, String> values) =>
      _prefs.setString(gmValuesKey, jsonEncode(values));

  bool loadWelcomeDone() => _prefs.getBool(welcomeKey) ?? false;

  Future<void> saveWelcomeDone(bool value) => _prefs.setBool(welcomeKey, value);

  List<HistoryEntry> loadHistory() {
    final String? raw = _prefs.getString(historyKey);
    if (raw == null || raw.isEmpty) return <HistoryEntry>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<dynamic, dynamic>>()
            .map((Map<dynamic, dynamic> item) => HistoryEntry.fromJson(
                  item.map((dynamic k, dynamic v) =>
                      MapEntry<String, dynamic>(k.toString(), v)),
                ))
            .toList();
      }
    } catch (_) {
      // سجل تالف: نبدأ من فاضي.
    }
    return <HistoryEntry>[];
  }

  Future<void> saveHistory(List<HistoryEntry> items) => _prefs.setString(
        historyKey,
        jsonEncode(items.map((HistoryEntry e) => e.toJson()).toList()),
      );
}

// ---------------------------------------------------------------------------
// تبويب
// ---------------------------------------------------------------------------

class BrowserTab {
  BrowserTab({required this.id});

  final int id;
  String? url;
  String title = 'تبويب جديد';
  double progress = 0;
  bool loading = false;
  bool canGoBack = false;
  bool canGoForward = false;
  bool showHome = true;
  bool searching = false;
  bool hasWebView = false;
  String? initialUrl;
  InAppWebViewInitialData? initialData;
  InAppWebViewController? controller;

  bool get isBlank => url == null || url!.isEmpty;

  void reset() {
    url = null;
    title = 'تبويب جديد';
    progress = 0;
    loading = false;
    searching = false;
    canGoBack = false;
    canGoForward = false;
    showHome = true;
    hasWebView = false;
    initialUrl = null;
    initialData = null;
    controller = null;
  }
}

// ---------------------------------------------------------------------------
// حالة المتصفح
// ---------------------------------------------------------------------------

class BrowserState extends ChangeNotifier {
  BrowserState(
    this._store,
    AppSettings settings,
    List<Userscript> userscripts,
    List<SavedPage> savedPages,
    Map<String, String> gmValues, {
    this.welcomeDone = false,
    List<HistoryEntry> history = const <HistoryEntry>[],
  })  : _settings = settings,
        _userscripts = userscripts,
        _savedPages = savedPages,
        _gmValues = gmValues,
        _history = List<HistoryEntry>.of(history) {
    _blocker = settings.blockAds ? AdBlocker.standard() : AdBlocker.disabled();
    tabs.add(BrowserTab(id: _nextTabId));
    _nextTabId += 1;
  }

  final BrowserStore _store;
  final List<Userscript> _userscripts;
  final List<SavedPage> _savedPages;
  final Map<String, String> _gmValues;

  AppSettings _settings;
  final List<HistoryEntry> _history;

  /// اتعرضت شاشة الترحيب ولا لأ (بتتحفظ على الجهاز).
  bool welcomeDone;
  late AdBlocker _blocker;
  bool _disposed = false;
  int _currentIndex = 0;
  int _nextTabId = 1;
  int _blockedCount = 0;

  final List<BrowserTab> tabs = <BrowserTab>[];

  static Future<BrowserState> load() async {
    final BrowserStore store = await BrowserStore.open();
    return BrowserState(
      store,
      store.loadSettings(),
      store.loadUserscripts(),
      store.loadSavedPages(),
      store.loadGmValues(),
      welcomeDone: store.loadWelcomeDone(),
      history: store.loadHistory(),
    );
  }

  AppSettings get settings => _settings;
  AdBlocker get blocker => _blocker;
  int get currentIndex => _currentIndex;
  int get blockedCount => _blockedCount;
  List<Userscript> get userscripts => List<Userscript>.unmodifiable(_userscripts);
  List<SavedPage> get savedPages => List<SavedPage>.unmodifiable(_savedPages);
  Map<String, String> get gmValues => Map<String, String>.unmodifiable(_gmValues);
  List<HistoryEntry> get history => List<HistoryEntry>.unmodifiable(_history);

  BrowserTab get current => tabs[_currentIndex];

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // --- التبويبات ---------------------------------------------------------

  BrowserTab newTab({String? url, SavedPage? page}) {
    final BrowserTab tab = BrowserTab(id: _nextTabId);
    _nextTabId += 1;
    if (page != null) {
      tab
        ..url = page.url
        ..title = page.title
        ..showHome = false
        ..hasWebView = true
        ..initialData = InAppWebViewInitialData(
          data: page.html,
          baseUrl: WebUri(page.url),
          mimeType: 'text/html',
          encoding: 'utf8',
        );
    } else if (url != null && url.isNotEmpty) {
      tab
        ..url = url
        ..title = PageInput.displayText(url)
        ..showHome = false
        ..hasWebView = true
        ..initialUrl = url;
    }
    tabs.add(tab);
    _currentIndex = tabs.length - 1;
    notifyListeners();
    return tab;
  }

  void closeTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    if (tabs.length == 1) {
      tabs.first.reset();
      _currentIndex = 0;
      notifyListeners();
      return;
    }
    tabs.removeAt(index);
    if (_currentIndex > index) {
      _currentIndex -= 1;
    }
    if (_currentIndex >= tabs.length) {
      _currentIndex = tabs.length - 1;
    }
    notifyListeners();
  }

  void selectTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    _currentIndex = index;
    notifyListeners();
  }

  // --- التنقل ------------------------------------------------------------

  void openInCurrent(String input) {
    final String url = PageInput.toUrl(input);
    if (url.isEmpty) return;
    final BrowserTab tab = current;
    tab.showHome = false;
    tab.url = url;
    tab.title = PageInput.displayText(url);
    tab.searching = url.startsWith(kGoogleSearchUrl);
    tab.loading = true;
    tab.progress = 0;
    final InAppWebViewController? controller = tab.controller;
    if (!tab.hasWebView || controller == null) {
      tab.hasWebView = true;
      tab.initialData = null;
      tab.initialUrl = url;
    } else {
      unawaited(controller.loadUrl(urlRequest: URLRequest(url: WebUri(url))));
    }
    notifyListeners();
  }

  void goHome() {
    current.showHome = true;
    notifyListeners();
  }

  void leaveHome() {
    current.showHome = false;
    notifyListeners();
  }

  void noteBlocked() {
    _blockedCount += 1;
    if (_blockedCount % 25 == 0) notifyListeners();
  }

  void resetBlockedCount() {
    _blockedCount = 0;
    notifyListeners();
  }

  // --- الإعدادات ---------------------------------------------------------

  Future<void> updateSettings(AppSettings next) async {
    _settings = next;
    _blocker = next.blockAds ? AdBlocker.standard() : AdBlocker.disabled();
    notifyListeners();
    await _store.saveSettings(next);
  }

  // --- السكربتات ---------------------------------------------------------

  List<UserScript> buildInjectionScripts() {
    final List<UserScript> scripts = <UserScript>[
      UserScript(
        source: buildGmBootstrapJs(_gmValues),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ];
    for (final Userscript script in _userscripts) {
      if (!script.enabled || script.source.trim().isEmpty) continue;
      scripts.add(
        UserScript(
          source: buildUserscriptWrapper(script),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }
    return scripts;
  }

  Future<void> upsertUserscript(Userscript script) async {
    final int index =
        _userscripts.indexWhere((Userscript s) => s.id == script.id);
    if (index >= 0) {
      _userscripts[index] = script;
    } else {
      _userscripts.add(script);
    }
    notifyListeners();
    await _store.saveUserscripts(_userscripts);
    await applyScriptsToOpenTabs();
  }

  Future<void> deleteUserscript(String id) async {
    _userscripts.removeWhere((Userscript s) => s.id == id);
    notifyListeners();
    await _store.saveUserscripts(_userscripts);
    await applyScriptsToOpenTabs();
  }

  Future<void> setUserscriptEnabled(String id, bool enabled) async {
    final int index = _userscripts.indexWhere((Userscript s) => s.id == id);
    if (index < 0) return;
    _userscripts[index].enabled = enabled;
    notifyListeners();
    await _store.saveUserscripts(_userscripts);
    await applyScriptsToOpenTabs();
  }

  Future<void> applyScriptsToOpenTabs() async {
    final List<UserScript> scripts = buildInjectionScripts();
    for (final BrowserTab tab in tabs) {
      final InAppWebViewController? controller = tab.controller;
      if (controller == null) continue;
      await controller.removeAllUserScripts();
      await controller.addUserScripts(userScripts: scripts);
    }
  }

  void setGmValue(String key, String value) {
    _gmValues[key] = value;
    unawaited(_store.saveGmValues(_gmValues));
  }

  void deleteGmValue(String key) {
    _gmValues.remove(key);
    unawaited(_store.saveGmValues(_gmValues));
  }

  // --- الصفحات المحفوظة --------------------------------------------------

  Future<void> savePage(SavedPage page) async {
    _savedPages.insert(0, page);
    notifyListeners();
    await _store.saveSavedPages(_savedPages);
  }

  Future<void> deleteSavedPage(String id) async {
    _savedPages.removeWhere((SavedPage p) => p.id == id);
    notifyListeners();
    await _store.saveSavedPages(_savedPages);
  }

  // --- الترحيب -----------------------------------------------------------

  Future<void> completeWelcome() async {
    if (welcomeDone) return;
    welcomeDone = true;
    notifyListeners();
    await _store.saveWelcomeDone(true);
  }

  // --- السجل -------------------------------------------------------------

  void recordVisit(String url, String title) {
    if (url.isEmpty) return;
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) return;
    if (uri.scheme != 'http' && uri.scheme != 'https') return;
    final String cleanTitle =
        title.trim().isEmpty ? PageInput.displayText(url) : title.trim();
    if (_history.isNotEmpty && _history.first.url == url) {
      _history[0] = HistoryEntry(
        id: _history.first.id,
        title: cleanTitle,
        url: url,
        visitedAt: DateTime.now(),
      );
    } else {
      _history.insert(
        0,
        HistoryEntry(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          title: cleanTitle,
          url: url,
          visitedAt: DateTime.now(),
        ),
      );
      if (_history.length > 300) {
        _history.removeRange(300, _history.length);
      }
    }
    unawaited(_store.saveHistory(_history));
  }

  Future<void> deleteHistoryEntry(String id) async {
    _history.removeWhere((HistoryEntry entry) => entry.id == id);
    notifyListeners();
    await _store.saveHistory(_history);
  }

  Future<void> clearHistory() async {
    _history.clear();
    notifyListeners();
    await _store.saveHistory(_history);
  }

  // --- مسح البيانات ------------------------------------------------------

  Future<void> clearBrowsingData() async {
    await InAppWebViewController.clearAllCache(includeDiskFiles: true);
    await CookieManager.instance().deleteAllCookies();
    _blockedCount = 0;
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
// نقطة البداية
// ---------------------------------------------------------------------------

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final BrowserState state = await BrowserState.load();
  runApp(BrowserApp(state: state));
}

ThemeData buildTheme() {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF7C4DFF),
    brightness: Brightness.dark,
  ).copyWith(surface: const Color(0xFF0B0B0C));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFF000000),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class BrowserApp extends StatelessWidget {
  const BrowserApp({super.key, required this.state});

  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppTitle,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.dark,
      locale: const Locale('ar'),
      supportedLocales: const <Locale>[Locale('ar')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) =>
            BrowserPage(state: state),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الصفحة الرئيسية للمتصفح (الشاشة اللي فيها التبويبات وشريط العنوان)
// ---------------------------------------------------------------------------

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, required this.state});

  final BrowserState state;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  bool _editing = false;

  BrowserState get state => widget.state;

  void _submit(String text) {
    final String url = PageInput.toUrl(text);
    if (url.isEmpty) return;
    setState(() => _editing = false);
    state.openInCurrent(text);
  }

  Future<void> _handleSystemBack() async {
    if (_editing) {
      setState(() => _editing = false);
      return;
    }
    final BrowserTab tab = state.current;
    final InAppWebViewController? controller = tab.controller;
    if (controller != null && tab.canGoBack) {
      await controller.goBack();
      return;
    }
    if (state.tabs.length > 1) {
      state.closeTab(state.currentIndex);
      return;
    }
    await SystemNavigator.pop();
  }

  Future<void> _reloadOrStop() async {
    final BrowserTab tab = state.current;
    final InAppWebViewController? controller = tab.controller;
    if (controller == null) return;
    if (tab.loading) {
      await controller.stopLoading();
      return;
    }
    await controller.reload();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final BrowserTab tab = state.current;
    if (!state.welcomeDone) {
      return WelcomeScreen(
        onDone: () {
          unawaited(state.completeWelcome());
        },
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        unawaited(_handleSystemBack());
      },
      child: Scaffold(
        body: Column(
          children: <Widget>[
            Expanded(
              child: Stack(
                children: <Widget>[
                  IndexedStack(
                    index: state.currentIndex,
                    children: <Widget>[
                      for (final BrowserTab item in state.tabs)
                        TabView(
                          key: ValueKey<int>(item.id),
                          state: state,
                          tab: item,
                        ),
                    ],
                  ),
                  if (tab.loading || tab.searching)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        value: tab.progress > 0 && tab.progress < 1
                            ? tab.progress
                            : null,
                        minHeight: 3,
                      ),
                    ),
                ],
              ),
            ),
            Material(
              color: theme.colorScheme.surfaceContainerHigh,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                      child: _editing
                          ? SearchBox(
                              key: ValueKey<String>('edit-${tab.id}'),
                              initialText: PageInput.displayText(tab.url),
                              autofocus: true,
                              onSubmit: _submit,
                              onCancel: () =>
                                  setState(() => _editing = false),
                            )
                          : _AddressPill(
                              text: PageInput.displayText(tab.url),
                              onTap: () => setState(() => _editing = true),
                            ),
                    ),
                    _NavRow(
                      state: state,
                      tab: tab,
                      onBack: () => unawaited(_goBack()),
                      onForward: () => unawaited(_goForward()),
                      onHome: () {
                        setState(() => _editing = false);
                        state.goHome();
                      },
                      onReload: () => unawaited(_reloadOrStop()),
                      onTabs: () => _openTabsSheet(),
                      onMenu: () => _openMenu(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _goBack() async {
    final InAppWebViewController? controller = state.current.controller;
    if (controller == null) return;
    if (await controller.canGoBack()) {
      await controller.goBack();
    }
  }

  Future<void> _goForward() async {
    final InAppWebViewController? controller = state.current.controller;
    if (controller == null) return;
    if (await controller.canGoForward()) {
      await controller.goForward();
    }
  }

  Future<void> _openTabsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => TabsSheet(state: state),
    );
  }

  Future<void> _openMenu() async {
    final BrowserAction? action = await showModalBottomSheet<BrowserAction>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => MenuSheet(state: state),
    );
    if (!mounted || action == null) return;
    await _runAction(action);
  }

  Future<void> _runAction(BrowserAction action) async {
    switch (action) {
      case BrowserAction.reader:
        await _openReader();
      case BrowserAction.saveOffline:
        await _saveOffline();
      case BrowserAction.summarize:
        await _summarize();
      case BrowserAction.savedPages:
        await _openSavedPages();
      case BrowserAction.userscripts:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (BuildContext context) => UserscriptsScreen(state: state),
          ),
        );
      case BrowserAction.settings:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (BuildContext context) => SettingsScreen(state: state),
          ),
        );
      case BrowserAction.clearData:
        await _clearData();
    }
  }

  Future<void> _openReader() async {
    final BrowserTab tab = state.current;
    final InAppWebViewController? controller = tab.controller;
    if (controller == null) return;
    final dynamic raw = await controller.evaluateJavascript(
      source: kReaderExtractJs,
    );
    final ReaderArticle? article = ReaderArticle.fromJsResult(raw);
    if (!mounted) return;
    if (article == null) {
      _toast('مقدرتش أطلع نص من الصفحة دي.');
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => ReaderScreen(article: article),
      ),
    );
  }

  Future<void> _saveOffline() async {
    final BrowserTab tab = state.current;
    final InAppWebViewController? controller = tab.controller;
    if (controller == null) return;
    final dynamic html = await controller.evaluateJavascript(
      source: kPageHtmlJs,
    );
    if (!mounted) return;
    if (html is! String || html.trim().isEmpty) {
      _toast('مقدرتش أقرأ الصفحة عشان أحفظها.');
      return;
    }
    final String pageUrl = tab.url ?? (await controller.getUrl())?.toString() ?? '';
    final SavedPage page = SavedPage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: tab.title,
      url: pageUrl,
      html: html.length > kMaxSavedHtmlChars
          ? html.substring(0, kMaxSavedHtmlChars)
          : html,
      savedAt: DateTime.now(),
    );
    await state.savePage(page);
    if (!mounted) return;
    _toast('اتحفظت: ${page.title}');
  }

  Future<void> _summarize() async {
    final BrowserTab tab = state.current;
    final InAppWebViewController? controller = tab.controller;
    if (controller == null) return;
    if (state.settings.geminiKey.trim().isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('محتاج مفتاح Gemini'),
          content: const Text(
            'التلخيص بيستخدم مفتاحك إنت. افتح الإعدادات وحط المفتاح، وهو بيتخزن على الجهاز بس.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('تمام'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                unawaited(
                  Navigator.of(this.context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (BuildContext context) =>
                          SettingsScreen(state: state),
                    ),
                  ),
                );
              },
              child: const Text('افتح الإعدادات'),
            ),
          ],
        ),
      );
      return;
    }
    final dynamic text = await controller.evaluateJavascript(
      source: kPageTextJs,
    );
    if (!mounted) return;
    final String pageText = text is String ? text : '';
    if (pageText.trim().length < 50) {
      _toast('الصفحة مفيهاش نص كفاية.');
      return;
    }
    final GeminiClient client = GeminiClient();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SummaryScreen(
          title: tab.title,
          future: client.summarize(
            apiKey: state.settings.geminiKey,
            model: state.settings.geminiModel,
            pageTitle: tab.title,
            pageText: pageText,
            url: tab.url ?? '',
          ),
        ),
      ),
    );
  }

  Future<void> _openSavedPages() async {
    final SavedPage? page = await Navigator.of(context).push<SavedPage>(
      MaterialPageRoute<SavedPage>(
        builder: (BuildContext context) => SavedPagesScreen(state: state),
      ),
    );
    if (page == null) return;
    state.newTab(page: page);
  }

  Future<void> _clearData() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('مسح البيانات'),
        content: const Text(
          'هيمسح الكاش والكوكيز وكل حاجة محفوظة من التصفح. الصفحات المحفوظة والسكربتات مش هتتمسح.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('امسح'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await state.clearBrowsingData();
    if (!mounted) return;
    _toast('اتمسح.');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

// ---------------------------------------------------------------------------
// تبويب واحد
// ---------------------------------------------------------------------------

class TabView extends StatelessWidget {
  const TabView({super.key, required this.state, required this.tab});

  final BrowserState state;
  final BrowserTab tab;

  static InAppWebViewSettings webViewSettings() => InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        useShouldInterceptRequest: true,
        mediaPlaybackRequiresUserGesture: true,
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        thirdPartyCookiesEnabled: true,
        geolocationEnabled: false,
        supportMultipleWindows: false,
        transparentBackground: false,
        isInspectable: false,
      );

  static bool _isRealUrl(WebUri? url) {
    if (url == null) return false;
    final String value = url.toString();
    return value.isNotEmpty &&
        value != 'about:blank' &&
        !value.startsWith('data:');
  }

  Future<void> _refreshNav(InAppWebViewController controller) async {
    tab.canGoBack = await controller.canGoBack();
    tab.canGoForward = await controller.canGoForward();
    state.notifyListeners();
  }

  @override
  Widget build(BuildContext context) {
    final String? initialUrl = tab.initialUrl;
    return Stack(
      children: <Widget>[
        if (tab.hasWebView)
          InAppWebView(
            key: ValueKey<String>('webview-${tab.id}'),
            initialUrlRequest: initialUrl == null
                ? null
                : URLRequest(url: WebUri(initialUrl)),
            initialData: tab.initialData,
            initialSettings: webViewSettings(),
            initialUserScripts:
                UnmodifiableListView<UserScript>(state.buildInjectionScripts()),
            onWebViewCreated: (InAppWebViewController controller) {
              tab.controller = controller;
              controller.addJavaScriptHandler(
                handlerName: 'gmSet',
                callback: (List<dynamic> args) {
                  if (args.isNotEmpty && args.first is Map) {
                    final Map<dynamic, dynamic> payload =
                        args.first as Map<dynamic, dynamic>;
                    state.setGmValue(
                      payload['key'].toString(),
                      payload['value'].toString(),
                    );
                  }
                  return null;
                },
              );
              controller.addJavaScriptHandler(
                handlerName: 'gmDelete',
                callback: (List<dynamic> args) {
                  if (args.isNotEmpty && args.first is Map) {
                    final Map<dynamic, dynamic> payload =
                        args.first as Map<dynamic, dynamic>;
                    state.deleteGmValue(payload['key'].toString());
                  }
                  return null;
                },
              );
            },
            onLoadStart: (InAppWebViewController controller, WebUri? url) {
              tab.loading = true;
              tab.progress = 0;
              if (_isRealUrl(url)) {
                tab.url = url.toString();
              }
              state.notifyListeners();
            },
            onProgressChanged:
                (InAppWebViewController controller, int progress) {
              final double next = progress / 100;
              if ((next - tab.progress).abs() < 0.08 && progress < 100) return;
              tab.progress = next;
              state.notifyListeners();
            },
            onLoadStop:
                (InAppWebViewController controller, WebUri? url) async {
              tab.loading = false;
              tab.progress = 1;
              if (_isRealUrl(url)) {
                tab.url = url.toString();
              }
              tab.searching = false;
              final String? title = await controller.getTitle();
              if (title != null && title.trim().isNotEmpty) {
                tab.title = title.trim();
              }
              state.recordVisit(tab.url ?? '', tab.title);
              await _refreshNav(controller);
            },
            onTitleChanged:
                (InAppWebViewController controller, String? title) {
              if (title == null || title.trim().isEmpty) return;
              tab.title = title.trim();
              state.notifyListeners();
            },
            onUpdateVisitedHistory: (InAppWebViewController controller,
                WebUri? url, bool? isReload) async {
              if (_isRealUrl(url)) {
                tab.url = url.toString();
              }
              await _refreshNav(controller);
            },
            onReceivedError: (InAppWebViewController controller,
                WebResourceRequest request, WebResourceError error) {
              if (request.isForMainFrame ?? false) {
                tab.loading = false;
                tab.searching = false;
                tab.progress = 1;
                state.notifyListeners();
              }
            },
            shouldInterceptRequest: (InAppWebViewController controller,
                WebResourceRequest request) async {
              if (!state.settings.blockAds) return null;
              if (state.blocker.shouldBlock(
                request.url,
                isMainFrame: request.isForMainFrame ?? false,
              )) {
                state.noteBlocked();
                return WebResourceResponse(
                  contentType: 'text/plain',
                  contentEncoding: 'utf-8',
                  data: Uint8List(0),
                  statusCode: 200,
                  reasonPhrase: 'OK',
                  headers: <String, String>{
                    'Access-Control-Allow-Origin': '*',
                  },
                );
              }
              return null;
            },
          )
        else
          const SizedBox.expand(),
        if (tab.showHome) HomeScreen(state: state),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// صندوق البحث
// ---------------------------------------------------------------------------

class SearchBox extends StatefulWidget {
  const SearchBox({
    super.key,
    required this.onSubmit,
    this.initialText = '',
    this.hint = 'ابحث في جوجل أو اكتب رابط',
    this.autofocus = false,
    this.onCancel,
  });

  final ValueChanged<String> onSubmit;
  final String initialText;
  final String hint;
  final bool autofocus;
  final VoidCallback? onCancel;

  @override
  State<SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<SearchBox> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    final String text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSubmit(text);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return TextField(
      controller: _controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      textInputAction: TextInputAction.go,
      keyboardType: TextInputType.url,
      textDirection: TextDirection.ltr,
      onSubmitted: (String _) => _submit(),
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        filled: true,
        fillColor: scheme.surface,
        prefixIcon: Icon(Icons.search, size: 20, color: scheme.onSurfaceVariant),
        suffixIcon: widget.onCancel == null
            ? null
            : IconButton(
                tooltip: 'إلغاء',
                icon: const Icon(Icons.close, size: 18),
                onPressed: widget.onCancel,
              ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _AddressPill extends StatelessWidget {
  const _AddressPill({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool empty = text.isEmpty;
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              Icon(
                empty ? Icons.search : Icons.lock_outline,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  empty ? 'ابحث في جوجل أو اكتب رابط' : text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: empty ? TextDirection.rtl : TextDirection.ltr,
                  style: TextStyle(
                    color: empty ? scheme.onSurfaceVariant : scheme.onSurface,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.state,
    required this.tab,
    required this.onBack,
    required this.onForward,
    required this.onHome,
    required this.onReload,
    required this.onTabs,
    required this.onMenu,
  });

  final BrowserState state;
  final BrowserTab tab;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onHome;
  final VoidCallback onReload;
  final VoidCallback onTabs;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: <Widget>[
        IconButton(
          tooltip: 'رجوع',
          onPressed: tab.canGoBack ? onBack : null,
          icon: const Icon(Icons.arrow_back),
        ),
        IconButton(
          tooltip: 'تقدّم',
          onPressed: tab.canGoForward ? onForward : null,
          icon: const Icon(Icons.arrow_forward),
        ),
        IconButton(
          tooltip: 'الرئيسية',
          onPressed: onHome,
          icon: const Icon(Icons.home_outlined),
        ),
        IconButton(
          tooltip: tab.loading ? 'إيقاف' : 'تحديث',
          onPressed: tab.hasWebView ? onReload : null,
          icon: Icon(tab.loading ? Icons.close : Icons.refresh),
        ),
        IconButton(
          tooltip: 'التبويبات',
          onPressed: onTabs,
          icon: Badge(
            label: Text('${state.tabs.length}'),
            child: const Icon(Icons.tab),
          ),
        ),
        IconButton(
          tooltip: 'القائمة',
          onPressed: onMenu,
          icon: const Icon(Icons.more_vert),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// خلفية سودا بتدرج أبيض متحرك
// ---------------------------------------------------------------------------

class AnimatedGradientBackground extends StatefulWidget {
  const AnimatedGradientBackground({super.key, required this.child});

  final Widget child;

  @override
  State<AnimatedGradientBackground> createState() =>
      _AnimatedGradientBackgroundState();
}

class _AnimatedGradientBackgroundState extends State<AnimatedGradientBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(seconds: 14))
        ..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        final double t = _controller.value;
        final double angle = t * 2 * math.pi;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black,
            gradient: LinearGradient(
              begin: Alignment(-1.4 + 2.8 * t, -1),
              end: Alignment(1.4 - 2.8 * t, 1),
              colors: const <Color>[
                Color(0xFF000000),
                Color(0xFF35353D),
                Color(0xFF000000),
              ],
              stops: const <double>[0.0, 0.5, 1.0],
              transform: GradientRotation(angle),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(
                      math.sin(angle) * 0.9,
                      -0.5 + math.cos(angle) * 0.4,
                    ),
                    radius: 0.85,
                    colors: <Color>[
                      Colors.white.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
              child ?? const SizedBox.shrink(),
            ],
          ),
        );
      },
      child: widget.child,
    );
  }
}

// ---------------------------------------------------------------------------
// كبسولة البحث البيضا
// ---------------------------------------------------------------------------

class CapsuleSearchField extends StatefulWidget {
  const CapsuleSearchField({
    super.key,
    required this.onSubmit,
    this.hint = 'ابحث في جوجل',
  });

  final ValueChanged<String> onSubmit;
  final String hint;

  @override
  State<CapsuleSearchField> createState() => _CapsuleSearchFieldState();
}

class _CapsuleSearchFieldState extends State<CapsuleSearchField> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSubmit(text);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(40),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.14),
            blurRadius: 26,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 10),
          const Icon(Icons.language, color: Colors.black54, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (String _) => _submit(),
              style: const TextStyle(color: Colors.black87, fontSize: 16),
              cursorColor: Colors.black87,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: const TextStyle(color: Colors.black38, fontSize: 15),
              ),
            ),
          ),
          Material(
            color: Colors.black,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: 'ابحث',
              onPressed: _submit,
              icon: const Icon(Icons.search, color: Colors.white, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class ActionCapsule extends StatelessWidget {
  const ActionCapsule({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.07),
      shape: const StadiumBorder(
        side: BorderSide(color: Colors.white24),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// شاشة البداية
// ---------------------------------------------------------------------------

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});

  final BrowserState state;

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (BuildContext context) => screen),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedGradientBackground(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    kAppTitle,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'السجل',
                    onPressed: () =>
                        _open(context, HistoryScreen(state: state)),
                    icon: const Icon(Icons.history, color: Colors.white70),
                  ),
                  IconButton(
                    tooltip: 'التبويبات',
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      showDragHandle: true,
                      builder: (BuildContext context) =>
                          TabsSheet(state: state),
                    ),
                    icon: Badge(
                      label: Text('${state.tabs.length}'),
                      child: const Icon(Icons.tab, color: Colors.white70),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Text(
                        'ابحث عن أي حاجة',
                        style: TextStyle(color: Colors.white70, fontSize: 16),
                      ),
                      const SizedBox(height: 18),
                      CapsuleSearchField(
                        onSubmit: (String text) => state.openInCurrent(text),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: ActionCapsule(
                              label: 'السكربتات والإعدادات',
                              icon: Icons.code,
                              onTap: () =>
                                  _open(context, HubScreen(state: state)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ActionCapsule(
                              label: 'جيميني فلاش',
                              icon: Icons.auto_awesome,
                              onTap: () => _open(
                                context,
                                GeminiChatScreen(state: state),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Text(
                'حجب الإعلانات والمتتبعات شغال',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white30, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// شاشة الترحيب (3 صفحات، مرة واحدة بس)
// ---------------------------------------------------------------------------

class WelcomePageData {
  const WelcomePageData(this.title, this.body, this.icon);

  final String title;
  final String body;
  final IconData icon;
}

const List<WelcomePageData> kWelcomePages = <WelcomePageData>[
  WelcomePageData(
    'ابحث من الكبسولة',
    'اكتب أي حاجة في الكبسولة البيضا وهات النتايج على طول، مع حجب الإعلانات والمتتبعات.',
    Icons.search,
  ),
  WelcomePageData(
    'جيميني فلاش',
    'الكبسولة الشمال بتفتح الموديل: اسأله أي حاجة، أو خلّيه يلخص الصفحة اللي إنت عليها. بتحط مفتاحك مرة واحدة في الإعدادات.',
    Icons.auto_awesome,
  ),
  WelcomePageData(
    'سكربتات وإعدادات',
    'الكبسولة اليمين فيها السكربتات والإعدادات والسجل. والتبويبات في الشريط اللي تحت.',
    Icons.code,
  ),
];

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final PageController _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_index >= kWelcomePages.length - 1) {
      widget.onDone();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool last = _index == kWelcomePages.length - 1;
    return Scaffold(
      backgroundColor: Colors.black,
      body: AnimatedGradientBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Expanded(
                child: PageView.builder(
                  controller: _controller,
                  onPageChanged: (int value) => setState(() => _index = value),
                  itemCount: kWelcomePages.length,
                  itemBuilder: (BuildContext context, int index) {
                    final WelcomePageData page = kWelcomePages[index];
                    return Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.08),
                              border: Border.all(color: Colors.white24),
                            ),
                            child:
                                Icon(page.icon, size: 40, color: Colors.white),
                          ),
                          const SizedBox(height: 28),
                          Text(
                            page.title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            page.body,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 15,
                              height: 1.8,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  for (int i = 0; i < kWelcomePages.length; i++)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _index ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _index ? Colors.white : Colors.white30,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: <Widget>[
                    Text(
                      '${_index + 1} من ${kWelcomePages.length}',
                      style: const TextStyle(color: Colors.white38),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: _next,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 14,
                        ),
                      ),
                      child: Text(last ? 'ابدأ' : 'التالي'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// كبسولة اليمين: السكربتات والإعدادات والسجل
// ---------------------------------------------------------------------------

class HubScreen extends StatelessWidget {
  const HubScreen({super.key, required this.state});

  final BrowserState state;

  Future<void> _clearData(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('مسح البيانات'),
        content: const Text(
          'هيمسح الكاش والكوكيز. الصفحات المحفوظة والسكربتات والسجل مش هتتمسح.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('امسح'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await state.clearBrowsingData();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('السكربتات والإعدادات')),
      body: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) => ListView(
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.code),
              title: const Text('السكربتات'),
              subtitle: Text('${state.userscripts.length} سكربت'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) =>
                      UserscriptsScreen(state: state),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('الإعدادات'),
              subtitle: const Text('مفتاح جيميني، حجب الإعلانات'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) =>
                      SettingsScreen(state: state),
                ),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('السجل'),
              subtitle: Text('${state.history.length} صفحة'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) =>
                      HistoryScreen(state: state),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_border),
              title: const Text('الصفحات المحفوظة'),
              subtitle: Text('${state.savedPages.length} صفحة'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                final SavedPage? page =
                    await Navigator.of(context).push<SavedPage>(
                  MaterialPageRoute<SavedPage>(
                    builder: (BuildContext context) =>
                        SavedPagesScreen(state: state),
                  ),
                );
                if (page == null) return;
                state.newTab(page: page);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('مسح بيانات التصفح'),
              onTap: () => _clearData(context),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// السجل
// ---------------------------------------------------------------------------

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key, required this.state});

  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('السجل'),
        actions: <Widget>[
          IconButton(
            tooltip: 'امسح السجل',
            onPressed: () => state.clearHistory(),
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) {
          final List<HistoryEntry> entries = state.history;
          if (entries.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'مفيش زيارات لسه. أول ما تفتح صفحة هتظهر هنا.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (BuildContext context, int index) =>
                const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              final HistoryEntry entry = entries[index];
              return ListTile(
                leading: const Icon(Icons.public),
                title: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${entry.host} • ${formatVisitTime(entry.visitedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: 'امسح',
                  icon: const Icon(Icons.close),
                  onPressed: () => state.deleteHistoryEntry(entry.id),
                ),
                onTap: () {
                  state.openInCurrent(entry.url);
                  Navigator.of(context).pop();
                },
              );
            },
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// جيميني فلاش: شات كامل
// ---------------------------------------------------------------------------

class GeminiChatScreen extends StatefulWidget {
  const GeminiChatScreen({super.key, required this.state, this.client});

  final BrowserState state;
  final GeminiClient? client;

  @override
  State<GeminiChatScreen> createState() => _GeminiChatScreenState();
}

class _GeminiChatScreenState extends State<GeminiChatScreen> {
  late final GeminiClient _client = widget.client ?? GeminiClient();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<GeminiMessage> _messages = <GeminiMessage>[];
  bool _sending = false;
  String? _error;

  bool get _hasKey => widget.state.settings.geminiKey.trim().isNotEmpty;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  Future<void> _send([String? preset]) async {
    final String text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    if (!_hasKey) {
      setState(() => _error = 'محتاج مفتاح Gemini. افتح الإعدادات وحطه الأول.');
      return;
    }
    setState(() {
      _messages.add(GeminiMessage('user', text));
      _error = null;
      _sending = true;
    });
    if (preset == null) _input.clear();
    _scrollToEnd();
    try {
      final String reply = await _client.chat(
        apiKey: widget.state.settings.geminiKey,
        model: widget.state.settings.geminiModel,
        messages: _messages,
      );
      if (!mounted) return;
      setState(() {
        _messages.add(GeminiMessage('model', reply));
        _sending = false;
      });
    } on GeminiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _sending = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'حصل خطأ: $error';
        _sending = false;
      });
    }
    _scrollToEnd();
  }

  Future<void> _summarizeCurrentPage() async {
    final InAppWebViewController? controller = widget.state.current.controller;
    if (controller == null) {
      setState(() => _error = 'افتح صفحة الأول عشان ألخصها.');
      return;
    }
    final dynamic raw =
        await controller.evaluateJavascript(source: kPageTextJs);
    if (!mounted) return;
    final String pageText = raw is String ? raw : '';
    if (pageText.trim().length < 50) {
      setState(() => _error = 'الصفحة اللي عليها مفيهاش نص كفاية.');
      return;
    }
    final String title = widget.state.current.title;
    final String trimmed = pageText.length > kMaxSummaryChars
        ? pageText.substring(0, kMaxSummaryChars)
        : pageText;
    await _send(
      'لخّص الصفحة دي في 5 نقاط قصيرة:\nالعنوان: $title\n\n$trimmed',
    );
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SettingsScreen(state: widget.state),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('جيميني فلاش'),
        actions: <Widget>[
          IconButton(
            tooltip: 'لخّص الصفحة اللي عليها',
            onPressed: _sending ? null : _summarizeCurrentPage,
            icon: const Icon(Icons.auto_awesome),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (!_hasKey)
            MaterialBanner(
              leading: const Icon(Icons.key_outlined),
              content: const Text(
                'حط مفتاح Gemini مرة واحدة عشان تشغّل الموديل. المفتاح بيتخزن على الجهاز بس.',
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: _openSettings,
                  child: const Text('الإعدادات'),
                ),
              ],
            ),
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'اسأل جيميني أي حاجة، أو دوس ✨ فوق عشان يلخص الصفحة اللي إنت عليها.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length,
                    itemBuilder: (BuildContext context, int index) =>
                        _bubble(_messages[index]),
                  ),
          ),
          if (_sending)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
              child: Row(
                children: <Widget>[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'جيميني بيكتب...',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          if (_sending) const LinearProgressIndicator(),
          if (_error != null)
            Container(
              width: double.infinity,
              color: scheme.errorContainer,
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(40),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  children: <Widget>[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.auto_awesome,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (String _) => _send(),
                        style: TextStyle(color: scheme.onSurface),
                        decoration: const InputDecoration(
                          hintText: 'اكتب سؤالك...',
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                    Material(
                      color: _sending ? scheme.surfaceContainer : scheme.primary,
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: 'ابعت',
                        onPressed: _sending ? null : () => _send(),
                        icon: Icon(
                          Icons.send,
                          size: 20,
                          color: _sending
                              ? scheme.onSurfaceVariant
                              : scheme.onPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(GeminiMessage message) {
    final bool mine = message.role == 'user';
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 320),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: SelectableText(
          message.text,
          style: TextStyle(
            color: mine ? scheme.onPrimaryContainer : scheme.onSurface,
            height: 1.6,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// قائمة الأوامر
// ---------------------------------------------------------------------------

enum BrowserAction {
  reader,
  saveOffline,
  summarize,
  savedPages,
  userscripts,
  settings,
  clearData,
}

class MenuSheet extends StatelessWidget {
  const MenuSheet({super.key, required this.state});

  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    final BrowserTab tab = state.current;
    final bool hasPage = tab.controller != null;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.public),
            title: Text(
              tab.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              'طلبات محجوبة: ${state.blockedCount}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('وضع القراءة'),
            enabled: hasPage,
            onTap: () => Navigator.of(context).pop(BrowserAction.reader),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('حفظ الصفحة للأوفلاين'),
            enabled: hasPage,
            onTap: () => Navigator.of(context).pop(BrowserAction.saveOffline),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('لخّص الصفحة (Gemini)'),
            enabled: hasPage,
            onTap: () => Navigator.of(context).pop(BrowserAction.summarize),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.bookmark_border),
            title: const Text('الصفحات المحفوظة'),
            trailing: Text('${state.savedPages.length}'),
            onTap: () => Navigator.of(context).pop(BrowserAction.savedPages),
          ),
          ListTile(
            leading: const Icon(Icons.code),
            title: const Text('السكربتات'),
            trailing: Text('${state.userscripts.length}'),
            onTap: () => Navigator.of(context).pop(BrowserAction.userscripts),
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('الإعدادات'),
            onTap: () => Navigator.of(context).pop(BrowserAction.settings),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('مسح بيانات التصفح'),
            onTap: () => Navigator.of(context).pop(BrowserAction.clearData),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ورقة التبويبات
// ---------------------------------------------------------------------------

class TabsSheet extends StatelessWidget {
  const TabsSheet({super.key, required this.state});

  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (BuildContext context, Widget? child) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              title: Text('التبويبات (${state.tabs.length})'),
              trailing: FilledButton.tonalIcon(
                onPressed: () {
                  state.newTab();
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.add),
                label: const Text('جديد'),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: state.tabs.length,
                itemBuilder: (BuildContext context, int index) {
                  final BrowserTab tab = state.tabs[index];
                  final bool selected = index == state.currentIndex;
                  return ListTile(
                    selected: selected,
                    leading: Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(
                      tab.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      tab.url ?? 'صفحة جديدة',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                    ),
                    trailing: IconButton(
                      tooltip: 'اقفل التبويب',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        state.closeTab(index);
                        if (state.tabs.length <= 1) {
                          Navigator.of(context).pop();
                        }
                      },
                    ),
                    onTap: () {
                      state.selectTab(index);
                      Navigator.of(context).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// وضع القراءة
// ---------------------------------------------------------------------------

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.article});

  final ReaderArticle article;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  double _fontSize = 19;

  Future<void> _copy() async {
    final String text =
        '${widget.article.title}\n\n${widget.article.text}\n\n${widget.article.url}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('اتنسخ النص.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReaderArticle article = widget.article;
    return Scaffold(
      appBar: AppBar(
        title: const Text('وضع القراءة'),
        actions: <Widget>[
          IconButton(
            tooltip: 'تصغير الخط',
            onPressed: () => setState(
              () => _fontSize = (_fontSize - 2).clamp(13, 32).toDouble(),
            ),
            icon: const Icon(Icons.text_decrease),
          ),
          IconButton(
            tooltip: 'تكبير الخط',
            onPressed: () => setState(
              () => _fontSize = (_fontSize + 2).clamp(13, 32).toDouble(),
            ),
            icon: const Icon(Icons.text_increase),
          ),
          IconButton(
            tooltip: 'انسخ النص',
            onPressed: _copy,
            icon: const Icon(Icons.copy_all_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: <Widget>[
          Text(
            article.title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            article.byline.isEmpty
                ? '${article.wordCount} كلمة'
                : '${article.byline} • ${article.wordCount} كلمة',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Divider(height: 32),
          SelectableText(
            article.text,
            style: TextStyle(fontSize: _fontSize, height: 1.9),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الصفحات المحفوظة
// ---------------------------------------------------------------------------

class SavedPagesScreen extends StatelessWidget {
  const SavedPagesScreen({super.key, required this.state});

  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الصفحات المحفوظة')),
      body: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) {
          final List<SavedPage> pages = state.savedPages;
          if (pages.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'مفيش صفحات محفوظة لسه. افتح أي صفحة واختار "حفظ الصفحة للأوفلاين" من القائمة.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: pages.length,
            separatorBuilder: (BuildContext context, int index) =>
                const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              final SavedPage page = pages[index];
              return ListTile(
                leading: const Icon(Icons.article_outlined),
                title: Text(
                  page.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${page.host} • ${page.sizeKb} كيلوبايت',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: 'امسح',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => state.deleteSavedPage(page.id),
                ),
                onTap: () => Navigator.of(context).pop(page),
              );
            },
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// السكربتات
// ---------------------------------------------------------------------------

class UserscriptsScreen extends StatelessWidget {
  const UserscriptsScreen({super.key, required this.state});

  final BrowserState state;

  Future<void> _edit(BuildContext context, Userscript? script) async {
    final Userscript? result = await Navigator.of(context).push<Userscript>(
      MaterialPageRoute<Userscript>(
        builder: (BuildContext context) =>
            UserscriptEditorScreen(script: script),
      ),
    );
    if (result == null) return;
    await state.upsertUserscript(result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('السكربتات')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, null),
        icon: const Icon(Icons.add),
        label: const Text('سكربت جديد'),
      ),
      body: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) {
          final List<Userscript> scripts = state.userscripts;
          if (scripts.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'مفيش سكربتات. السكربت بيشتغل في أول تحميل للصفحة، وبيلزمه سطر @match يحدد المواقع اللي بيشتغل عليها.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: scripts.length,
            separatorBuilder: (BuildContext context, int index) =>
                const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              final Userscript script = scripts[index];
              return ListTile(
                title: Text(
                  script.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  script.matches.isEmpty
                      ? 'من غير @match'
                      : script.matches.join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                ),
                leading: Switch(
                  value: script.enabled,
                  onChanged: (bool value) =>
                      state.setUserscriptEnabled(script.id, value),
                ),
                trailing: IconButton(
                  tooltip: 'امسح',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => state.deleteUserscript(script.id),
                ),
                onTap: () => _edit(context, script),
              );
            },
          );
        },
      ),
    );
  }
}

class UserscriptEditorScreen extends StatefulWidget {
  const UserscriptEditorScreen({super.key, this.script});

  final Userscript? script;

  @override
  State<UserscriptEditorScreen> createState() => _UserscriptEditorScreenState();
}

class _UserscriptEditorScreenState extends State<UserscriptEditorScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.script?.name ?? '');
  late final TextEditingController _matches = TextEditingController(
    text: widget.script?.matches.join(', ') ?? '',
  );
  late final TextEditingController _source =
      TextEditingController(text: widget.script?.source ?? '');

  @override
  void dispose() {
    _name.dispose();
    _matches.dispose();
    _source.dispose();
    super.dispose();
  }

  void _save() {
    final String source = _source.text;
    if (source.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اكتب كود السكربت الأول.')),
      );
      return;
    }
    final String id = widget.script?.id ??
        DateTime.now().microsecondsSinceEpoch.toString();
    final Userscript parsed = Userscript.fromSource(id, source);
    List<String> matches = _matches.text
        .split(',')
        .map((String item) => item.trim())
        .where((String item) => item.isNotEmpty)
        .toList();
    if (matches.isEmpty) {
      matches = parsed.matches;
    }
    final String name = _name.text.trim().isEmpty ? parsed.name : _name.text.trim();
    Navigator.of(context).pop(
      Userscript(
        id: id,
        name: name,
        matches: matches,
        source: source,
        enabled: widget.script?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.script == null ? 'سكربت جديد' : 'تعديل السكربت'),
        actions: <Widget>[
          TextButton(onPressed: _save, child: const Text('حفظ')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'الاسم',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _matches,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(
              labelText: 'المواقع (@match)',
              hintText: '*://*.example.com/*',
              helperText: 'افصل بينهم بفاصلة. لو سيبتها فاضية، هتقرا من @match جوه الكود.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _source,
            minLines: 12,
            maxLines: 24,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'الكود',
              alignLabelWithHint: true,
              hintText: '// ==UserScript==\n// @name مثال\n// @match *://*/*\n// ==/UserScript==',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'السكربت بيقدر يقرا الصفحة اللي إنت عليها. متحطش سكربت من مصدر مش عارفه.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الإعدادات
// ---------------------------------------------------------------------------

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});

  final BrowserState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late bool _blockAds = widget.state.settings.blockAds;
  late final TextEditingController _key =
      TextEditingController(text: widget.state.settings.geminiKey);
  late final TextEditingController _model =
      TextEditingController(text: widget.state.settings.geminiModel);
  bool _showKey = false;
  bool _testing = false;
  String? _testResult;
  String? _testError;

  String get _modelValue =>
      _model.text.trim().isEmpty ? kDefaultGeminiModel : _model.text.trim();

  Future<void> _testKey() async {
    final String key = _key.text.trim();
    if (key.isEmpty) {
      setState(() {
        _testError = 'اكتب المفتاح الأول.';
        _testResult = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _testError = null;
      _testResult = null;
    });
    try {
      final String reply = await GeminiClient().chat(
        apiKey: key,
        model: _modelValue,
        messages: const <GeminiMessage>[
          GeminiMessage('user', 'قول كلمة "تمام" وبس.'),
        ],
      );
      if (!mounted) return;
      setState(() {
        _testResult = reply;
        _testing = false;
      });
    } on GeminiException catch (error) {
      if (!mounted) return;
      setState(() {
        _testError = error.message;
        _testing = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testError = 'حصل خطأ: $error';
        _testing = false;
      });
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.state.updateSettings(
      AppSettings(
        blockAds: _blockAds,
        geminiKey: _key.text.trim(),
        geminiModel: _model.text.trim().isEmpty
            ? kDefaultGeminiModel
            : _model.text.trim(),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('اتحفظت الإعدادات.')),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإعدادات'),
        actions: <Widget>[
          TextButton(onPressed: _save, child: const Text('حفظ')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: <Widget>[
          SwitchListTile(
            title: const Text('حجب الإعلانات والمتتبعات'),
            subtitle: Text('طلبات محجوبة من آخر مرة: ${widget.state.blockedCount}'),
            value: _blockAds,
            onChanged: (bool value) => setState(() => _blockAds = value),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'تلخيص الصفحات بـ Gemini',
              style: theme.textTheme.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'المفتاح بيتخزن على الجهاز بس وبيتبعت لجوجل مع نص الصفحة وقت التلخيص. الفري تير بيستخدم المحتوى لتحسين منتجات جوجل.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _key,
              obscureText: !_showKey,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'مفتاح API',
                hintText: 'AIza...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _showKey ? 'اخفي' : 'اظهر',
                  icon: Icon(
                    _showKey ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _model,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(
                labelText: 'الموديل',
                helperText:
                    'فري تير: gemini-3.5-flash-lite أو gemini-4-hydrogen. '
                    'لو الاسم مش موجود، التطبيق بيجرب التاني لوحده.',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: _testing ? null : _testKey,
                  icon: _testing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_circle_outline, size: 18),
                  label: const Text('اختبر المفتاح'),
                ),
                const SizedBox(width: 12),
                if (_testResult != null)
                  const Expanded(child: Text('المفتاح شغال ✅')),
              ],
            ),
          ),
          if (_testError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                _testError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (_testResult != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                'رد الموديل: $_testResult',
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 24),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('عن التطبيق'),
            subtitle: const Text(
              'متصفح Flutter بواجهة عربية. المحرك WebView بتاع أندرويد.',
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// شاشة التلخيص
// ---------------------------------------------------------------------------

class SummaryScreen extends StatelessWidget {
  const SummaryScreen({super.key, required this.title, required this.future});

  final String title;
  final Future<String> future;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تلخيص الصفحة')),
      body: FutureBuilder<String>(
        future: future,
        builder: (BuildContext context, AsyncSnapshot<String> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('بقرا الصفحة وباخد الملخص...'),
                ],
              ),
            );
          }
          if (snapshot.hasError) {
            final Object error = snapshot.error ?? 'خطأ غير معروف';
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(Icons.error_outline, size: 40),
                  const SizedBox(height: 12),
                  Text(
                    error is GeminiException
                        ? error.message
                        : 'حصل خطأ: $error',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          }
          final String text = snapshot.data ?? '';
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            children: <Widget>[
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Divider(height: 24),
              SelectableText(text, style: const TextStyle(fontSize: 17, height: 1.8)),
            ],
          );
        },
      ),
    );
  }
}