// ============================================================================
// Jostarika — مساعد ذكي بالصوت، في ملف واحد: lib/main.dart
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

// ---------------------------------------------------------------------------
// كلام ثابت
// ---------------------------------------------------------------------------

const String kName = 'Jostarika';
const String kTagline = 'مساعد ذكي بالصوت';

const String kGreeting =
    'مرحباً، اسمي هو Jostarika. اسألني أي حاجة، أو دوس المايك واتكلم.';

/// معرّف الصف المجاني في قايمة النماذج.
const String kFreeId = 'free';
const String kFreeTitle = 'المجاني';
const String kFreeSubtitle = 'Pollinations وبعده بدائل — من غير مفتاح';

const String kGeminiHost = 'https://generativelanguage.googleapis.com';
const String kGeminiModel = 'gemini-3.5-flash-lite';

/// شخصية المساعد. بتتبعت مع كل طلب، والذاكرة بتتضاف تحتها.
const String kSystem =
    'إنت مساعد اسمه Jostarika. عرّف نفسك بالاسم ده دايماً. أول رد في أي '
    'محادثة لازم يبدأ بـ"مرحباً، اسمي هو Jostarika". رد بالعربي المصري، '
    'باختصار وبفايدة، ومن غير مقدمات طويلة.';

// ---------------------------------------------------------------------------
// أنواع البيانات
// ---------------------------------------------------------------------------

/// أي خطأ بيوصل للمستخدم لازم يكون واحد من دول، وبالعربي.
class AppError implements Exception {
  const AppError(this.message, {this.status});

  final String message;
  final int? status;

  /// المزوّد قال إن اسم الموديل مش موجود.
  bool get modelMissing => status == 404;

  @override
  String toString() => message;
}

/// رسالة واحدة في المحادثة: من المستخدم أو من الموديل.
class Msg {
  const Msg(this.role, this.text, {this.at});

  final String role;
  final String text;
  final DateTime? at;

  bool get fromUser => role == 'user';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'text': text,
        'at': at?.toIso8601String(),
      };

  static Msg fromJson(Map<String, dynamic> json) => Msg(
        (json['role'] ?? 'user') as String,
        (json['text'] ?? '') as String,
        at: json['at'] is String ? DateTime.tryParse(json['at'] as String) : null,
      );
}

/// محادثة كاملة. بتتحفظ على الجهاز إلا لو كانت مخفية.
class Chat {
  Chat({
    required this.id,
    required this.title,
    required this.messages,
    required this.updatedAt,
  });

  final String id;
  String title;
  final List<Msg> messages;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'messages': messages.map((Msg m) => m.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  static Chat fromJson(Map<String, dynamic> json) => Chat(
        id: (json['id'] ?? '') as String,
        title: (json['title'] ?? 'محادثة') as String,
        messages: (json['messages'] is List)
            ? (json['messages'] as List)
                .whereType<Map<dynamic, dynamic>>()
                .map(
                  (Map<dynamic, dynamic> item) => Msg.fromJson(
                    item.map(
                      (dynamic key, dynamic value) =>
                          MapEntry<String, dynamic>(key.toString(), value),
                    ),
                  ),
                )
                .toList()
            : <Msg>[],
        updatedAt:
            DateTime.tryParse((json['updatedAt'] ?? '') as String) ?? DateTime.now(),
      );
}

/// اللي المساعد فاكره عن المستخدم.
class Profile {
  const Profile({this.name = '', this.notes = const <String>[]});

  final String name;
  final List<String> notes;

  bool get isEmpty => name.trim().isEmpty && notes.isEmpty;

  /// النص اللي بيتحط في رسالة النظام. فاضي لو مفيش حاجة.
  String get prompt {
    final StringBuffer buffer = StringBuffer();
    if (name.trim().isNotEmpty) {
      buffer.writeln('اسم المستخدم: ${name.trim()}');
    }
    for (final String note in notes) {
      if (note.trim().isEmpty) continue;
      buffer.writeln('- ${note.trim()}');
    }
    final String body = buffer.toString().trim();
    if (body.isEmpty) return '';
    return 'حاجات عن المستخدم لازم تفتكرها:\n$body';
  }

  Profile copyWith({String? name, List<String>? notes}) => Profile(
        name: name ?? this.name,
        notes: notes ?? this.notes,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'notes': notes,
      };

  static Profile fromJson(Map<String, dynamic> json) => Profile(
        name: (json['name'] ?? '') as String,
        notes: (json['notes'] is List)
            ? (json['notes'] as List).map((dynamic n) => n.toString()).toList()
            : <String>[],
      );
}

/// نموذج ضافه المستخدم بمفتاحه.
class Model {
  const Model({
    required this.id,
    this.name = '',
    this.baseUrl = '',
    this.model = '',
    this.apiKey = '',
    this.kind = 'openai',
  });

  final String id;
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;

  /// 'openai' لأي API متوافق مع OpenAI، أو 'gemini' لجوجل.
  final String kind;

  bool get isGemini => kind == 'gemini';

  String get badge => apiKey.trim().isEmpty ? 'من غير مفتاح' : 'بمفتاح';

  String get title {
    if (name.trim().isNotEmpty) return name.trim();
    if (model.trim().isNotEmpty) return model.trim();
    return 'نموذج من غير اسم';
  }

  String get subtitle {
    if (isGemini) return model.trim().isEmpty ? kGeminiModel : model.trim();
    final String url = baseUrl.trim();
    final String id = model.trim();
    if (url.isEmpty) return id;
    return id.isEmpty ? url : '$url · $id';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'model': model,
        'apiKey': apiKey,
        'kind': kind,
      };

  static Model fromJson(Map<String, dynamic> json) => Model(
        id: (json['id'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        baseUrl: (json['baseUrl'] ?? '') as String,
        model: (json['model'] ?? '') as String,
        apiKey: (json['apiKey'] ?? '') as String,
        kind: (json['kind'] ?? 'openai') as String,
      );
}

/// إعدادات التطبيق: النماذج المضافة، الشغال منهم، والصوت.
class Settings {
  const Settings({
    this.models = const <Model>[],
    this.activeId = kFreeId,
    this.muted = false,
  });

  final List<Model> models;
  final String activeId;
  final bool muted;

  Model? get active {
    for (final Model model in models) {
      if (model.id == activeId) return model;
    }
    return null;
  }

  bool get usingFree => active == null;

  String get label => active?.title ?? kFreeTitle;

  Settings copyWith({List<Model>? models, String? activeId, bool? muted}) =>
      Settings(
        models: models ?? this.models,
        activeId: activeId ?? this.activeId,
        muted: muted ?? this.muted,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'models': models.map((Model m) => m.toJson()).toList(),
        'activeId': activeId,
        'muted': muted,
      };

  static Settings fromJson(Map<String, dynamic> json) {
    final List<Model> models = <Model>[];
    final dynamic raw = json['models'];
    if (raw is List) {
      for (final dynamic item in raw) {
        if (item is Map) {
          models.add(
            Model.fromJson(
              item.map(
                (dynamic key, dynamic value) =>
                    MapEntry<String, dynamic>(key.toString(), value),
              ),
            ),
          );
        }
      }
    }
    return Settings(
      models: models,
      activeId: (json['activeId'] ?? kFreeId) as String,
      muted: (json['muted'] ?? false) as bool,
    );
  }
}

/// التخزين على الجهاز.
class Store {
  Store(this._prefs);

  final SharedPreferences _prefs;

  static const String settingsKey = 'jostarika.settings';
  static const String chatsKey = 'jostarika.chats';
  static const String profileKey = 'jostarika.profile';
  static const String welcomeKey = 'jostarika.welcome';

  static Future<Store> open() async => Store(await SharedPreferences.getInstance());

  Settings loadSettings() {
    final Map<String, dynamic>? json = _readMap(settingsKey);
    return json == null ? const Settings() : Settings.fromJson(json);
  }

  Future<void> saveSettings(Settings settings) =>
      _prefs.setString(settingsKey, jsonEncode(settings.toJson()));

  List<Chat> loadChats() {
    final String? raw = _prefs.getString(chatsKey);
    if (raw == null || raw.isEmpty) return <Chat>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        final List<Chat> chats = decoded
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (Map<dynamic, dynamic> item) => Chat.fromJson(
                item.map(
                  (dynamic key, dynamic value) =>
                      MapEntry<String, dynamic>(key.toString(), value),
                ),
              ),
            )
            .where((Chat chat) => chat.id.isNotEmpty)
            .toList();
        chats.sort((Chat a, Chat b) => b.updatedAt.compareTo(a.updatedAt));
        return chats;
      }
    } catch (_) {
      // محادثات تالفة: نبدأ من فاضي بدل ما التطبيق يقع.
    }
    return <Chat>[];
  }

  Future<void> saveChats(List<Chat> chats) => _prefs.setString(
        chatsKey,
        jsonEncode(chats.map((Chat chat) => chat.toJson()).toList()),
      );

  Profile loadProfile() {
    final Map<String, dynamic>? json = _readMap(profileKey);
    return json == null ? const Profile() : Profile.fromJson(json);
  }

  Future<void> saveProfile(Profile profile) =>
      _prefs.setString(profileKey, jsonEncode(profile.toJson()));

  bool loadWelcome() => _prefs.getBool(welcomeKey) ?? false;

  Future<void> saveWelcome(bool value) => _prefs.setBool(welcomeKey, value);

  Map<String, dynamic>? _readMap(String key) {
    final String? raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // إعدادات قديمة تالفة: نرجع الافتراضي.
    }
    return null;
  }
}

/// مزوّد واحد في السلسلة اللي بنجربها.
class Provider {
  const Provider({
    required this.name,
    required this.url,
    this.apiKey = '',
    this.model = '',
    this.kind = 'openai',
    this.keyless = false,
  });

  final String name;
  final String url;
  final String apiKey;
  final String model;

  /// openai أو gemini
  final String kind;
  final bool keyless;

  bool get isGemini => kind == 'gemini';
}

/// السلسلة المجانية: من غير مفتاح، وبنفس الترتيب.
const List<Provider> kFreeChain = <Provider>[
  Provider(
    name: 'Pollinations',
    url: 'https://text.pollinations.ai/openai',
    model: 'openai',
    keyless: true,
  ),
  Provider(
    name: 'APIAIFree',
    url: 'https://api.apiaifree.com/v1/chat/completions',
    model: 'free-ai',
    keyless: true,
  ),
  Provider(
    name: 'StoneCH',
    url: 'https://flm.stonech.at/v1/chat/completions',
    keyless: true,
  ),
];

// ---------------------------------------------------------------------------
// حالة التطبيق
// ---------------------------------------------------------------------------

class AppState extends ChangeNotifier {
  AppState(this._store, Settings settings, List<Chat> chats, Profile profile,
      {this.welcomeDone = false})
      : _settings = settings,
        _profile = profile {
    _chats.addAll(chats);
  }

  final Store _store;
  final List<Chat> _chats = <Chat>[];
  Settings _settings;
  Profile _profile;
  Chat? _open;
  Chat? _hidden;
  bool _dead = false;

  /// شاشة الترحيب اتفرج عليها ولا لأ.
  bool welcomeDone;

  static Future<AppState> load() async {
    final Store store = await Store.open();
    return AppState(
      store,
      store.loadSettings(),
      store.loadChats(),
      store.loadProfile(),
      welcomeDone: store.loadWelcome(),
    );
  }

  Settings get settings => _settings;
  Profile get profile => _profile;
  List<Chat> get chats => List<Chat>.unmodifiable(_chats);
  Chat? get chat => _hidden ?? _open;
  bool get hidden => _hidden != null;
  List<Msg> get messages => chat?.messages ?? const <Msg>[];

  /// اللي بيتحط في رسالة النظام. الشات الخفي مش بياخد ذاكرة.
  String get memory => hidden ? '' : _profile.prompt;

  @override
  void notifyListeners() {
    if (_dead) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _dead = true;
    super.dispose();
  }

  // ------------------------------ إعدادات ------------------------------

  Future<void> _saveSettings(Settings next) async {
    _settings = next;
    notifyListeners();
    await _store.saveSettings(next);
  }

  Future<void> setMuted(bool muted) =>
      _saveSettings(_settings.copyWith(muted: muted));

  Future<void> selectModel(String id) =>
      _saveSettings(_settings.copyWith(activeId: id));

  Future<Model> addModel({
    required String name,
    required String baseUrl,
    required String model,
    required String apiKey,
    String kind = 'openai',
  }) async {
    final Model added = Model(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
      baseUrl: baseUrl.trim(),
      model: model.trim(),
      apiKey: apiKey.trim(),
      kind: kind,
    );
    await _saveSettings(
      _settings.copyWith(
        models: <Model>[..._settings.models, added],
        activeId: added.id,
      ),
    );
    return added;
  }

  Future<void> deleteModel(String id) => _saveSettings(
        _settings.copyWith(
          models: _settings.models.where((Model m) => m.id != id).toList(),
          activeId: _settings.activeId == id ? kFreeId : _settings.activeId,
        ),
      );

  Future<void> finishWelcome() async {
    if (welcomeDone) return;
    welcomeDone = true;
    notifyListeners();
    await _store.saveWelcome(true);
  }

  // ------------------------------ محادثات ------------------------------

  Chat _blank(String id) => Chat(
        id: id,
        title: 'محادثة جديدة',
        messages: <Msg>[const Msg('model', kGreeting)],
        updatedAt: DateTime.now(),
      );

  Chat startChat() {
    final Chat fresh =
        _blank(DateTime.now().microsecondsSinceEpoch.toString());
    _hidden = null;
    _open = fresh;
    notifyListeners();
    return fresh;
  }

  /// شات خفي: في الميموري بس، مش بيتحفظ ولا بيدخل الذاكرة.
  void openHidden() {
    _hidden = _blank('hidden');
    notifyListeners();
  }

  void closeHidden() {
    _hidden = null;
    notifyListeners();
  }

  void openChat(String id) {
    final int index = _chats.indexWhere((Chat chat) => chat.id == id);
    if (index < 0) return;
    _hidden = null;
    _open = _chats[index];
    notifyListeners();
  }

  Future<void> deleteChat(String id) async {
    _chats.removeWhere((Chat chat) => chat.id == id);
    if (_open?.id == id) _open = null;
    notifyListeners();
    await _store.saveChats(_chats);
  }

  Future<void> addMessage(Msg message) async {
    final Chat? session = chat;
    if (session == null) return;
    session.messages.add(message);
    session.updatedAt = DateTime.now();
    if (message.fromUser && session.title == 'محادثة جديدة') {
      final String text = message.text.trim();
      session.title = text.length > 40 ? '${text.substring(0, 40)}…' : text;
    }
    if (_hidden != null) {
      notifyListeners();
      return;
    }
    _open = session;
    final int index = _chats.indexWhere((Chat chat) => chat.id == session.id);
    if (index >= 0) {
      _chats[index] = session;
    } else {
      _chats.insert(0, session);
    }
    _chats.sort((Chat a, Chat b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
    await _store.saveChats(_chats);
  }

  // ------------------------------ ذاكرة ------------------------------

  Future<void> saveProfile(Profile profile) async {
    _profile = profile;
    notifyListeners();
    await _store.saveProfile(profile);
  }

  Future<void> clearProfile() => saveProfile(const Profile());

  /// بيدمج حقائق جديدة من غير تكرار، وبحد أقصى 40 سطر.
  Future<List<String>> mergeFacts(List<String> facts) async {
    if (facts.isEmpty) return const <String>[];
    final List<String> notes = List<String>.of(_profile.notes);
    final List<String> added = <String>[];
    for (final String fact in facts) {
      final String clean = fact.trim();
      if (clean.isEmpty) continue;
      final String lower = clean.toLowerCase();
      if (notes.any((String note) => note.toLowerCase() == lower)) continue;
      notes.add(clean);
      added.add(clean);
    }
    if (added.isEmpty) return const <String>[];
    while (notes.length > 40) {
      notes.removeAt(0);
    }
    await saveProfile(_profile.copyWith(notes: notes));
    return added;
  }
}

// ---------------------------------------------------------------------------
// الشبكة: مزوّدين، إرسال، أخطاء بالعربي
// ---------------------------------------------------------------------------

/// رد المساعد ومعاه اسم اللي رد فعلاً.
class Reply {
  const Reply({required this.text, required this.provider, this.note});

  final String text;
  final String provider;

  /// ملاحظة بتظهر للمستخدم لو الرد جه من خطة بديلة.
  final String? note;
}

class ChatApi {
  ChatApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 45);

  /// النموذج المختار الأول، وبعده السلسلة المجانية كخطة بديلة.
  static List<Provider> chain(Settings settings) {
    final List<Provider> list = <Provider>[];
    final Model? chosen = settings.active;
    if (chosen != null) {
      list.add(
        Provider(
          name: chosen.title,
          url: chosen.isGemini ? '' : chosen.baseUrl,
          apiKey: chosen.apiKey,
          model: chosen.isGemini && chosen.model.trim().isEmpty
              ? kGeminiModel
              : chosen.model,
          kind: chosen.isGemini ? 'gemini' : 'openai',
        ),
      );
    }
    list.addAll(kFreeChain);
    return list;
  }

  /// بيجرب السلسلة كلها بالترتيب ويرجّع أول رد.
  Future<Reply> ask({
    required Settings settings,
    required List<Msg> messages,
    String memory = '',
  }) async {
    final List<String> failures = <String>[];
    for (final Provider provider in chain(settings)) {
      try {
        final String text = await _send(provider, messages, memory);
        return Reply(
          text: text,
          provider: provider.name,
          note: failures.isEmpty
              ? null
              : 'رديت من ${provider.name} لأن ${failures.first}',
        );
      } on AppError catch (error) {
        failures.add('${provider.name}: ${error.message}');
      } catch (error) {
        failures.add('${provider.name}: $error');
      }
    }
    throw AppError(
      failures.isEmpty
          ? 'مفيش مزوّد متاح دلوقتي.'
          : 'مقدرتش أوصل لأي مزوّد. ${failures.join(' | ')}',
    );
  }

  /// بيجرب مزوّد واحد بس، عشان زرار "جرّبه" في شاشة إضافة نموذج.
  Future<String> probe(Provider provider) => _send(
        provider,
        const <Msg>[Msg('user', 'قول كلمة "تمام" وبس.')],
        '',
      );

  /// بيطلب من الموديل يستخرج حقائق ثابتة عن المستخدم من المحادثة.
  Future<List<String>> facts({
    required Settings settings,
    required List<Msg> messages,
  }) async {
    const String instruction =
        'استخرج من المحادثة دي حقائق ثابتة ومفيدة عن المستخدم (اسمه، شغله، '
        'مشاريعه، طريقة الرد اللي بيحبها). سطر لكل حقيقة، من غير ترقيم ومن '
        'غير شرح. لو مفيش حقيقة جديدة اكتب: لا شيء';
    final Reply reply = await ask(
      settings: settings,
      messages: <Msg>[
        const Msg('user', instruction),
        ...messages.where((Msg m) => m.text.trim().isNotEmpty),
      ],
    );
    final List<String> facts = <String>[];
    for (final String line in reply.text.split('\n')) {
      final String clean = line.replaceAll(RegExp(r'^[-*•\d.\s]+'), '').trim();
      if (clean.isEmpty || clean.contains('لا شيء')) continue;
      if (clean.length < 3 || clean.length > 200) continue;
      if (facts.contains(clean)) continue;
      facts.add(clean);
    }
    return facts;
  }

  Future<String> _send(
    Provider provider,
    List<Msg> messages,
    String memory,
  ) async {
    if (messages.every((Msg m) => m.text.trim().isEmpty)) {
      throw const AppError('مفيش رسالة تتبعت.');
    }
    final String system =
        memory.trim().isEmpty ? kSystem : '$kSystem\n\n${memory.trim()}';
    final Map<String, String> headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final Uri uri;
    final Map<String, dynamic> body;
    if (provider.isGemini) {
      final String model = provider.model.trim().isEmpty
          ? kGeminiModel
          : provider.model.trim();
      if (provider.apiKey.trim().isEmpty) {
        throw const AppError('مفيش مفتاح Gemini متظبط.');
      }
      uri = Uri.parse(
        '$kGeminiHost/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
      );
      headers['x-goog-api-key'] = provider.apiKey.trim();
      body = geminiBody(messages, system: system);
    } else {
      if (provider.url.trim().isEmpty) {
        throw const AppError('المزوّد ده مالوش رابط.');
      }
      uri = Uri.parse(provider.url.trim());
      if (provider.apiKey.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${provider.apiKey.trim()}';
      }
      body = openAiBody(messages, provider.model, system: system);
    }

    http.Response response;
    try {
      response = await _client
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(_timeout);
    } on TimeoutException {
      throw const AppError('المزوّد ماردش في وقت معقول. جرّب تاني.');
    } on SocketException {
      throw const AppError('مفيش اتصال بالنت. اتأكد من الشبكة وجرّب تاني.');
    } on http.ClientException {
      throw const AppError('الاتصال اتقطع قبل ما يرد. جرّب تاني.');
    } on HandshakeException {
      throw const AppError('الاتصال مش آمن. جرّب تاني.');
    }

    final String payload =
        utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      throw AppError(
        errorFor(response.statusCode, payload),
        status: response.statusCode,
      );
    }
    return provider.isGemini ? geminiText(payload) : openAiText(payload);
  }

  static Map<String, dynamic> openAiBody(
    List<Msg> messages,
    String model, {
    String system = kSystem,
  }) {
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{'role': 'system', 'content': system},
    ];
    for (final Msg message in messages) {
      if (message.text.trim().isEmpty) continue;
      list.add(<String, dynamic>{
        'role': message.fromUser ? 'user' : 'assistant',
        'content': message.text,
      });
    }
    return <String, dynamic>{
      if (model.trim().isNotEmpty) 'model': model.trim(),
      'messages': list,
      'temperature': 0.6,
    };
  }

  static Map<String, dynamic> geminiBody(
    List<Msg> messages, {
    String system = kSystem,
  }) {
    final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];
    for (final Msg message in messages) {
      if (message.text.trim().isEmpty) continue;
      contents.add(<String, dynamic>{
        'role': message.fromUser ? 'user' : 'model',
        'parts': <dynamic>[
          <String, dynamic>{'text': message.text},
        ],
      });
    }
    return <String, dynamic>{
      if (system.isNotEmpty)
        'systemInstruction': <String, dynamic>{
          'parts': <dynamic>[
            <String, dynamic>{'text': system},
          ],
        },
      'contents': contents,
      'generationConfig': <String, dynamic>{
        'temperature': 0.6,
        'maxOutputTokens': 1024,
      },
    };
  }

  /// بيقرا رد متوافق مع OpenAI. لو الرد نص عادي، بناخده زي ما هو.
  static String openAiText(String body) {
    final String raw = body.trim();
    if (raw.isEmpty) throw const AppError('المزوّد رجّع رد فاضي. جرّب تاني.');
    if (!raw.startsWith('{') && !raw.startsWith('[')) return raw;
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return raw;
    }
    if (decoded is Map<String, dynamic>) {
      final dynamic choices = decoded['choices'];
      if (choices is List && choices.isNotEmpty) {
        final dynamic first = choices.first;
        if (first is Map) {
          final dynamic message = first['message'];
          if (message is Map && message['content'] is String) {
            final String text = (message['content'] as String).trim();
            if (text.isNotEmpty) return text;
          }
          final dynamic alt = first['text'];
          if (alt is String && alt.trim().isNotEmpty) return alt.trim();
        }
      }
      final dynamic error = decoded['error'];
      if (error is Map && error['message'] is String) {
        throw AppError('المزوّد رفض الطلب: ${error['message']}');
      }
    }
    throw const AppError('رد المزوّد مش مفهوم. جرّب تاني.');
  }

  /// بيقرا رد جوجل.
  static String geminiText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw const AppError('رد جوجل مش JSON مفهوم.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const AppError('رد جوجل مش بالشكل المتوقع.');
    }
    final dynamic candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const AppError('جوجل رجّع رد فاضي.');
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
    if (text.isEmpty) throw const AppError('جوجل رجّع رد من غير نص. جرّب تاني.');
    return text;
  }

  /// رسالة الخطأ بالعربي، من غير أي تفاصيل إنجليزي.
  static String errorFor(int status, String body) {
    final String lower = body.toLowerCase();
    if (status == 400) {
      if (lower.contains('api key not valid') ||
          lower.contains('api_key_invalid') ||
          lower.contains('api key expired')) {
        return 'المفتاح مش صحيح. اتأكد إنك نسخته كامل.';
      }
      return 'المزوّد رفض الطلب (400). جرّب اسم موديل تاني من قايمة النماذج.';
    }
    if (status == 401 || status == 403) {
      return 'المفتاح مرفوض ($status). اتأكد منه أو اعمل واحد جديد.';
    }
    if (status == 404) {
      return 'اسم الموديل مش موجود عند المزوّد (404). عدّله من قايمة النماذج.';
    }
    if (status == 429) {
      return 'خلصت الحصة (429). استنى دقيقة وجرّب تاني.';
    }
    if (status >= 500) {
      return 'سيرفر المزوّد واقع ($status). جرّب بعد شوية.';
    }
    return 'المزوّد رجّع خطأ $status.';
  }
}

// ---------------------------------------------------------------------------
// الصوت: المايك والنطق
// ---------------------------------------------------------------------------

/// الواجهة اللي الشاشة بتتكلم بيها مع الصوت. في الاختبارات بنستبدلها بواحدة مزيفة.
abstract class Voice {
  Future<void> speak(String text);
  Future<void> stopSpeaking();
  Future<bool> startListening(
    void Function(String text, bool isFinal) onResult,
  );
  Future<void> stopListening();
}

class DeviceVoice implements Voice {
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _ttsReady = false;

  Future<void> _prepare() async {
    if (_ttsReady) return;
    _ttsReady = true;
    try {
      await _tts.setLanguage('ar-EG');
      await _tts.setSpeechRate(0.45);
      await _tts.setPitch(1.0);
    } catch (_) {
      // لو النطق العربي مش مدعوم، بنكمل بالإعدادات الافتراضية.
    }
  }

  @override
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    await _prepare();
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {
      // الصوت ميزة إضافية: لو فشل مش بنوقف الرد.
    }
  }

  @override
  Future<void> stopSpeaking() async {
    if (!_ttsReady) return;
    try {
      await _tts.stop();
    } catch (_) {
      // مفيش حاجة بتشتغل، مفيش حاجة تتوقف.
    }
  }

  @override
  Future<bool> startListening(
    void Function(String text, bool isFinal) onResult,
  ) async {
    try {
      final bool ready = await _stt.initialize();
      if (!ready) return false;
      await _stt.listen(
        onResult: (SpeechRecognitionResult result) =>
            onResult(result.recognizedWords, result.finalResult),
        listenOptions: SpeechListenOptions(
          localeId: 'ar_EG',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 3),
          partialResults: true,
        ),
      );
      return true;
    } catch (_) {
      // مفيش مايك، أو صلاحية مرفوضة، أو اللغة مش مدعومة.
      return false;
    }
  }

  @override
  Future<void> stopListening() async {
    try {
      await _stt.stop();
    } catch (_) {
      // خلاص.
    }
  }
}

// ---------------------------------------------------------------------------
// نقطة البداية والثيم
// ---------------------------------------------------------------------------

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final AppState state = await AppState.load();
  runApp(JostarikaApp(state: state));
}

ThemeData buildTheme() {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF8C6BFF),
    brightness: Brightness.dark,
  ).copyWith(surface: const Color(0xFF0B0B0C));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.black,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class JostarikaApp extends StatelessWidget {
  const JostarikaApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kName,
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
        builder: (BuildContext context, Widget? child) {
          if (!state.welcomeDone) {
            return Welcome(
              onDone: () => unawaited(state.finishWelcome()),
            );
          }
          return ChatScreen(state: state);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الخلفية المتحركة
// ---------------------------------------------------------------------------

class Gradient extends StatefulWidget {
  const Gradient({super.key, required this.child});

  final Widget child;

  @override
  State<Gradient> createState() => _GradientState();
}

class _GradientState extends State<Gradient>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _spin,
      builder: (BuildContext context, Widget? child) {
        final double t = _spin.value;
        final double angle = t * 2 * math.pi;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black,
            gradient: LinearGradient(
              begin: Alignment(-1.4 + 2.8 * t, -1),
              end: Alignment(1.4 - 2.8 * t, 1),
              colors: const <Color>[
                Color(0xFF000000),
                Color(0xFF3A3A44),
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
                      math.sin(angle) * 0.85,
                      -0.4 + math.cos(angle) * 0.4,
                    ),
                    radius: 0.9,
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
// الترحيب: 3 صفحات عن المساعد نفسه
// ---------------------------------------------------------------------------

class Page {
  const Page(this.title, this.body, this.icon);

  final String title;
  final String body;
  final IconData icon;
}

const List<Page> kWelcomePages = <Page>[
  Page(
    'اتكلم مع Jostarika',
    'مساعد ذكي بيرد عليك بالعربي في أي حاجة تسأل فيها، من غير حساب ولا إعداد.',
    Icons.chat_bubble_outline,
  ),
  Page(
    'اكتب أو اتكلم',
    'اكتب في الكبسولة اللي تحت، أو دوس المايك واتكلم وهو يسمعك ويجاوبك. '
        'والرد بيتقرا بصوت عالي، وتقدر تكتمه في أي وقت.',
    Icons.mic_none,
  ),
  Page(
    'بيفتكرك',
    'بيحفظ اللي تقوله عنه، فمش بتبدأ من الصفر كل مرة. وتقدر تشوف اللي فاكره '
        'وتعدله أو تمسحه.',
    Icons.psychology_outlined,
  ),
];

class Welcome extends StatefulWidget {
  const Welcome({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  final PageController _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  bool get _last => _index == kWelcomePages.length - 1;

  void _next() {
    if (_last) {
      widget.onDone();
      return;
    }
    _pages.nextPage(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Gradient(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: widget.onDone,
                  child: const Text('تخطي'),
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pages,
                  itemCount: kWelcomePages.length,
                  onPageChanged: (int index) => setState(() => _index = index),
                  itemBuilder: (BuildContext context, int index) {
                    final Page page = kWelcomePages[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(page.icon, size: 76, color: Colors.white),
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
                          const SizedBox(height: 14),
                          Text(
                            page.body,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 15,
                              height: 1.7,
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
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _index ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _index ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 26, 32, 26),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _next,
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.primary,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(
                      _last ? 'يلا نتكلم' : 'التالي',
                      style: const TextStyle(fontSize: 16),
                    ),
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

// ---------------------------------------------------------------------------
// شاشة الشات
// ---------------------------------------------------------------------------

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.state, this.api, this.voice});

  final AppState state;
  final ChatApi? api;
  final Voice? voice;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatApi _api = widget.api ?? ChatApi();
  late final Voice _voice = widget.voice ?? DeviceVoice();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _sending = false;
  bool _listening = false;
  bool _learning = false;
  String? _error;
  String? _note;

  AppState get _state => widget.state;
  List<Msg> get _messages => _state.messages;
  bool get _muted => _state.settings.muted;

  @override
  void initState() {
    super.initState();
    if (_state.chat == null) {
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (!mounted) return;
        if (_state.chat == null) _state.startChat();
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    unawaited(_voice.stopListening());
    if (_state.hidden) {
      final AppState state = _state;
      scheduleMicrotask(state.closeHidden);
    }
    super.dispose();
  }

  void _scrollEnd() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  Future<void> _send([String? preset]) async {
    final String text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _error = null;
      _sending = true;
    });
    if (preset == null) _input.clear();
    await _state.addMessage(Msg('user', text, at: DateTime.now()));
    _scrollEnd();
    try {
      final Reply reply = await _api.ask(
        settings: _state.settings,
        messages: _messages,
        memory: _state.memory,
      );
      if (!mounted) return;
      await _state.addMessage(Msg('model', reply.text, at: DateTime.now()));
      if (!mounted) return;
      setState(() {
        _note = reply.note;
        _sending = false;
      });
      _scrollEnd();
      if (!_muted) await _voice.speak(reply.text);
      unawaited(_learn());
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _sending = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'حصلت مشكلة مش متوقعة. جرّب تاني.';
        _sending = false;
      });
    }
  }

  /// بعد كل رد: نسأل الموديل لو فيه حقيقة جديدة عن المستخدم نحفظها.
  Future<void> _learn() async {
    if (_learning || _state.hidden) return;
    if (_messages.length < 4) return;
    _learning = true;
    try {
      final List<String> facts = await _api.facts(
        settings: _state.settings,
        messages: _messages,
      );
      if (facts.isNotEmpty) await _state.mergeFacts(facts);
    } catch (_) {
      // الذاكرة ميزة إضافية: لو فشلت مش بنزعج المستخدم.
    } finally {
      _learning = false;
    }
  }

  Future<void> _mic() async {
    if (_listening) {
      await _voice.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() => _error = null);
    final bool ok = await _voice.startListening((String text, bool isFinal) {
      if (!mounted) return;
      setState(() {
        _input.text = text;
        _input.selection = TextSelection.collapsed(offset: text.length);
      });
      if (isFinal) {
        setState(() => _listening = false);
        unawaited(_send(text));
      }
    });
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _error = 'المايك مش متاح. اتأكد إن التطبيق واخد صلاحية المايك.';
        _listening = false;
      });
      return;
    }
    setState(() => _listening = true);
  }

  Future<void> _toggleMute() async {
    await _state.setMuted(!_muted);
    if (_muted) await _voice.stopSpeaking();
  }

  void _openModels() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => ModelsSheet(state: _state),
    );
  }

  void _openChats() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => ChatsSheet(state: _state),
    );
  }

  void _closeHidden() {
    _state.closeHidden();
    _state.startChat();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (BuildContext context, Widget? child) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Gradient(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 14, 2),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      tooltip: 'المحادثات',
                      visualDensity: VisualDensity.compact,
                      onPressed: _openChats,
                      icon: const Icon(Icons.menu, color: Colors.white70),
                    ),
                    const Text(
                      kName,
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ModelCapsule(
                          label: _state.settings.label,
                          onTap: _openModels,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _muted ? 'شغّل الصوت' : 'اكتم الصوت',
                      onPressed: _toggleMute,
                      icon: Icon(
                        _muted ? Icons.volume_off : Icons.volume_up,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              if (_state.hidden)
                Container(
                  width: double.infinity,
                  color: Colors.white.withValues(alpha: 0.06),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.lock_outline,
                          size: 15, color: Colors.white54),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'شات خفي — مش بيتحفظ ولا بيدخل الذاكرة',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _closeHidden,
                        child: const Text('اقفله'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _messages.isEmpty
                    ? const SizedBox.shrink()
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                        itemCount: _messages.length,
                        itemBuilder: (BuildContext context, int index) =>
                            Bubble(message: _messages[index]),
                      ),
              ),
              if (_sending)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                )
              else if (_note != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _note!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                ),
              Composer(
                controller: _input,
                listening: _listening,
                busy: _sending,
                onSend: () => _send(),
                onMic: _mic,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// كبسولة النموذج اللي فوق.
class ModelCapsule extends StatelessWidget {
  const ModelCapsule({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.auto_awesome, size: 14, color: Colors.white70),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.expand_more, size: 16, color: Colors.white70),
          ],
        ),
      ),
    );
  }
}

/// فقاعة رسالة واحدة.
class Bubble extends StatelessWidget {
  const Bubble({super.key, required this.message});

  final Msg message;

  @override
  Widget build(BuildContext context) {
    final bool mine = message.fromUser;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        decoration: BoxDecoration(
          color: mine
              ? scheme.primary.withValues(alpha: 0.85)
              : Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          message.text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}

/// الكبسولة اللي تحت: كتابة، مايك، وإرسال.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.listening,
    required this.busy,
    required this.onSend,
    required this.onMic,
  });

  final TextEditingController controller;
  final bool listening;
  final bool busy;
  final VoidCallback onSend;
  final VoidCallback onMic;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          children: <Widget>[
            IconButton.filled(
              tooltip: listening ? 'اقفل المايك' : 'اتكلم',
              onPressed: onMic,
              style: IconButton.styleFrom(
                backgroundColor:
                    listening ? scheme.error : scheme.primary.withValues(alpha: 0.9),
              ),
              icon: Icon(
                listening ? Icons.stop : Icons.mic_none,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (String _) => onSend(),
                minLines: 1,
                maxLines: 5,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'اكتب سؤالك…',
                  hintStyle: TextStyle(color: Colors.white38),
                ),
              ),
            ),
            IconButton(
              tooltip: 'ابعت',
              onPressed: busy ? null : onSend,
              icon: Icon(Icons.send, color: busy ? Colors.white24 : Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// قايمة المحادثات
// ---------------------------------------------------------------------------

String formatWhen(DateTime time, {DateTime? now}) {
  final DateTime reference = now ?? DateTime.now();
  String two(int value) => value < 10 ? '0$value' : '$value';
  final String clock = '${two(time.hour)}:${two(time.minute)}';
  final bool today = reference.year == time.year &&
      reference.month == time.month &&
      reference.day == time.day;
  if (today) return 'النهاردة $clock';
  return '${two(time.day)}/${two(time.month)} $clock';
}

class ChatsSheet extends StatelessWidget {
  const ChatsSheet({super.key, required this.state});

  final AppState state;

  Future<void> _confirmDelete(BuildContext context, Chat chat) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('تحذف المحادثة؟'),
        content: Text('متأكد إنك عايز تحذف "${chat.title}"؟ مش هترجع تاني.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('احذف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await state.deleteChat(chat.id);
  }

  @override
  Widget build(BuildContext context) {
    final List<Chat> chats = state.chats;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.add_comment_outlined),
            title: const Text('شات جديد'),
            onTap: () {
              state.startChat();
              Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('شات خفي'),
            subtitle: const Text('مش بيتحفظ ولا بيدخل الذاكرة'),
            onTap: () {
              state.openHidden();
              Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: const Icon(Icons.psychology_outlined),
            title: const Text('ذاكرة Jostarika'),
            subtitle: const Text('اللي المساعد فاكره عنك'),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) => MemoryScreen(state: state),
                ),
              );
            },
          ),
          const Divider(height: 1),
          if (chats.isEmpty)
            const ListTile(
              leading: Icon(Icons.history, color: Colors.white38),
              title: Text('مفيش محادثات محفوظة لسه'),
            ),
          for (final Chat chat in chats)
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: Text(
                chat.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(formatWhen(chat.updatedAt)),
              trailing: IconButton(
                tooltip: 'احذف',
                onPressed: () => _confirmDelete(context, chat),
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
              onTap: () {
                state.openChat(chat.id);
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// شاشة الذاكرة
// ---------------------------------------------------------------------------

class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, required this.state});

  final AppState state;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.state.profile.name);
  late final TextEditingController _notes =
      TextEditingController(text: widget.state.profile.notes.join('\n'));
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  List<String> get _lines => _notes.text
      .split('\n')
      .map((String line) => line.trim())
      .where((String line) => line.isNotEmpty)
      .toList();

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.state.saveProfile(
      Profile(name: _name.text.trim(), notes: _lines),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('الذاكرة اتحفظت.')),
    );
    Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('تمسح الذاكرة؟'),
        content: const Text('هيتشال كل اللي المساعد فاكره عنك. مش هيرجع تاني.'),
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
    if (ok != true) return;
    await widget.state.clearProfile();
    if (!mounted) return;
    _name.clear();
    _notes.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ذاكرة Jostarika')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          const Text(
            'اللي بتكتبه هنا بيتبعت مع كل رسالة، فالمساعد بيفضل فاكرك.',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'اسمك',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _notes,
            minLines: 6,
            maxLines: 14,
            decoration: const InputDecoration(
              labelText: 'سطور عنه',
              hintText: 'سطر لكل حاجة فاكرها عنه',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('احفظ'),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: _clear,
            child: const Text('امسح الذاكرة'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// قايمة النماذج
// ---------------------------------------------------------------------------

class ModelsSheet extends StatelessWidget {
  const ModelsSheet({super.key, required this.state});

  final AppState state;

  Future<void> _confirmDelete(BuildContext context, Model model) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('تحذف النموذج؟'),
        content: Text(
          'هيتشال "${model.title}" من القايمة، والمفتاح بتاعه هيتنسى.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('احذف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await state.deleteModel(model.id);
  }

  @override
  Widget build(BuildContext context) {
    final Settings settings = state.settings;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Text(
              'النماذج',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          ModelRow(
            title: kFreeTitle,
            subtitle: kFreeSubtitle,
            badge: 'مجاني',
            active: settings.usingFree,
            onTap: () async {
              await state.selectModel(kFreeId);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
          for (final Model model in settings.models)
            ModelRow(
              title: model.title,
              subtitle: model.subtitle,
              badge: 'بمفتاح',
              active: model.id == settings.activeId,
              onTap: () async {
                await state.selectModel(model.id);
                if (context.mounted) Navigator.of(context).pop();
              },
              onDelete: () => _confirmDelete(context, model),
            ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.add_circle_outline),
            title: const Text('ضيف نموذج بمفتاح'),
            subtitle: const Text('الاسم، الرابط، اسم الموديل، والمفتاح'),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) =>
                      AddModelScreen(state: state),
                ),
              );
            },
          ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('الرسايل بتمر على سيرفر المزوّد'),
            subtitle: Text(
              'المزوّد المجاني طرف تالت بيشوف رسايلك. متبعتش حاجة خاصة لو مش مرتاح.',
            ),
          ),
        ],
      ),
    );
  }
}

/// صف واحد في قايمة النماذج.
class ModelRow extends StatelessWidget {
  const ModelRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.active,
    required this.onTap,
    this.onDelete,
  });

  final String title;
  final String subtitle;
  final String badge;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ListTile(
      onTap: onTap,
      leading: Icon(
        active ? Icons.check_circle : Icons.radio_button_unchecked,
        color: active ? scheme.primary : Colors.white38,
      ),
      title: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: active ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white24),
            ),
            child: Text(
              badge,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ),
        ],
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: onDelete == null
          ? null
          : IconButton(
              tooltip: 'احذف',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// إضافة نموذج بمفتاح
// ---------------------------------------------------------------------------

class AddModelScreen extends StatefulWidget {
  const AddModelScreen({super.key, required this.state, this.api});

  final AppState state;
  final ChatApi? api;

  @override
  State<AddModelScreen> createState() => _AddModelScreenState();
}

class _AddModelScreenState extends State<AddModelScreen> {
  late final ChatApi _api = widget.api ?? ChatApi();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _url = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final TextEditingController _key = TextEditingController();
  bool _gemini = false;
  bool _showKey = false;
  bool _saving = false;
  bool _testing = false;
  String? _error;
  String? _tested;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  /// بيرجّع رسالة عربي لو فيه حقل ناقص أو غلط.
  String? _check() {
    if (_key.text.trim().isEmpty) return 'اكتب المفتاح.';
    if (_model.text.trim().isEmpty) {
      return 'اكتب اسم الموديل زي ما المزوّد بيطلبه.';
    }
    if (!_gemini) {
      final String url = _url.text.trim();
      if (url.isEmpty) {
        return 'اكتب رابط الـAPI، زي https://api.example.com/v1/chat/completions';
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        return 'الرابط لازم يبدأ بـ http:// أو https://';
      }
    }
    return null;
  }

  Provider _draft() => Provider(
        name: _name.text.trim().isEmpty ? 'نموذجك' : _name.text.trim(),
        url: _gemini ? '' : _url.text.trim(),
        apiKey: _key.text.trim(),
        model: _model.text.trim(),
        kind: _gemini ? 'gemini' : 'openai',
      );

  Future<void> _test() async {
    final String? problem = _check();
    if (problem != null) {
      setState(() {
        _error = problem;
        _tested = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _tested = null;
    });
    try {
      final String reply = await _api.probe(_draft());
      if (!mounted) return;
      setState(() {
        _tested = reply;
        _testing = false;
      });
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _testing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'مقدرتش أختبر النموذج. جرّب تاني.';
        _testing = false;
      });
    }
  }

  Future<void> _save() async {
    final String? problem = _check();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    await widget.state.addModel(
      name: _name.text,
      baseUrl: _gemini ? '' : _url.text,
      model: _model.text,
      apiKey: _key.text,
      kind: _gemini ? 'gemini' : 'openai',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('النموذج اتضاف وبقى هو الشغال.')),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('نموذج بمفتاح')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          SwitchListTile(
            value: _gemini,
            onChanged: (bool value) => setState(() {
              _gemini = value;
              _error = null;
            }),
            title: const Text('ده موديل Gemini'),
            subtitle: const Text(
              'لو مقفول، الرابط لازم يكون API متوافق مع OpenAI.',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'اسم يظهر في القايمة',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!_gemini) ...<Widget>[
            TextField(
              controller: _url,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'رابط الـAPI',
                hintText: 'https://api.example.com/v1/chat/completions',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _model,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: 'اسم الموديل',
              hintText: _gemini ? kGeminiModel : 'gpt-4o-mini',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            textDirection: TextDirection.ltr,
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: 'المفتاح',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _showKey ? 'اخفي المفتاح' : 'ورّي المفتاح',
                onPressed: () => setState(() => _showKey = !_showKey),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              ),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
          ],
          if (_tested != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              'رد النموذج: $_tested',
              style: const TextStyle(color: Colors.greenAccent, fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (_saving || _testing) ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt, size: 18),
                  label: const Text('جرّبه'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('احفظ'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'المفتاح بيتخزن على الجهاز بس، ومش بيتبعت لحد غير المزوّد اللي إنت كتبته.',
            style: TextStyle(fontSize: 12, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}