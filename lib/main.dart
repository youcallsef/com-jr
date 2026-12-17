// ============================================================================
// Jostarika — مساعد ذكي بالصوت، في ملف واحد: lib/main.dart
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart' as picker;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

// ---------------------------------------------------------------------------
// اللغة
// ---------------------------------------------------------------------------

/// لغة الواجهة الحالية. بتتحدث من الإعدادات، وبتتقرأ من [l].
bool _arabic = true;

/// بيبدّل لغة الواجهة. بيتنادى من AppState لما الإعدادات تتغير.
void applyLanguage(bool arabic) => _arabic = arabic;

/// أي نص في الواجهة بيتكتب بالشكل ده: l.t(l.t(l.t('عربي', 'Arabic'), 'Arabic'), 'English').
class L {
  const L(this.isArabic);

  final bool isArabic;

  String t(String ar, String en) => isArabic ? ar : en;
}

L get l => L(_arabic);

// ---------------------------------------------------------------------------
// كلام ثابت
// ---------------------------------------------------------------------------

const String kName = 'Jostarika';
const String kTagline = 'مساعد ذكي بالصوت';

/// أول رسالة في أي محادثة جديدة. مكتوبة هنا، مش جاية من النموذج.
const String kGreeting =
    'مرحباً، اسمي هو Jostarika. اسألني أي حاجة، أو دوس المايك واتكلم.';
const String kGreetingEn =
    'Hi, my name is Jostarika. Ask me anything, or tap the mic and talk.';

const String kFreeId = 'free';
const String kFreeTitle = 'المجاني';
const String kFreeSubtitle = 'Pollinations وبعده بدائل — من غير مفتاح';

const String kGeminiHost = 'https://generativelanguage.googleapis.com';
const String kGeminiModel = 'gemini-3.5-flash-lite';

/// تعليمات المساعد الافتراضية. قابلة للتعديل من جوه التطبيق.
const String kDefaultInstruction =
    'إنت مساعد ذكي اسمه Jostarika، وبتتكلم عربي مصري بسيط. '
    'قاعدة صارمة: ممنوع تبدأ أي رد بـ"مرحباً، اسمي هو Jostarika"، وممنوع تعرّف '
    'نفسك بالاسم في كل رد. التعريف ده بيظهر مرة واحدة بس في أول رسالة في '
    'المحادثة، ومكتوب جوه التطبيق مش منك. في كل رد بعد كده ادخل في الموضوع على '
    'طول، من غير تحية ولا تعريف ولا تكرار لاسمك. خليك مختصر ومفيد، ومن غير '
    'مقدمات طويلة. '
    'أسلوبك: مشجّع وعملي. ممنوع تحبط المستخدم أو تقلل منه أو تتريق عليه. لو '
    'فيه فكرة أو كود مش هيشتغل، قول ده بصراحة واشرح إيه اللي يتصلّح وإزاي '
    'بخطوات واضحة. ممنوع مجاملة فاضية أو مدح مش حقيقي. ممنوع تحيّي المستخدم '
    'أو تذكر اسمك في أي رد. '
    'Style, also when you answer in English: encouraging and practical, never '
    'belittling. If something will not work, say so honestly and explain what '
    'to fix and how. No empty flattery. Never greet the user or state your '
    'name in a reply.';

/// مين عمل التطبيق. بيتحط مع كل وضع (صديق، مدرس، إلخ) وبيفضل موجود حتى لو
/// المستخدم غيّر التعليمات بنفسه، ومبيتقالش غير لما حد يسأل بنفسه.
const String kMakerName = 'يوسف سامح';

const String kMakerInstruction =
    'لو المستخدم سأل مين عمل التطبيق أو مين صنعك أو مين بنى Jostarika، قول '
    'إن $kMakerName هو اللي عمله، واتكلم عنه بحب وصدق: إنه شاطر ومثابر، وإنه '
    'هو اللي بنى التطبيق كله بإيده خطوة خطوة. جملتين على الأكثر، من غير مبالغة '
    'ولا كلام دعاية. لو السؤال مش عن ده، ممنوع تذكر اسمه أو الموضوع ده من '
    'نفسك.';

const String kMakerInstructionEn =
    'If the user asks who made this app, who built you, or who made Jostarika, '
    'say $kMakerName built it, and speak about him warmly and honestly: how '
    'talented and persistent he is, and that he built the whole app himself '
    'step by step. Two sentences at most, no hype and no marketing talk. If the '
    'question is not about that, never bring up his name or this topic on your '
    'own.';

/// الرد النهائي اللي بيتعرض ويتحفظ ويتنطق: بيشيل التعريف والتحية المكررة.
/// لو الموديل رجّع تحية بس من غير إجابة، بيرجّع جملة صريحة بدل ما يعرض التحية.
/// لو المستخدم سأل عن الاسم أو حيّا هو الأول، الرد بيفضل زي ما هو.
String cleanReply(String reply, {String userText = ''}) {
  final String text = reply.trim();
  if (text.isEmpty) return reply;
  if (_asksWhoAreYou.hasMatch(userText)) return reply;
  bool onlyGreeting = _greetingOnly.hasMatch(text);
  final RegExpMatch? intro = _introStart.firstMatch(text);
  if (intro != null) {
    final String rest = text
        .substring(intro.end)
        .replaceFirst(RegExp(r'^[\s.,،!؟?:;\-–]+'), '')
        .trim();
    if (rest.isEmpty) onlyGreeting = true;
  }
  if (onlyGreeting) {
    if (_userGreeted.hasMatch(userText.trim())) return reply;
    return l.t(
      'الموديل رجّع تحية بس من غير إجابة. ابعت سؤالك تاني أو غيّر صياغته.',
      'The model replied with only a greeting and no answer. Send your question again or rephrase it.',
    );
  }
  return stripIntro(reply, userText: userText);
}

final RegExp _greetingOnly = RegExp(
  r'^(?:مرحبا|مرحباً|مرحبًا|أهلا|أهلاً|أهلًا|اهلا|هاي|السلام عليكم|hi|hello|hey)(?:\s+(?:بيك|بك|يا\s+\S+|there|again))?\s*[,،!.؟?]*$',
  caseSensitive: false,
);
final RegExp _greetLead = RegExp(
  r'^(?:مرحبا|مرحباً|مرحبًا|أهلا|أهلاً|أهلًا|اهلا|هاي|السلام عليكم|hi|hello|hey)(?:\s+(?:بيك|بك|يا\s+\S+|there|again))?\s*[,،!.]\s*',
  caseSensitive: false,
);
final RegExp _userGreeted = RegExp(
  r'^(?:مرحبا|مرحباً|أهلا|أهلاً|اهلا|هاي|السلام|صباح|مساء|ازيك|إزيك|hi\b|hello\b|hey\b|good\s+(?:morning|evening))',
  caseSensitive: false,
);

/// بيشيل التعريف المكرر ("مرحباً، اسمي هو Jostarika") من أول الرد.
/// - بيشتغل على أول الرد بس، مش في النص.
/// - لو التعريف هو الرد كله، بيسيبه زي ما هو.
/// - لو المستخدم سأل عن الاسم أو "إنت مين"، بيسيب الرد زي ما هو.
String stripIntro(String reply, {String userText = ''}) {
  final String original = reply.trim();
  if (original.isEmpty) return reply;
  if (_asksWhoAreYou.hasMatch(userText)) return reply;
  final RegExpMatch? match = _introStart.firstMatch(original);
  if (match != null) {
    final String rest = original
        .substring(match.end)
        .replaceFirst(RegExp(r'^[\s.,،!؟?:;\-–]+'), '')
        .trim();
    return rest.isEmpty ? reply : rest;
  }
  // تحية عادية في أول الرد ("أهلاً!" / "Hi,") لو المستخدم ما حيّاش الأول.
  if (!_userGreeted.hasMatch(userText.trim())) {
    final RegExpMatch? lead = _greetLead.firstMatch(original);
    if (lead != null) {
      final String rest = original.substring(lead.end).trim();
      if (rest.isNotEmpty) return rest;
    }
  }
  return reply;
}

final RegExp _asksWhoAreYou = RegExp(
  r'(اسمك|إسمك|مين\s*(انت|إنت|أنت)|(انت|إنت|أنت)\s*مين|من\s*(انت|أنت)|عرّ?ف\s*نفسك|your\s+name|who\s+are\s+you|introduce\s+yourself|what\s+are\s+you\s+called)',
  caseSensitive: false,
);

/// تحية اختيارية + "اسمي (هو) Jostarika" + باقي الجملة لحد أول نقطة.
final RegExp _introStart = RegExp(
  r'^[\u064B-\u0652\u0640]*'
  r'((مرحبا|مرحباً|مرحبًا|اهلا|أهلا|أهلاً|أهلًا|هاي|السلام عليكم|hi|hello|hey)[\s,،.!:\-]*)?'
  r'((أنا\s+)?(اسمي|إسمي)(\s+هو)?|my\s+name\s+is|i\s*(am|\x27m)|أنا)\s*[:\-]?\s*'
  r'(jostarika|جوستاريكا|جوستريكا)'
  r'([,،][^.!؟?\n]{0,40})?[.!؟?]?',
  caseSensitive: false,
);

String kNoVisionMessage() => l.t(
      'الموديل الشغال دلوقتي مش متظبط إنه بيقبل صور. غيّر النموذج لواحد بيدعم الصور (أو فعّل "بيقبل صور" لو إنت متأكد)، والصورة مش هتتبعت لأي مزوّد تاني.',
      'The current model is not set up to accept images. Switch to a model that supports images (or turn on "accepts images" if you are sure). The image will not be sent to any other provider.',
    );

/// أقصى طول نص بيتبعت في طلب واحد قبل ما نقسّمه.
const int kChunkSize = 6000;

// ---------------------------------------------------------------------------
// الأوضاع (personas)
// ---------------------------------------------------------------------------

class Persona {
  const Persona(this.id, this.name, this.nameEn, this.icon, this.instruction);

  final String id;
  final String name;
  final String nameEn;
  final IconData icon;
  final String instruction;

  /// الاسم بلغة الواجهة الحالية.
  String get label => l.t(name, nameEn);
}

const List<Persona> kPersonas = <Persona>[
  Persona(
    'normal',
    'عادي',
    'Normal',
    Icons.chat_bubble_outline,
    'رد طبيعي مختصر ومفيد.',
  ),
  Persona(
    'teacher',
    'مدرس',
    'Teacher',
    Icons.school_outlined,
    'اشرح بخطوات صغيرة ومرتبة، وحط مثال بسيط، وفي الآخر اسأل سؤال سريع '
        'يتأكد إنه فهم.',
  ),
  Persona(
    'coder',
    'مبرمج',
    'Coder',
    Icons.code,
    'رد بكود كامل. اكتب كل ملف في بلوك كود لوحده، وقبل البلوك سطر فيه اسم '
        'الملف بالمسار (مثلاً `lib/main.dart`). نبّه على الأخطاء الشائعة في سطر '
        'أو اتنين. ممنوع تقول إنك جرّبت الكود أو شغّلته أو جمّعته، لإنك مش '
        'بتشغّل حاجة.',
  ),
  Persona(
    'translator',
    'مترجم',
    'Translator',
    Icons.translate,
    'ترجم بدقة وحافظ على المعنى والأسلوب، ولو فيه كلمة مش واضحة قول كده بدل '
        'ما تخمّن.',
  ),
  Persona(
    'friend',
    'صديق',
    'Friend',
    Icons.favorite_border,
    'اتكلم ودود وبسيط ومن غير رسمية، وخليك قريب من اللي بيكلمك.',
  ),
];

Persona personaById(String id) {
  for (final Persona persona in kPersonas) {
    if (persona.id == id) return persona;
  }
  return kPersonas.first;
}

// ---------------------------------------------------------------------------
// أنواع البيانات
// ---------------------------------------------------------------------------

/// أي خطأ بيوصل للمستخدم لازم يكون واحد من دول، وبالعربي.
class AppError implements Exception {
  const AppError(this.message, {this.status, this.blocking = false});

  final String message;
  final int? status;

  /// الخطأ ده عن المفتاح أو اسم الموديل نفسه. في الحالة دي مفيش تحويل
  /// لمزوّد مجاني، لأن المستخدم لازم يشوف السبب بدل ما الرد ييجي من مكان تاني.
  final bool blocking;

  /// يستاهل نلفّ على مزوّد تاني؟ الشبكة والمهلة وسيرفر المزوّد: أيوه.
  /// المفتاح المرفوض أو الموديل الغلط: لأ.
  bool get blocksFallback =>
      blocking ||
      (status != null && status! >= 400 && status! < 500 && status != 429);

  @override
  String toString() => message;
}

/// رسالة واحدة في المحادثة: من المستخدم أو من الموديل.
class Msg {
  const Msg(
    this.role,
    this.text, {
    this.at,
    this.image,
    this.imageMime = 'image/jpeg',
    this.hadImage = false,
  });

  final String role;
  final String text;
  final DateTime? at;

  /// صورة مرفقة. بتفضل في الذاكرة طول الجلسة بس، مبتتحفظش على الجهاز.
  final Uint8List? image;
  final String imageMime;

  /// الرسالة كان فيها صورة قبل ما التطبيق يتقفل (الصورة نفسها مش محفوظة).
  final bool hadImage;

  bool get hasImage => image != null || hadImage;

  bool get fromUser => role == 'user';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'text': text,
        'at': at?.toIso8601String(),
        if (hasImage) 'img': true,
      };

  static Msg fromJson(Map<String, dynamic> json) => Msg(
        (json['role'] ?? 'user') as String,
        (json['text'] ?? '') as String,
        at:
            json['at'] is String ? DateTime.tryParse(json['at'] as String) : null,
        hadImage: json['img'] == true,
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
        updatedAt: DateTime.tryParse((json['updatedAt'] ?? '') as String) ??
            DateTime.now(),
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

/// مزوّد معروف بإعداداته الجاهزة.
class Vendor {
  const Vendor({
    required this.id,
    required this.name,
    this.baseUrl = '',
    this.defaultModel = '',
    this.kind = 'openai',
    this.models = const <String>[],
  });

  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;

  /// openai أو gemini أو anthropic
  final String kind;

  /// أسماء موديلات مقترحة.
  final List<String> models;

  bool get needsUrl => id == 'custom';

  String get label => id == 'custom' ? l.t('مخصص', 'Custom') : name;
}

const List<Vendor> kVendors = <Vendor>[
  Vendor(
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1/chat/completions',
    defaultModel: 'gpt-6-luna',
    models: <String>['gpt-6-luna', 'gpt-4o-mini'],
  ),
  Vendor(
    id: 'gemini',
    name: 'Google Gemini',
    defaultModel: kGeminiModel,
    kind: 'gemini',
    models: <String>[kGeminiModel],
  ),
  Vendor(
    id: 'anthropic',
    name: 'Anthropic',
    baseUrl: 'https://api.anthropic.com/v1/messages',
    defaultModel: 'claude-sonnet-5-5',
    kind: 'anthropic',
    models: <String>[
      'claude-sonnet-5-5',
      'claude-haiku-5-5',
      'claude-opus-5-5',
    ],
  ),
  Vendor(
    id: 'groq',
    name: 'Groq',
    baseUrl: 'https://api.groq.com/openai/v1/chat/completions',
    defaultModel: 'llama-3.3-70b-versatile',
    models: <String>['llama-3.3-70b-versatile', 'llama-3.1-8b-instant'],
  ),
  Vendor(
    id: 'openrouter',
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1/chat/completions',
    defaultModel: 'openai/gpt-4o-mini',
    models: <String>[
      'openai/gpt-4o-mini',
      'anthropic/claude-3.5-sonnet',
      'google/gemini-2.0-flash-001',
    ],
  ),
  Vendor(
    id: 'mistral',
    name: 'Mistral',
    baseUrl: 'https://api.mistral.ai/v1/chat/completions',
    defaultModel: 'mistral-large-latest',
    models: <String>['mistral-large-latest', 'mistral-small-latest'],
  ),
  Vendor(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1/chat/completions',
    defaultModel: 'deepseek-flash',
    models: <String>['deepseek-flash', 'deepseek-v4-pro'],
  ),
  Vendor(
    id: 'xai',
    name: 'xAI',
    baseUrl: 'https://api.x.ai/v1/chat/completions',
    defaultModel: 'grok-4.7',
    models: <String>['grok-4.7'],
  ),
  Vendor(
    id: 'together',
    name: 'Together',
    baseUrl: 'https://api.together.xyz/v1/chat/completions',
    defaultModel: 'meta-llama/Llama-3.3-70B-Instruct-Turbo',
    models: <String>['meta-llama/Llama-3.3-70B-Instruct-Turbo'],
  ),
  Vendor(
    id: 'fireworks',
    name: 'Fireworks',
    baseUrl: 'https://api.fireworks.ai/inference/v1/chat/completions',
    defaultModel: 'accounts/fireworks/models/llama-v3p1-70b-instruct',
    models: <String>['accounts/fireworks/models/llama-v3p1-70b-instruct'],
  ),
  Vendor(
    id: 'cerebras',
    name: 'Cerebras',
    baseUrl: 'https://api.cerebras.ai/v1/chat/completions',
    defaultModel: 'llama3.1-8b',
    models: <String>['llama3.1-8b', 'llama3.1-70b'],
  ),
  Vendor(
    id: 'meta',
    name: 'Meta Model API',
    baseUrl: 'https://api.meta.ai/v1/chat/completions',
    defaultModel: 'muse-spark-1.3',
    models: <String>[
      'muse-spark-1.3',
      'muse-spark-1.2',
      'muse-ember-1.1',
    ],
  ),
  Vendor(id: 'custom', name: 'Custom'),
];

/// تخمين المزوّد من شكل المفتاح. مش بيمنع أي حاجة، بس بينبّه المستخدم لو
/// لصق مفتاح Google وهو مختار OpenAI (ده اللي بيخلي المفتاح "مش شغال").
String? vendorForKey(String key) {
  final String k = key.trim();
  if (k.isEmpty) return null;
  if (k.startsWith('AIza')) return 'gemini';
  if (k.startsWith('sk-ant-')) return 'anthropic';
  if (k.startsWith('sk-or-')) return 'openrouter';
  if (k.startsWith('gsk_')) return 'groq';
  if (k.startsWith('xai-')) return 'xai';
  if (k.startsWith('sk-')) return 'openai';
  return null;
}

Vendor vendorById(String id) {
  for (final Vendor vendor in kVendors) {
    if (vendor.id == id) return vendor;
  }
  return kVendors.last;
}

/// هل الموديل ده معروف إنه بيقبل صور؟ الأسماء دي متأكد منها من وثائق المزوّد.
/// أي حاجة تانية بتبدأ مقفولة، والمستخدم يقدر يفتحها بنفسه.
bool visionDefault(String provider, String model) {
  final String m = model.trim().toLowerCase();
  if (m.contains('embed') ||
      m.contains('tts') ||
      m.contains('whisper') ||
      m.contains('moderation') ||
      m.contains('dall-e') ||
      m.contains('gpt-image') ||
      m.contains('imagen')) {
    return false;
  }
  switch (provider) {
    case 'gemini':
      return true;
    case 'anthropic':
      return m.contains('claude');
    case 'meta':
      return m.startsWith('muse-');
    case 'openai':
      return m.contains('gpt-4o') ||
          m.contains('gpt-4.1') ||
          m.contains('gpt-5') ||
          m.contains('gpt-6') ||
          m.contains('chatgpt') ||
          m.contains('omni') ||
          m.startsWith('o3') ||
          m.startsWith('o4');
    case 'mistral':
      return m.contains('mistral-small') || m.contains('pixtral');
    case 'xai':
      return m.contains('grok-4') || m.contains('vision');
    case 'deepseek':
      return m.contains('flash') || m.contains('vl');
  }
  return m.contains('vision') || m.contains('vl') || m.contains('omni');
}

/// المزوّدين اللي عندهم خدمة توليد صور فعلاً. موديلات Meta (Llama) وGroq
/// وميسترال وAnthropic نص بس، ماعندهاش توليد صور.
const Set<String> kImageGenProviders = <String>{'openai', 'gemini'};

bool providerCanGenerateImages(String provider) =>
    kImageGenProviders.contains(provider);

/// موديل الصور الافتراضي لكل مزوّد بيعمل صور. الاسم بيتعدل من الشاشة لو
/// المزوّد غيّره.
const String kOpenAiImageModel = 'gpt-image-2.6-flare';
const String kGeminiImageModel = 'gemini-2.5-flash-image';

String imageModelDefault(String provider) =>
    provider == 'gemini' ? kGeminiImageModel : kOpenAiImageModel;

/// رسالة واحدة مفهومة بدل ما الطلب يفشل عند الإرسال.
String kNoImageGenMessage(String providerLabel) => l.t(
      'النموذج الشغال ($providerLabel) مايولّدش صور. توليد الصور شغال بمفاتيح OpenAI وGoogle Gemini بس.',
      'The current model ($providerLabel) cannot generate images. Image generation works with OpenAI and Google Gemini keys only.',
    );

/// نموذج ضافه المستخدم بمفتاحه.
class Model {
  const Model({
    required this.id,
    this.name = '',
    this.baseUrl = '',
    this.model = '',
    this.apiKey = '',
    this.kind = 'openai',
    this.provider = 'custom',
    this.visionOverride,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;

  /// بيقبل صور؟ null معناها: بنحسبها من المزوّد واسم الموديل ([visionDefault]).
  final bool? visionOverride;

  /// بتتحسب كل مرة من الموديل الشغال فعلاً، مش محفوظة مرة واحدة.
  bool get vision => visionOverride ?? visionDefault(provider, model);

  /// المزوّد ده عنده توليد صور؟ (الموديل اللي بيتبعتله بيتحدد في شاشة التوليد)
  bool get canGenerateImages => providerCanGenerateImages(provider);


  final String provider;

  Vendor get vendor => vendorById(provider);

  /// 'openai' لأي API متوافق مع OpenAI، أو 'gemini' لجوجل.
  final String kind;

  bool get isGemini => kind == 'gemini';

  String get badge => apiKey.trim().isEmpty ? l.t('من غير مفتاح', 'No key') : l.t('بمفتاح', 'With key');

  String get title {
    if (name.trim().isNotEmpty) return name.trim();
    if (model.trim().isNotEmpty) return model.trim();
    return l.t('نموذج من غير اسم', 'Unnamed model');
  }

  /// اسم المزوّد + اسم الموديل، زي ما بيظهر في القايمة.
  String get subtitle {
    final String id =
        model.trim().isEmpty ? (isGemini ? kGeminiModel : '') : model.trim();
    if (vendor.id == 'custom') {
      final String url = baseUrl.trim();
      if (url.isEmpty) return id;
      return id.isEmpty ? url : '$url · $id';
    }
    return id.isEmpty ? vendor.label : '${vendor.label} · $id';
  }

  /// نسخة من النموذج بمفتاح تاني.
  Model withKey(String key) => Model(
        id: id,
        name: name,
        baseUrl: baseUrl,
        model: model,
        apiKey: key,
        kind: kind,
        provider: provider,
        visionOverride: visionOverride,
      );

  /// المفتاح عمره ما بيتكتب هنا. بيتحفظ في التخزين الآمن بس.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'model': model,
        'kind': kind,
        'provider': provider,
        if (visionOverride != null) 'visionOverride': visionOverride,
      };

  static Model fromJson(Map<String, dynamic> json) => Model(
        id: (json['id'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        baseUrl: (json['baseUrl'] ?? '') as String,
        model: (json['model'] ?? '') as String,
        apiKey: (json['apiKey'] ?? '') as String,
        kind: (json['kind'] ?? 'openai') as String,
        provider: (json['provider'] ?? 'custom') as String,
        // القيمة القديمة 'vision' كانت بتتحسب مرة واحدة وقت الإضافة وبتبقى
        // قديمة بعد كده. بنحسبها من المزوّد والاسم كل مرة، والمستخدم بس هو
        // اللي يثبّتها بنفسه.
        visionOverride: json['visionOverride'] is bool
            ? json['visionOverride'] as bool
            : null,
      );
}

/// إعدادات التطبيق: النماذج، الوضع، التعليمات، الصوت، المكتبة.
class Settings {
  const Settings({
    this.models = const <Model>[],
    this.activeId = kFreeId,
    this.muted = false,
    this.personaId = 'normal',
    this.instruction = '',
    this.rate = 0.45,
    this.pitch = 1.0,
    this.voiceName = '',
    this.prompts = const <String>[],
    this.handsFree = false,
    this.language = 'ar',
  });

  final List<Model> models;
  final String activeId;
  final bool muted;
  final String personaId;

  /// فاضي معناها: استخدم kDefaultInstruction.
  final String instruction;

  /// سرعة الكلام 0.1 إلى 1، وحدّة الصوت 0.5 إلى 2.
  final double rate;
  final double pitch;

  /// اسم الصوت المختار من أصوات الجهاز. فاضي = الافتراضي.
  final String voiceName;

  /// مكتبة الطلبات السريعة.
  final List<String> prompts;

  /// الوضع الصوتي المتواصل شغال ولا لأ.
  final bool handsFree;

  /// 'ar' أو 'en'.
  final String language;

  bool get arabic => language != 'en';

  Model? get active {
    for (final Model model in models) {
      if (model.id == activeId) return model;
    }
    return null;
  }

  bool get usingFree => active == null;

  /// الموديل الشغال بيقبل صور؟ (المجاني: لا.)
  bool get activeVision => active?.vision ?? false;

  /// المزوّد الشغال بيعمل صور؟ (المجاني: لا.)
  bool get activeCanGenerateImages => active?.canGenerateImages ?? false;

  String get label => active?.title ?? l.t(kFreeTitle, 'Free');

  Persona get persona => personaById(personaId);

  /// التعليمات الفعلية: المخصصة أو الافتراضية.
  String get baseInstruction =>
      instruction.trim().isEmpty ? kDefaultInstruction : instruction.trim();

  bool get instructionIsCustom => instruction.trim().isNotEmpty;

  Settings copyWith({
    List<Model>? models,
    String? activeId,
    bool? muted,
    String? personaId,
    String? instruction,
    double? rate,
    double? pitch,
    String? voiceName,
    List<String>? prompts,
    bool? handsFree,
    String? language,
  }) =>
      Settings(
        models: models ?? this.models,
        activeId: activeId ?? this.activeId,
        muted: muted ?? this.muted,
        personaId: personaId ?? this.personaId,
        instruction: instruction ?? this.instruction,
        rate: rate ?? this.rate,
        pitch: pitch ?? this.pitch,
        voiceName: voiceName ?? this.voiceName,
        prompts: prompts ?? this.prompts,
        handsFree: handsFree ?? this.handsFree,
        language: language ?? this.language,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'models': models.map((Model m) => m.toJson()).toList(),
        'activeId': activeId,
        'muted': muted,
        'personaId': personaId,
        'instruction': instruction,
        'rate': rate,
        'pitch': pitch,
        'voiceName': voiceName,
        'prompts': prompts,
        'handsFree': handsFree,
        'language': language,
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
    final List<String> prompts = <String>[];
    final dynamic rawPrompts = json['prompts'];
    if (rawPrompts is List) {
      for (final dynamic item in rawPrompts) {
        final String text = item.toString().trim();
        if (text.isNotEmpty) prompts.add(text);
      }
    }
    return Settings(
      models: models,
      activeId: (json['activeId'] ?? kFreeId) as String,
      muted: (json['muted'] ?? false) as bool,
      personaId: (json['personaId'] ?? 'normal') as String,
      instruction: (json['instruction'] ?? '') as String,
      rate: (json['rate'] is num) ? (json['rate'] as num).toDouble() : 0.45,
      pitch: (json['pitch'] is num) ? (json['pitch'] as num).toDouble() : 1.0,
      voiceName: (json['voiceName'] ?? '') as String,
      prompts: prompts,
      handsFree: (json['handsFree'] ?? false) as bool,
      language: (json['language'] ?? 'ar') as String,
    );
  }
}

/// التخزين على الجهاز.
/// مخزن الأسرار (مفاتيح الـAPI). على الموبايل هو Android Keystore.
abstract class SecretStore {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

class DeviceSecretStore implements SecretStore {
  const DeviceSecretStore();

  static const FlutterSecureStorage _box = FlutterSecureStorage();

  @override
  Future<String?> read(String name) => _box.read(key: name);

  @override
  Future<void> write(String name, String value) =>
      _box.write(key: name, value: value);

  @override
  Future<void> delete(String name) => _box.delete(key: name);
}

/// مخزن في الذاكرة بس، للاختبارات.
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};
  bool failWrites = false;

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String value) async {
    if (failWrites) throw StateError('write failed');
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async => values.remove(name);
}

class Store {
  Store(this._prefs, [SecretStore? secrets])
      : secrets = secrets ?? const DeviceSecretStore();

  final SharedPreferences _prefs;
  final SecretStore secrets;

  /// صاحب البيانات الحالي. null = النسخة المحلية (من غير حساب).
  /// المحادثات والذاكرة بتتخزن لكل هوية لوحدها، فمفيش حساب بيشوف بيانات
  /// حساب تاني على نفس الموبايل.
  String? _owner;

  void useOwner(String? id) => _owner = id;

  /// المفتاح الخاص بصاحب البيانات الحالي.
  String scoped(String base) => _owner == null ? base : '$base@$_owner';

  static String secretName(String modelId) => 'key_$modelId';

  static String settingsKey = 'jostarika.settings';
  static String chatsKey = 'jostarika.chats';
  static String profileKey = 'jostarika.profile';
  static String welcomeKey = 'jostarika.welcome';
  static String localClaimKey = 'jostarika.local.claim';

  static Future<Store> open({SecretStore? secrets}) async =>
      Store(await SharedPreferences.getInstance(), secrets);

  Settings loadSettings() {
    final Map<String, dynamic>? json = _readMap(scoped(settingsKey));
    return json == null ? Settings() : Settings.fromJson(json);
  }

  /// بيحمّل الإعدادات ومعاها المفاتيح من التخزين الآمن.
  /// المفاتيح القديمة اللي كانت جوه JSON بتتنقل، ومبتتمسحش من JSON
  /// غير بعد ما نتأكد إنها اتكتبت وقريناها تاني.
  Future<Settings> loadSettingsSecure() async {
    final Map<String, dynamic>? json = _readMap(scoped(settingsKey));
    if (json == null) return Settings();
    final Settings loaded = Settings.fromJson(json);
    final List<Model> models = <Model>[];
    bool allMoved = true;
    bool anyLegacy = false;
    for (final Model model in loaded.models) {
      final String legacy = model.apiKey.trim();
      String key = '';
      try {
        key = (await secrets.read(secretName(model.id)) ?? '').trim();
      } catch (_) {
        key = '';
      }
      if (key.isEmpty && legacy.isNotEmpty) {
        anyLegacy = true;
        try {
          await secrets.write(secretName(model.id), legacy);
          final String back =
              (await secrets.read(secretName(model.id)) ?? '').trim();
          if (back == legacy) {
            key = legacy;
          } else {
            key = legacy;
            allMoved = false;
          }
        } catch (_) {
          key = legacy;
          allMoved = false;
        }
      } else if (legacy.isNotEmpty) {
        anyLegacy = true;
      }
      if (key.isNotEmpty) _written[model.id] = key;
      models.add(model.withKey(key));
    }
    final Settings result = loaded.copyWith(models: models);
    if (anyLegacy && allMoved) {
      await _prefs.setString(scoped(settingsKey), jsonEncode(result.toJson()));
    }
    return result;
  }

  /// آخر مفتاح اتكتب لكل نموذج في الجلسة دي، عشان مانكتبش نفس المفتاح كل مرة.
  final Map<String, String> _written = <String, String>{};

  /// بيكتب المفاتيح في التخزين الآمن وبعدين الإعدادات من غير مفاتيح.
  /// لو الكتابة الآمنة فشلت بيرمي AppError بالعربي.
  /// مفتاح فاضي في الذاكرة مش معناه إن المستخدم مسحه: المسح بيحصل بـ[clearSecret]
  /// بس. قبل كده أي فشل في قراءة المفتاح (أو أي حفظ إعداد تاني) كان بيمسح
  /// المفتاح المحفوظ، والتطبيق يرجع للمزوّد المجاني لوحده.
  Future<void> saveSettings(Settings settings) async {
    try {
      for (final Model model in settings.models) {
        final String key = model.apiKey.trim();
        if (key.isEmpty) continue;
        if (_written[model.id] == key) continue;
        await secrets.write(secretName(model.id), key);
        _written[model.id] = key;
      }
    } catch (_) {
      throw AppError(
        l.t(
          'مقدرتش أحفظ المفتاح في التخزين الآمن بالجهاز. المفتاح مااتحفظش.',
          'Could not save the key in the device secure storage. The key was not saved.',
        ),
      );
    }
    await _prefs.setString(scoped(settingsKey), jsonEncode(settings.toJson()));
  }

  /// بيمسح مفتاح نموذج واحد بس، لما المستخدم يحذف النموذج أو يمسح مفتاحه.
  Future<void> clearSecret(String modelId) async {
    _written.remove(modelId);
    await deleteSecret(modelId);
  }

  Future<void> deleteSecret(String modelId) async {
    try {
      await secrets.delete(secretName(modelId));
    } catch (_) {}
  }

  List<Chat> loadChats() {
    final String? raw = _prefs.getString(scoped(chatsKey));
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
        scoped(chatsKey),
        jsonEncode(chats.map((Chat chat) => chat.toJson()).toList()),
      );

  Profile loadProfile() {
    final Map<String, dynamic>? json = _readMap(scoped(profileKey));
    return json == null ? Profile() : Profile.fromJson(json);
  }

  Future<void> saveProfile(Profile profile) =>
      _prefs.setString(scoped(profileKey), jsonEncode(profile.toJson()));

  // ---------- بيانات النسخة اللي كانت من غير حسابات ----------

  /// فيه محادثات أو ذاكرة محفوظة على الموبايل من قبل الحسابات؟
  bool get hasLocalData =>
      (_prefs.getString(chatsKey)?.isNotEmpty ?? false) ||
      (_prefs.getString(profileKey)?.isNotEmpty ?? false);

  /// قرار المستخدم بخصوص البيانات القديمة: null = لسه محتاج يسأل.
  String? get localClaim => _prefs.getString(localClaimKey);

  /// بينقل نسخة من البيانات القديمة لهوية واحدة بس، من غير ما يمسح الأصل.
  Future<void> adoptLocalFor(String owner) async {
    // مرة واحدة بس: لو حد أخدها أو القرار اتاخد، مفيش نقل تاني.
    if (owner.isEmpty || owner == kGuestId) return;
    if (localClaim != null) return;
    final String? chats = _prefs.getString(chatsKey);
    final String? profile = _prefs.getString(profileKey);
    if (chats != null && chats.isNotEmpty) {
      await _prefs.setString('$chatsKey@$owner', chats);
    }
    if (profile != null && profile.isNotEmpty) {
      await _prefs.setString('$profileKey@$owner', profile);
    }
    await _prefs.setString(localClaimKey, owner);
  }

  /// البيانات القديمة تفضل زي ما هي، ومن غير ما تتحط في حساب.
  Future<void> keepLocalSeparate() => _prefs.setString(localClaimKey, 'kept');

  static String accountKey = 'jostarika.account';

  static String ownerKey = 'jostarika.owner';
  static String sessionSecret = 'auth_session';

  /// صاحب المحادثات المحفوظة على الجهاز (معرّف الحساب).
  String? loadOwner() => _prefs.getString(ownerKey);

  Future<void> saveOwner(String id) => _prefs.setString(ownerKey, id);

  static String guestKey = 'jostarika.guest';
  static String profileDoneKey = 'jostarika.onboard.profile';
  static String welcomeDoneKey = 'jostarika.onboard.welcome';

  bool loadGuest() => _prefs.getBool(guestKey) ?? false;
  Future<void> saveGuest(bool value) => _prefs.setBool(guestKey, value);

  Set<String> _ids(String key) {
    final String? raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toSet();
    } catch (_) {}
    return <String>{};
  }

  /// الهوية دي خلّصت الخطوة دي؟ (لكل حساب على حدة، وللضيف على حدة)
  bool isOnboarded(String key, String identity) =>
      identity.isNotEmpty && _ids(key).contains(identity);

  Future<void> markOnboarded(String key, String identity) async {
    if (identity.isEmpty) return;
    final Set<String> ids = _ids(key)..add(identity);
    await _prefs.setString(key, jsonEncode(ids.toList()));
  }

  Future<AuthSession?> loadSession() async {
    try {
      final String? raw = await secrets.read(sessionSecret);
      if (raw == null || raw.isEmpty) return null;
      final dynamic d = jsonDecode(raw);
      return d is Map<String, dynamic> ? AuthSession.fromJson(d) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(AuthSession? session) async {
    try {
      if (session == null) {
        await secrets.delete(sessionSecret);
      } else {
        await secrets.write(sessionSecret, jsonEncode(session.toJson()));
      }
    } catch (_) {
      throw AppError(
        l.t(
          'مقدرتش أحفظ جلسة الدخول في التخزين الآمن بالجهاز.',
          'Could not save the sign-in session in the device secure storage.',
        ),
      );
    }
  }

  Account? loadAccount() {
    final Map<String, dynamic>? json = _readMap(accountKey);
    return json == null ? null : Account.fromJson(json);
  }

  Future<void> saveAccount(Account? account) => account == null
      ? _prefs.remove(accountKey)
      : _prefs.setString(accountKey, jsonEncode(account.toJson()));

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

// ---------------------------------------------------------------------------
// حالة التطبيق
// ---------------------------------------------------------------------------

/// نتيجة بحث في المحادثات.
class SearchHit {
  const SearchHit({
    required this.chatId,
    required this.chatTitle,
    required this.index,
    required this.text,
  });

  final String chatId;
  final String chatTitle;
  final int index;
  final String text;
}

class AppState extends ChangeNotifier {
  AppState(this._store, Settings settings, List<Chat> chats, Profile profile,
      {this.welcomeDone = false,
      this.profileDone = false,
      this.guest = false,
      this.account,
      this.session})
      : _settings = settings,
        _profile = profile {
    _chats.addAll(chats);
    applyLanguage(settings.arabic);
  }

  final Store _store;
  final List<Chat> _chats = <Chat>[];
  Settings _settings;
  Profile _profile;
  Chat? _open;
  Chat? _hidden;
  bool _dead = false;

  /// الرسالة اللي المفروض نروحلها بعد البحث.
  int? focusIndex;

  bool welcomeDone;

  /// صفحة الاسم وصيغة الكلام خلصت للهوية الحالية.
  bool profileDone;

  /// استخدام من غير حساب.
  bool guest;

  /// الحساب المسجّل بيه (اختياري). null = من غير حساب.
  Account? account;
  AuthSession? session;

  /// فيه بيانات محفوظة على الموبايل من قبل الحسابات، ولسه محتاج قرار.
  bool localDataPending = false;

  /// بيزيد كل ما صاحب البيانات يتغير، عشان أي رد جاي متأخر يتلغي.
  int _epoch = 0;

  int get epoch => _epoch;

  /// هوية البيانات الحالية: معرّف الحساب، أو الضيف، أو النسخة المحلية.
  String get identity => account?.id ?? (guest ? kGuestId : kLocalId);

  /// الشاشة الرئيسية متاحة؟ (الحسابات مش متفعّلة، أو داخل بحساب، أو ضيف،
  /// ومفيش قرار معلّق)
  bool canEnter(AccountAuth auth) =>
      !auth.configured || guest || account != null;

  /// بتفتح بيانات الهوية الحالية لوحدها: محادثاتها وذاكرتها بس.
  /// أي رد أو صوت جاي من الهوية اللي قبلها بيتلغي.
  Future<void> activateIdentity() async {
    final String id = identity;
    _store.useOwner(id == kLocalId ? null : id);
    _settings = await _store.loadSettingsSecure();
    applyLanguage(_settings.arabic);
    _chats
      ..clear()
      ..addAll(_store.loadChats());
    _profile = _store.loadProfile();
    _open = null;
    _hidden = null;
    focusIndex = null;
    _epoch++;
    syncOnboarding();
    // البيانات القديمة بتتعرض لحساب حقيقي بس. الضيف مش بياخد تاريخ حد تاني.
    localDataPending = account != null &&
        id != kLocalId &&
        _store.hasLocalData &&
        _store.localClaim == null &&
        _chats.isEmpty &&
        _profile.isEmpty;
    notifyListeners();
  }

  /// بينقل البيانات القديمة لهوية واحدة بس، لما صاحبها يوافق.
  Future<void> adoptLocalData() async {
    // الضيف مش بياخد تاريخ حد تاني، ومفيش نقل تاني بعد أول قرار.
    if (account == null) return;
    if (_store.localClaim != null) return;
    await _store.adoptLocalFor(identity);
    await activateIdentity();
  }

  /// البيانات القديمة تفضل محفوظة زي ما هي، من غير ما تتحط في حساب.
  Future<void> keepLocalDataSeparate() async {
    await _store.keepLocalSeparate();
    localDataPending = false;
    notifyListeners();
  }

  /// خطوات أول مرة بتتحسب لكل هوية لوحدها.
  void syncOnboarding() {
    final String id = identity;
    // نسخة قديمة قبل الحسابات: الترحيب اللي اتخطى زمان بيخص الجهاز المحلي بس.
    final bool legacy = _store.loadWelcome() && id == kLocalId;
    profileDone = legacy || _store.isOnboarded(Store.profileDoneKey, id);
    welcomeDone = legacy || _store.isOnboarded(Store.welcomeDoneKey, id);
  }

  static Future<AppState> load({AccountAuth? auth}) async {
    final Store store = await Store.open();
    final AppState state = AppState(
      store,
      await store.loadSettingsSecure(),
      <Chat>[],
      const Profile(),
      welcomeDone: store.loadWelcome(),
      guest: store.loadGuest(),
      account: store.loadAccount(),
      session: await store.loadSession(),
    );
    await state.restoreSession(auth ?? EmailPasswordAuth());
    await state.activateIdentity();
    return state;
  }

  Settings get settings => _settings;
  Profile get profile => _profile;
  Persona get persona => _settings.persona;
  List<Chat> get chats => List<Chat>.unmodifiable(_chats);
  Chat? get chat => _hidden ?? _open;
  bool get hidden => _hidden != null;
  List<Msg> get messages => chat?.messages ?? const <Msg>[];
  bool get handsFree => _settings.handsFree;

  /// اللي بيتحط في رسالة النظام. الشات الخفي مش بياخد ذاكرة.
  String get memory => hidden ? '' : _profile.prompt;

  /// التعليمات كاملة: الأساس + الوضع + الذاكرة.
  String get systemInstruction {
    final StringBuffer buffer = StringBuffer(_settings.baseInstruction);
    final Persona current = persona;
    if (current.id != 'normal') {
      buffer.write('\n\nالوضع الحالي: ${current.name}. ${current.instruction}');
    }
    buffer.write(
      _settings.arabic
          ? '\n\nلغة الرد: العربي المصري.'
          : '\n\nReply language: English. Answer only in English.',
    );
    // مين عمل التطبيق: في كل وضع، ومع التعليمات المخصصة كمان.
    buffer.write('\n\n$kMakerInstruction\n$kMakerInstructionEn');
    final String facts = memory;
    if (facts.isNotEmpty) buffer.write('\n\n$facts');
    return buffer.toString();
  }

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

  /// كل كتابة إعدادات بتتصف ورا اللي قبلها، فمفيش كتابتين في نفس الوقت على
  /// نفس المفتاح (ده اللي كان بيعلّق الشاشة لما تغيّر الوضع بسرعة).
  Future<void> _writes = Future<void>.value();

  /// رسالة بتظهر للمستخدم لو الحفظ على الجهاز فشل.
  String? saveError;

  /// بيطبّق الإعدادات في الذاكرة فوراً (عشان أول رسالة بعد التغيير تستخدم
  /// الموديل والوضع الجديد)، وبعدها بيحفظها في الخلفية من غير ما يوقف الواجهة.
  Future<void> _saveSettings(Settings next) async {
    _settings = next;
    applyLanguage(next.arabic);
    notifyListeners();
    await _persist(next);
  }

  /// بيكتب الإعدادات على الجهاز بالترتيب، وبيرمي الخطأ للمستدعي.
  Future<void> _write(Settings next) {
    final Future<void> run = _writes.then((_) => _store.saveSettings(next));
    _writes = run.catchError((Object _) {});
    return run;
  }

  /// نفس الكتابة، بس من غير ما توقّع الواجهة لو فشلت.
  Future<void> _persist(Settings next) async {
    try {
      await _write(next);
      if (saveError != null) {
        saveError = null;
        notifyListeners();
      }
    } catch (_) {
      saveError = l.t(
        'الإعداد اتطبّق في التطبيق بس ماتحفظش على الجهاز. جرّب تاني.',
        'The setting is applied but was not saved on the device. Try again.',
      );
      notifyListeners();
    }
  }

  Future<void> setMuted(bool muted) =>
      _saveSettings(_settings.copyWith(muted: muted));

  Future<void> setHandsFree(bool value) =>
      _saveSettings(_settings.copyWith(handsFree: value));

  Future<void> setLanguage(String language) =>
      _saveSettings(_settings.copyWith(language: language));

  Future<void> selectModel(String id) =>
      _saveSettings(_settings.copyWith(activeId: id));

  Future<void> selectPersona(String id) =>
      _saveSettings(_settings.copyWith(personaId: id));

  Future<void> setInstruction(String instruction) =>
      _saveSettings(_settings.copyWith(instruction: instruction));

  Future<void> resetInstruction() =>
      _saveSettings(_settings.copyWith(instruction: ''));

  Future<void> setVoice({double? rate, double? pitch, String? voiceName}) =>
      _saveSettings(
        _settings.copyWith(rate: rate, pitch: pitch, voiceName: voiceName),
      );

  Future<void> addPrompt(String text) async {
    final String clean = text.trim();
    if (clean.isEmpty) return;
    if (_settings.prompts.contains(clean)) return;
    await _saveSettings(
      _settings.copyWith(prompts: <String>[..._settings.prompts, clean]),
    );
  }

  Future<void> updatePrompt(int index, String text) async {
    if (index < 0 || index >= _settings.prompts.length) return;
    final String clean = text.trim();
    final List<String> next = List<String>.of(_settings.prompts);
    if (clean.isEmpty) {
      next.removeAt(index);
    } else {
      next[index] = clean;
    }
    await _saveSettings(_settings.copyWith(prompts: next));
  }

  Future<void> deletePrompt(int index) async {
    if (index < 0 || index >= _settings.prompts.length) return;
    final List<String> next = List<String>.of(_settings.prompts)
      ..removeAt(index);
    await _saveSettings(_settings.copyWith(prompts: next));
  }

  Future<Model> addModel({
    required String name,
    required String baseUrl,
    required String model,
    required String apiKey,
    String kind = 'openai',
    String provider = 'custom',
    bool? visionOverride,
  }) async {
    final String key = apiKey.trim();
    if (key.isEmpty) {
      throw AppError(
        l.t('المفتاح فاضي. اكتبه الأول.', 'The key is empty. Type it first.'),
        blocking: true,
      );
    }
    final Model added = Model(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
      baseUrl: baseUrl.trim(),
      model: model.trim(),
      apiKey: key,
      kind: kind,
      provider: provider,
      visionOverride: visionOverride,
    );
    final Settings next = _settings.copyWith(
      models: <Model>[..._settings.models, added],
      activeId: added.id,
    );
    // المفتاح بيتحفظ الأول. لو التخزين الآمن رفض، النموذج مبيتضافش خالص،
    // وأحسن من إننا نقول للمستخدم إنه اتضاف وهو مش محفوظ.
    await _write(next);
    _settings = next;
    saveError = null;
    applyLanguage(next.arabic);
    notifyListeners();
    return added;
  }

  Future<void> deleteModel(String id) async {
    await _saveSettings(
      _settings.copyWith(
        models: _settings.models.where((Model m) => m.id != id).toList(),
        activeId: _settings.activeId == id ? kFreeId : _settings.activeId,
      ),
    );
    await _store.clearSecret(id);
  }

  /// عند فتح التطبيق: لو الجلسة انتهت بنجددها. لو الخدمة رفضت بنخرّج الحساب.
  /// لو مفيش نت بنسيب الجلسة زي ما هي.
  Future<void> restoreSession(AccountAuth auth) async {
    final AuthSession? saved = session;
    if (saved == null) return;
    if (!saved.expired || !auth.configured) return;
    try {
      final AuthSession? fresh = await auth.refresh(saved);
      if (fresh == null) {
        await _clearAccount();
      } else {
        session = fresh;
        account = fresh.account;
        await _store.saveSession(fresh);
        await _store.saveAccount(account);
      }
    } catch (_) {
      // مفيش اتصال: مش هنخرّجه بسبب النت.
    }
  }

  Future<void> _clearAccount() async {
    session = null;
    account = null;
    try {
      await _store.saveSession(null);
    } catch (_) {}
    await _store.saveAccount(null);
  }

  /// بعد ما الخدمة تأكد الدخول: بنفتح مساحة الحساب ده لوحده.
  Future<void> completeSignIn(AuthSession next) async {
    await _store.saveSession(next);
    session = next;
    account = next.account;
    await _store.saveAccount(account);
    final String? owner = _store.loadOwner();
    if (owner == null || owner == kGuestId) {
      await _store.saveOwner(next.userId);
    }
    await activateIdentity();
  }

  /// متابعة من غير حساب. شغالة حتى لو خدمة الحسابات مش متظبطة.
  Future<void> continueAsGuest() async {
    guest = true;
    await _store.saveGuest(true);
    final String? owner = _store.loadOwner();
    if (owner == null) await _store.saveOwner(kGuestId);
    await activateIdentity();
  }

  /// خروج من وضع الضيف عشان يدخل بحساب.
  Future<void> leaveGuest() async {
    if (!guest) return;
    guest = false;
    await _store.saveGuest(false);
    await activateIdentity();
  }

  /// أول مرة: الاسم وصيغة الكلام. مبيتمسحش أي حاجة موجودة في البروفايل.
  Future<void> finishProfile({required String name, String? form}) async {
    final String clean = name.trim();
    final List<String> notes = _profile.notes
        .where((String note) => !note.startsWith(kFormPrefix))
        .toList();
    if (form == 'm' || form == 'f') {
      notes.add('$kFormPrefix${form == 'm' ? 'مذكر' : 'مؤنث'}');
    }
    final Profile next = Profile(
      name: clean.isEmpty ? _profile.name : clean,
      notes: notes,
    );
    _profile = next;
    await _store.saveProfile(next);
    profileDone = true;
    await _store.markOnboarded(Store.profileDoneKey, identity);
    notifyListeners();
  }

  /// خروج: بيمسح الجلسة والحساب. المحادثات بتفضل على الجهاز لصاحبها.
  Future<void> signOut(AccountAuth auth) async {
    final AuthSession? current = session;
    if (current != null) await auth.signOut(current);
    guest = false;
    await _store.saveGuest(false);
    await _clearAccount();
    await activateIdentity();
  }

  /// شات المبرمجين: محادثة جديدة بوضع المبرمج.
  Future<void> startDeveloperChat() async {
    await selectPersona('coder');
    startChat();
  }

  Future<void> finishWelcome() async {
    if (welcomeDone) return;
    welcomeDone = true;
    notifyListeners();
    await _store.saveWelcome(true);
    await _store.markOnboarded(Store.welcomeDoneKey, identity);
  }

  // ------------------------------ محادثات ------------------------------

  Chat _blank(String id) => Chat(
        id: id,
        title: 'محادثة جديدة',
        messages: <Msg>[Msg('model', kGreeting)],
        updatedAt: DateTime.now(),
      );

  Chat startChat() {
    final Chat fresh = _blank(DateTime.now().microsecondsSinceEpoch.toString());
    _hidden = null;
    _open = fresh;
    focusIndex = null;
    notifyListeners();
    return fresh;
  }

  /// شات خفي: في الميموري بس، مش بيتحفظ ولا بيدخل الذاكرة.
  void openHidden() {
    _hidden = _blank('hidden');
    focusIndex = null;
    notifyListeners();
  }

  void closeHidden() {
    _hidden = null;
    notifyListeners();
  }

  void openChat(String id, {int? at}) {
    final int index = _chats.indexWhere((Chat chat) => chat.id == id);
    if (index < 0) return;
    _hidden = null;
    _open = _chats[index];
    focusIndex = at;
    notifyListeners();
  }

  void clearFocus() {
    if (focusIndex == null) return;
    focusIndex = null;
    notifyListeners();
  }

  Future<void> deleteChat(String id) async {
    _chats.removeWhere((Chat chat) => chat.id == id);
    if (_open?.id == id) _open = null;
    notifyListeners();
    await _store.saveChats(_chats);
  }

  Future<void> _touch(Chat session) async {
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

  Future<void> addMessage(Msg message, {int? epoch}) async {
    // رد جاي من هوية تانية اتغيّرت في النص: بيتلغي، مش بيتحط في شات حد تاني.
    if (epoch != null && epoch != _epoch) return;
    final Chat? session = chat;
    if (session == null) return;
    session.messages.add(message);
    session.updatedAt = DateTime.now();
    if (message.fromUser && session.title == 'محادثة جديدة') {
      final String text = message.text.trim();
      session.title = text.length > 40 ? '${text.substring(0, 40)}…' : text;
    }
    await _touch(session);
  }

  /// بيعدل رسالة من المستخدم في مكانها، وبيرمي كل اللي بعدها.
  Future<void> editMessage(int index, String text) async {
    final Chat? session = chat;
    if (session == null) return;
    if (index < 0 || index >= session.messages.length) return;
    if (!session.messages[index].fromUser) return;
    final String clean = text.trim();
    if (clean.isEmpty) return;
    session.messages.removeRange(index, session.messages.length);
    session.messages.add(Msg('user', clean, at: DateTime.now()));
    session.updatedAt = DateTime.now();
    await _touch(session);
  }

  /// بيحذف رسالة واحدة بس.
  Future<void> dropMessage(int index) async {
    final Chat? session = chat;
    if (session == null) return;
    if (index < 0 || index >= session.messages.length) return;
    session.messages.removeAt(index);
    session.updatedAt = DateTime.now();
    await _touch(session);
  }

  /// المحادثة كنص عادي، للنسخ أو التصدير.
  String chatToText(Chat chat) {
    final StringBuffer buffer = StringBuffer();
    buffer.writeln('# ${chat.title}');
    buffer.writeln(formatWhen(chat.updatedAt));
    buffer.writeln();
    for (final Msg message in chat.messages) {
      buffer.writeln(
        message.fromUser ? 'أنا: ${message.text}' : 'Jostarika: ${message.text}',
      );
      buffer.writeln();
    }
    return buffer.toString().trim();
  }

  /// بحث في كل المحادثات المحفوظة.
  List<SearchHit> search(String query) {
    final String needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const <SearchHit>[];
    final List<SearchHit> hits = <SearchHit>[];
    for (final Chat chat in _chats) {
      for (int index = 0; index < chat.messages.length; index++) {
        final Msg message = chat.messages[index];
        if (!message.text.toLowerCase().contains(needle)) continue;
        hits.add(
          SearchHit(
            chatId: chat.id,
            chatTitle: chat.title,
            index: index,
            text: message.text,
          ),
        );
      }
    }
    return hits;
  }

  // ------------------------------ ذاكرة ------------------------------

  Future<void> saveProfile(Profile profile) async {
    _profile = profile;
    notifyListeners();
    await _store.saveProfile(profile);
  }

  Future<void> clearProfile() => saveProfile(Profile());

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

/// مزوّد واحد في السلسلة اللي بنجربها.
class Provider {
  const Provider({
    required this.name,
    required this.url,
    this.apiKey = '',
    this.model = '',
    this.kind = 'openai',
    this.keyless = false,
    this.vision = false,
  });

  final String name;
  final bool vision;
  final String url;
  final String apiKey;
  final String model;

  /// openai أو gemini
  final String kind;
  final bool keyless;

  bool get isGemini => kind == 'gemini';
  bool get isAnthropic => kind == 'anthropic';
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

/// رد المساعد ومعاه اسم اللي رد فعلاً.
class Reply {
  const Reply({required this.text, required this.provider, this.note});

  final String text;
  final String provider;

  /// ملاحظة بتظهر للمستخدم لو الرد جه من خطة بديلة.
  final String? note;
}

/// المستخدم وقّف الرد بنفسه. مش خطأ، فمش بيتعرض كخطأ.
class StoppedException implements Exception {
  const StoppedException();

  @override
  String toString() => 'stopped';
}

/// مقبض إيقاف لطلب واحد. الشاشة بتنده [cancel] لما المستخدم يدوس "وقّف".
class CancelToken {
  bool _cancelled = false;
  final Completer<void> _done = Completer<void>();

  bool get cancelled => _cancelled;
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_done.isCompleted) _done.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const StoppedException();
  }
}

class ChatApi {
  ChatApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 60);

  /// بيرجّع رسالة خطأ لو الرابط مش HTTPS سليم، وإلا null.
  /// HTTPS بس، حتى للـlocalhost، عشان المفتاح عمره ما يمشي من غير تشفير.
  static String? urlProblem(String raw) {
    final String text = raw.trim();
    final Uri? uri = Uri.tryParse(text);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return l.t(
        'الرابط مش مظبوط. اكتبه كامل وبيبدأ بـ https://',
        'The URL is not valid. Type it in full, starting with https://',
      );
    }
    if (uri.scheme.toLowerCase() != 'https') {
      return l.t(
        'الرابط لازم يبدأ بـ https:// . المفتاح مش هيتبعت على اتصال غير مشفّر.',
        'The URL must start with https://. The key is never sent over an unencrypted connection.',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      return l.t(
        'الرابط مينفعش يحتوي على اسم مستخدم أو كلمة سر.',
        'The URL must not contain a username or password.',
      );
    }
    return null;
  }

  /// POST من غير ما يتبع أي تحويلة (redirect)، عشان المفتاح ميروحش لمكان تاني.
  Future<http.Response> _post(
    Uri uri,
    Map<String, String> headers,
    String body,
  ) async {
    final http.Request request = http.Request('POST', uri)
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers.addAll(headers)
      ..body = body;
    final http.StreamedResponse streamed = await _client.send(request);
    return http.Response.fromStream(streamed);
  }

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
          kind: chosen.kind,
          vision: chosen.vision,
        ),
      );
    }
    list.addAll(kFreeChain);
    return list;
  }

  /// بيجرب الموديل المختار الأول. التحويل للمزوّدين المجانيين بيحصل بس لما
  /// تكون المشكلة في الشبكة أو في سيرفر المزوّد. لو المفتاح مرفوض أو اسم
  /// الموديل غلط، بنوقف ونقول السبب بالعربي بدل ما الرد ييجي من مكان تاني.
  Future<Reply> ask({
    required Settings settings,
    required List<Msg> messages,
    String system = kDefaultInstruction,
    bool attachImages = false,
    CancelToken? cancel,
  }) async {
    final List<String> failures = <String>[];
    final Model? chosen = settings.active;
    List<Provider> providers = chain(settings);
    bool attach = false;
    if (attachImages && messages.any((Msg m) => m.image != null)) {
      if (chosen != null && chosen.vision) {
        // الصورة بتروح للموديل المختار بس، ومفيش خطة بديلة.
        attach = true;
        providers = <Provider>[providers.first];
      } else if (messages.isNotEmpty && messages.last.image != null) {
        throw AppError(kNoVisionMessage(), blocking: true);
      }
    }
    for (final Provider provider in providers) {
      cancel?.throwIfCancelled();
      final bool keyed = !provider.keyless;
      try {
        final String text = await _send(
          provider,
          messages,
          system,
          images: attach,
          cancel: cancel,
        );
        return Reply(
          text: text,
          provider: provider.name,
          note: failures.isEmpty
              ? null
              : 'رديت من ${provider.name} لأن ${failures.first}',
        );
      } on StoppedException {
        rethrow;
      } on AppError catch (error) {
        if (keyed && error.blocksFallback) rethrow;
        failures.add('${provider.name}: ${error.message}');
      } catch (error) {
        failures.add('${provider.name}: $error');
      }
    }
    throw AppError(
      failures.isEmpty
          ? l.t('مفيش مزوّد متاح دلوقتي.', 'No provider available right now.')
          : 'مقدرتش أوصل لأي مزوّد. ${failures.join(' | ')}'
              '${attach ? ' ${l.t('الصورة ماتبعتتش لأي مزوّد تاني.', 'The image was not sent to any other provider.')}' : ''}',
    );
  }

  /// بيجرب مزوّد واحد بس، عشان زرار "جرّبه" في شاشة إضافة نموذج.
  Future<String> probe(Provider provider) => _send(
        provider,
        const <Msg>[Msg('user', 'قول كلمة "تمام" وبس.')],
        kDefaultInstruction,
      );

  /// بيطلب من الموديل يستخرج حقائق ثابتة عن المستخدم من المحادثة.
  Future<List<String>> facts({
    required Settings settings,
    required List<Msg> messages,
  }) async {
    String instruction =
        'استخرج من المحادثة دي حقائق ثابتة ومفيدة عن المستخدم (اسمه، شغله، '
        'مشاريعه، طريقة الرد اللي بيحبها). سطر لكل حقيقة، من غير ترقيم ومن '
        'غير شرح. لو مفيش حقيقة جديدة اكتب: لا شيء';
    final Reply reply = await ask(
      settings: settings,
      messages: <Msg>[
        Msg('user', instruction),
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

  /// بيقسّم النص الطويل لأجزاء، ويلخص كل جزء، وبعدين يجمعهم.
  Future<String> summarize({
    required Settings settings,
    required String text,
    String system = kDefaultInstruction,
  }) async {
    final List<String> parts = split(text);
    if (parts.isEmpty) throw AppError(l.t('مفيش نص يتلخص.', 'Nothing to summarize.'));
    if (parts.length == 1) {
      final Reply reply = await ask(
        settings: settings,
        system: system,
        messages: <Msg>[
          Msg('user', 'لخص النص ده بالعربي في نقاط قصيرة وواضحة:\n\n${parts.first}'),
        ],
      );
      return reply.text;
    }
    final List<String> summaries = <String>[];
    for (int index = 0; index < parts.length; index++) {
      final Reply reply = await ask(
        settings: settings,
        system: system,
        messages: <Msg>[
          Msg(
            'user',
            'ده جزء ${index + 1} من ${parts.length} من نص طويل. '
            'لخصه في نقاط قصيرة:\n\n${parts[index]}',
          ),
        ],
      );
      summaries.add('الجزء ${index + 1}:\n${reply.text}');
    }
    final Reply combined = await ask(
      settings: settings,
      system: system,
      messages: <Msg>[
        Msg(
          'user',
          'دي ملخصات أجزاء نص واحد طويل. اجمعها في ملخص واحد مرتب '
          'بالعربي، في نقاط، من غير تكرار:\n\n${summaries.join('\n\n')}',
        ),
      ],
    );
    return combined.text;
  }

  /// بيقسّم النص لأجزاء مش أكبر من [size] من غير ما يقطع الكلام.
  static List<String> split(String text, {int size = kChunkSize}) {
    final String clean = text.trim();
    if (clean.isEmpty) return const <String>[];
    if (clean.length <= size) return <String>[clean];
    final List<String> chunks = <String>[];
    final StringBuffer current = StringBuffer();
    void flush() {
      final String done = current.toString().trim();
      if (done.isNotEmpty) chunks.add(done);
      current.clear();
    }

    for (final String paragraph in clean.split(RegExp(r'\n\s*\n'))) {
      if (paragraph.length > size) {
        flush();
        for (int start = 0; start < paragraph.length; start += size) {
          chunks.add(
            paragraph.substring(start, math.min(start + size, paragraph.length)),
          );
        }
        continue;
      }
      if (current.length + paragraph.length + 2 > size) flush();
      if (current.isNotEmpty) current.write('\n\n');
      current.write(paragraph);
    }
    flush();
    return chunks.isEmpty ? <String>[clean] : chunks;
  }

  Future<String> _send(
    Provider provider,
    List<Msg> messages,
    String system, {
    bool images = false,
    CancelToken? cancel,
  }) async {
    if (messages.every((Msg m) => m.text.trim().isEmpty)) {
      throw AppError(l.t('مفيش رسالة تتبعت.', 'Nothing to send.'));
    }
    final Map<String, String> headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final Uri uri;
    final Map<String, dynamic> body;
    if (provider.isAnthropic) {
      if (provider.url.trim().isEmpty) {
        throw AppError(l.t('المزوّد ده مالوش رابط.', 'This provider has no URL.'));
      }
      if (provider.apiKey.trim().isEmpty) {
        throw AppError(
          l.t('مفيش مفتاح متظبط.', 'No key is set.'),
          blocking: true,
        );
      }
      final String? bad = urlProblem(provider.url);
      if (bad != null) throw AppError(bad);
      uri = Uri.parse(provider.url.trim());
      headers['x-api-key'] = provider.apiKey.trim();
      headers['anthropic-version'] = '2023-06-01';
      body = anthropicBody(
        messages,
        provider.model.trim().isEmpty
            ? 'claude-sonnet-5-5'
            : provider.model.trim(),
        system: system,
        images: images,
      );
    } else if (provider.isGemini) {
      final String model = provider.model.trim().isEmpty
          ? kGeminiModel
          : provider.model.trim();
      if (provider.apiKey.trim().isEmpty) {
        throw AppError(
          l.t('مفيش مفتاح Gemini متظبط.', 'No Gemini key is set.'),
          blocking: true,
        );
      }
      uri = Uri.parse(
        '$kGeminiHost/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
      );
      headers['x-goog-api-key'] = provider.apiKey.trim();
      body = geminiBody(messages, system: system, images: images);
    } else {
      if (provider.url.trim().isEmpty) {
        throw AppError(l.t('المزوّد ده مالوش رابط.', 'This provider has no URL.'));
      }
      final String? bad = urlProblem(provider.url);
      if (bad != null) throw AppError(bad);
      uri = Uri.parse(provider.url.trim());
      if (provider.apiKey.trim().isEmpty && !provider.keyless) {
        throw AppError(
          l.t(
            'مفيش مفتاح محفوظ للنموذج ده على الجهاز. افتح "النماذج" وأدخل المفتاح تاني.',
            'No saved key for this model on this device. Open Models and enter the key again.',
          ),
          blocking: true,
        );
      }
      if (provider.apiKey.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${provider.apiKey.trim()}';
      }
      body = openAiBody(messages, provider.model, system: system, images: images);
    }

    cancel?.throwIfCancelled();
    http.Response response;
    try {
      response = await _awaitCancel(
        _post(uri, headers, jsonEncode(body)).timeout(_timeout),
        cancel,
      );
    } on StoppedException {
      rethrow;
    } on TimeoutException {
      throw AppError(l.t('المزوّد ماردش في وقت معقول. جرّب تاني.', 'The provider did not answer in time. Try again.'));
    } on SocketException {
      throw AppError(l.t('مفيش اتصال بالنت. اتأكد من الشبكة وجرّب تاني.', 'No internet connection. Check your network and try again.'));
    } on http.ClientException {
      throw AppError(l.t('الاتصال اتقطع قبل ما يرد. جرّب تاني.', 'The connection dropped before the reply. Try again.'));
    } on HandshakeException {
      throw AppError(l.t('الاتصال مش آمن. جرّب تاني.', 'The connection is not secure. Try again.'));
    }

    cancel?.throwIfCancelled();
    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw AppError(
        l.t(
          'المزوّد حاول يحوّلني لرابط تاني. وقفت الطلب عشان المفتاح ميتبعتش لمكان غريب.',
          'The provider tried to redirect the request. I stopped it so the key is not sent elsewhere.',
        ),
        status: response.statusCode,
      );
    }
    final String payload =
        utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      throw AppError(
        errorFor(response.statusCode, payload),
        status: response.statusCode,
      );
    }
    if (provider.isAnthropic) return anthropicText(payload);
    return provider.isGemini ? geminiText(payload) : openAiText(payload);
  }

  static const String imageGenUrl = 'https://api.openai.com/v1/images/generations';
  static const String defaultImageModel = kOpenAiImageModel;

  /// بيولّد صورة بمفتاح المزوّد الشغال. OpenAI وGoogle Gemini بس هما اللي
  /// عندهم خدمة صور؛ أي مزوّد تاني بيرمي رسالة عربي واضحة قبل ما يبعت أي طلب.
  Future<Uint8List> generateImage({
    required Model account,
    required String prompt,
    String imageModel = '',
    String size = '1024x1024',
  }) async {
    final String clean = prompt.trim();
    if (clean.isEmpty) {
      throw AppError(l.t('اكتب وصف للصورة.', 'Describe the image first.'));
    }
    if (!account.canGenerateImages) {
      throw AppError(kNoImageGenMessage(account.vendor.label), blocking: true);
    }
    final String key = account.apiKey.trim();
    if (key.isEmpty) {
      throw AppError(
        l.t(
          'مفيش مفتاح محفوظ للنموذج ده. افتح "النماذج" وأدخل المفتاح.',
          'No saved key for this model. Open Models and enter the key.',
        ),
        blocking: true,
      );
    }
    final String model = imageModel.trim().isEmpty
        ? imageModelDefault(account.provider)
        : imageModel.trim();
    return account.provider == 'gemini'
        ? _geminiImage(key, model, clean)
        : _openAiImage(key, model, clean, size);
  }

  /// طلب توليد صورة، وأخطاؤه كلها بالعربي. بيرجّع الرد لو الحالة 200.
  Future<http.Response> _imagePost(
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic> body,
    String label,
  ) async {
    http.Response response;
    try {
      response = await _post(
        uri,
        <String, String>{'Content-Type': 'application/json', ...headers},
        jsonEncode(body),
      ).timeout(const Duration(seconds: 180));
    } on TimeoutException {
      throw AppError(l.t('التوليد أخد وقت أطول من اللازم. جرّب تاني.', 'Generation took too long. Try again.'));
    } on SocketException {
      throw AppError(l.t('مفيش اتصال بالنت. اتأكد من الشبكة وجرّب تاني.', 'No internet connection. Check your network and try again.'));
    } on http.ClientException {
      throw AppError(l.t('الاتصال اتقطع قبل ما يرد. جرّب تاني.', 'The connection dropped before the reply. Try again.'));
    } on HandshakeException {
      throw AppError(l.t('الاتصال مش آمن. جرّب تاني.', 'The connection is not secure. Try again.'));
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw AppError(
        l.t('المزوّد حاول يحوّلنا لرابط تاني. وقفت الطلب عشان المفتاح ميتبعتش لمكان غريب.', 'The provider tried to redirect the request. I stopped it so the key is not sent elsewhere.'),
        status: response.statusCode,
      );
    }
    final String payload = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      final String lower = payload.toLowerCase();
      if (response.statusCode == 400 &&
          (lower.contains('safety') ||
              lower.contains('moderation') ||
              lower.contains('content_policy') ||
              lower.contains('blocked'))) {
        throw AppError(
          l.t('$label رفض الوصف لأسباب أمان المحتوى. جرّب وصف تاني.', '$label refused this prompt for content-safety reasons. Try a different description.'),
          status: 400,
        );
      }
      if (response.statusCode == 403) {
        throw AppError(
          l.t('$label رفض الطلب (403). المفتاح ممكن مش مفعّل لموديلات الصور، أو الحساب محتاج توثيق من لوحة المزوّد.', '$label refused the request (403). The key may have no image-model access, or the account needs verification in the provider console.'),
          status: 403,
        );
      }
      if (response.statusCode == 404) {
        throw AppError(
          l.t('اسم موديل الصور مش موجود عند $label (404). عدّل الاسم في الخانة اللي فوق وجرّب.', '$label has no such image model (404). Fix the id in the field above and try again.'),
          status: 404,
        );
      }
      if (response.statusCode == 400) {
        throw AppError(
          l.t('$label مش مقبول منه اسم الموديل أو الحجم. عدّلهم وجرّب تاني.', '$label did not accept the image model id or size. Change them and try again.'),
          status: 400,
        );
      }
      throw AppError(errorFor(response.statusCode, payload), status: response.statusCode);
    }
    return response;
  }

  /// OpenAI (وأي مزوّد بيستخدم نفس شكل الطلب).
  Future<Uint8List> _openAiImage(
    String key,
    String model,
    String prompt,
    String size,
  ) async {
    final http.Response response = await _imagePost(
      Uri.parse(imageGenUrl),
      <String, String>{'Authorization': 'Bearer $key'},
      <String, dynamic>{
        'model': model,
        'prompt': prompt,
        'n': 1,
        'size': size,
      },
      'OpenAI',
    );
    final String payload = utf8.decode(response.bodyBytes, allowMalformed: true);
    String? b64;
    String? url;
    try {
      final dynamic decoded = jsonDecode(payload);
      final dynamic data = (decoded as Map<String, dynamic>)['data'];
      final Map<String, dynamic> first =
          (data as List<dynamic>).first as Map<String, dynamic>;
      b64 = first['b64_json'] as String?;
      url = first['url'] as String?;
    } catch (_) {
      throw AppError(l.t('رد التوليد مش مفهوم. جرّب تاني.', 'The generation reply was not understood. Try again.'));
    }
    if (b64 != null && b64.isNotEmpty) return _decodeImage(b64);
    if (url != null && url.isNotEmpty) return _fetchImage(url);
    throw AppError(l.t('رد التوليد مش فيه صورة. جرّب تاني.', 'The generation reply had no image. Try again.'));
  }

  /// Google: موديلات imagen بتمشي على :predict، وموديلات gemini بتولّد الصورة
  /// من :generateContent.
  Future<Uint8List> _geminiImage(String key, String model, String prompt) async {
    final bool imagen = model.toLowerCase().startsWith('imagen');
    final Uri uri = Uri.parse(
      '$kGeminiHost/v1beta/models/${Uri.encodeComponent(model)}'
      '${imagen ? ':predict' : ':generateContent'}',
    );
    final Map<String, dynamic> body = imagen
        ? <String, dynamic>{
            'instances': <dynamic>[
              <String, dynamic>{'prompt': prompt},
            ],
            'parameters': <String, dynamic>{'sampleCount': 1},
          }
        : <String, dynamic>{
            'contents': <dynamic>[
              <String, dynamic>{
                'parts': <dynamic>[
                  <String, dynamic>{'text': prompt},
                ],
              },
            ],
            'generationConfig': <String, dynamic>{
              'responseModalities': <String>['IMAGE'],
            },
          };
    final http.Response response = await _imagePost(
      uri,
      <String, String>{'x-goog-api-key': key},
      body,
      'Google',
    );
    final String payload = utf8.decode(response.bodyBytes, allowMalformed: true);
    final List<String> found = <String>[];
    try {
      final dynamic decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        final dynamic predictions = decoded['predictions'];
        if (predictions is List) {
          for (final dynamic item in predictions) {
            if (item is Map && item['bytesBase64Encoded'] is String) {
              found.add(item['bytesBase64Encoded'] as String);
            }
          }
        }
        final dynamic candidates = decoded['candidates'];
        if (candidates is List) {
          for (final dynamic candidate in candidates) {
            if (candidate is! Map) continue;
            final dynamic content = candidate['content'];
            if (content is! Map) continue;
            final dynamic parts = content['parts'];
            if (parts is! List) continue;
            for (final dynamic part in parts) {
              if (part is! Map) continue;
              final dynamic inline = part['inlineData'] ?? part['inline_data'];
              if (inline is Map && inline['data'] is String) {
                found.add(inline['data'] as String);
              }
            }
          }
        }
      }
    } catch (_) {
      throw AppError(l.t('رد التوليد مش مفهوم. جرّب تاني.', 'The generation reply was not understood. Try again.'));
    }
    if (found.isEmpty) {
      throw AppError(
        l.t('Google رجّع رد من غير صورة. اتأكد إن الموديل ده موديل صور.', 'Google returned no image. Make sure this model id is an image model.'),
      );
    }
    return _decodeImage(found.first);
  }

  Uint8List _decodeImage(String b64) {
    try {
      final Uint8List bytes = base64Decode(b64);
      if (bytes.isEmpty) throw const FormatException('empty');
      return bytes;
    } catch (_) {
      throw AppError(l.t('الصورة اللي رجعت مش مقروءة. جرّب تاني.', 'The returned image could not be read. Try again.'));
    }
  }

  /// بعض المزوّدين بيرجّعوا رابط للصورة بدل النص المشفّر.
  Future<Uint8List> _fetchImage(String url) async {
    try {
      final http.Response response = await _client
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 60));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw AppError(l.t('مقدرتش أنزّل الصورة من الرابط اللي رجع.', 'Could not download the image from the returned link.'));
      }
      return response.bodyBytes;
    } on AppError {
      rethrow;
    } catch (_) {
      throw AppError(l.t('مقدرتش أنزّل الصورة من الرابط اللي رجع.', 'Could not download the image from the returned link.'));
    }
  }

  /// بيستنى الطلب، وبيرجع فوراً لو المستخدم وقّف الرد.
  static Future<http.Response> _awaitCancel(
    Future<http.Response> work,
    CancelToken? cancel,
  ) {
    if (cancel == null) return work;
    if (cancel.cancelled) throw const StoppedException();
    final Completer<http.Response> out = Completer<http.Response>();
    work.then(
      (http.Response value) {
        if (!out.isCompleted) out.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!out.isCompleted) out.completeError(error, stack);
      },
    );
    cancel.whenCancelled.then((_) {
      if (!out.isCompleted) out.completeError(const StoppedException());
    });
    return out.future;
  }


  static int imageIndex(List<Msg> messages, bool images) {
    if (!images) return -1;
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].image != null) return i;
    }
    return -1;
  }

  static Map<String, dynamic> openAiBody(
    List<Msg> messages,
    String model, {
    String system = kDefaultInstruction,
    bool images = false,
  }) {
    final int imgAt = imageIndex(messages, images);
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[
      <String, dynamic>{'role': 'system', 'content': system},
    ];
    for (int i = 0; i < messages.length; i++) {
      final Msg message = messages[i];
      if (message.text.trim().isEmpty && i != imgAt) continue;
      list.add(<String, dynamic>{
        'role': message.fromUser ? 'user' : 'assistant',
        'content': i == imgAt
            ? <dynamic>[
                <String, dynamic>{'type': 'text', 'text': message.text},
                <String, dynamic>{
                  'type': 'image_url',
                  'image_url': <String, dynamic>{
                    'url':
                        'data:${message.imageMime};base64,${base64Encode(message.image!)}',
                  },
                },
              ]
            : message.text,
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
    String system = kDefaultInstruction,
    bool images = false,
  }) {
    final int imgAt = imageIndex(messages, images);
    final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];
    for (int i = 0; i < messages.length; i++) {
      final Msg message = messages[i];
      if (message.text.trim().isEmpty && i != imgAt) continue;
      contents.add(<String, dynamic>{
        'role': message.fromUser ? 'user' : 'model',
        'parts': <dynamic>[
          <String, dynamic>{'text': message.text},
          if (i == imgAt)
            <String, dynamic>{
              'inlineData': <String, dynamic>{
                'mimeType': message.imageMime,
                'data': base64Encode(message.image!),
              },
            },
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

  /// جسم طلب Anthropic: شكل مختلف تماماً عن OpenAI.
  static Map<String, dynamic> anthropicBody(
    List<Msg> messages,
    String model, {
    String system = kDefaultInstruction,
    bool images = false,
  }) {
    final int imgAt = imageIndex(messages, images);
    final List<Map<String, dynamic>> list = <Map<String, dynamic>>[];
    for (int i = 0; i < messages.length; i++) {
      final Msg message = messages[i];
      if (message.text.trim().isEmpty && i != imgAt) continue;
      list.add(<String, dynamic>{
        'role': message.fromUser ? 'user' : 'assistant',
        'content': i == imgAt
            ? <dynamic>[
                <String, dynamic>{
                  'type': 'image',
                  'source': <String, dynamic>{
                    'type': 'base64',
                    'media_type': message.imageMime,
                    'data': base64Encode(message.image!),
                  },
                },
                <String, dynamic>{'type': 'text', 'text': message.text},
              ]
            : message.text,
      });
    }
    return <String, dynamic>{
      'model': model,
      'max_tokens': 1024,
      if (system.isNotEmpty) 'system': system,
      'messages': list,
    };
  }

  /// بيقرا رد Anthropic: content فيها أجزاء، كل جزء نوعه text.
  static String anthropicText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw AppError(
        l.t('رد المزوّد مش مفهوم. جرّب تاني.',
            'The provider reply was not understood. Try again.'),
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw AppError(
        l.t('رد المزوّد مش بالشكل المتوقع.',
            'The provider reply had an unexpected shape.'),
      );
    }
    final dynamic error = decoded['error'];
    if (error is Map && error['message'] is String) {
      throw AppError('${error['message']}');
    }
    final dynamic content = decoded['content'];
    if (content is! List) {
      throw AppError(
        l.t('المزوّد رجّع رد فاضي. جرّب تاني.',
            'The provider returned an empty reply. Try again.'),
      );
    }
    final StringBuffer buffer = StringBuffer();
    for (final dynamic part in content) {
      if (part is Map && part['type'] == 'text' && part['text'] is String) {
        buffer.write(part['text'] as String);
      }
    }
    final String text = buffer.toString().trim();
    if (text.isEmpty) {
      throw AppError(
        l.t('المزوّد رجّع رد من غير نص. جرّب تاني.',
            'The provider returned no text. Try again.'),
      );
    }
    return text;
  }

  /// بيقرا رد متوافق مع OpenAI. لو الرد نص عادي، بناخده زي ما هو.
  static String openAiText(String body) {
    final String raw = body.trim();
    if (raw.isEmpty) throw AppError(l.t('المزوّد رجّع رد فاضي. جرّب تاني.', 'The provider returned an empty reply. Try again.'));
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
    throw AppError(l.t('رد المزوّد مش مفهوم. جرّب تاني.', 'The provider reply was not understood. Try again.'));
  }

  /// بيقرا رد جوجل.
  static String geminiText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw AppError(l.t('رد جوجل مش JSON مفهوم.', 'The Google reply was not valid JSON.'));
    }
    if (decoded is! Map<String, dynamic>) {
      throw AppError(l.t('رد جوجل مش بالشكل المتوقع.', 'The Google reply had an unexpected shape.'));
    }
    final dynamic candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw AppError(l.t('جوجل رجّع رد فاضي.', 'Google returned an empty reply.'));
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
      throw AppError(l.t('جوجل رجّع رد من غير نص. جرّب تاني.', 'Google returned no text. Try again.'));
    }
    return text;
  }

  /// رسالة الخطأ بالعربي، من غير أي تفاصيل إنجليزي.
  static String errorFor(int status, String body) {
    final String lower = body.toLowerCase();
    if (status == 400) {
      if (lower.contains('api key not valid') ||
          lower.contains('api_key_invalid') ||
          lower.contains('api key expired')) {
        return l.t('المفتاح مش صحيح. اتأكد إنك نسخته كامل.', 'The key is not valid. Make sure you copied all of it.');
      }
      return l.t('المزوّد رفض الطلب (400). جرّب اسم موديل تاني من قايمة النماذج.', 'The provider rejected the request (400). Try another model id from the models list.');
    }
    if (status == 401 || status == 403) {
      return l.t('المفتاح مرفوض ($status). اتأكد منه أو اعمل واحد جديد.', 'Key rejected ($status). Check it or create a new one.');
    }
    if (status == 404) {
      return l.t('اسم الموديل مش موجود عند المزوّد (404). عدّله من قايمة النماذج.', 'Model id not found at the provider (404). Fix it in the models list.');
    }
    if (status == 429) {
      return l.t('خلصت الحصة (429). استنى دقيقة وجرّب تاني.', 'Quota exhausted (429). Wait a minute and try again.');
    }
    if (status >= 500) {
      return l.t('سيرفر المزوّد واقع ($status). جرّب بعد شوية.', 'The provider server is down ($status). Try again later.');
    }
    return l.t('المزوّد رجّع خطأ $status.', 'The provider returned error $status.');
  }
}

// ---------------------------------------------------------------------------
// الحساب: إنشاء حساب / تسجيل دخول بالإيميل والباسورد
// ---------------------------------------------------------------------------

/// إعداد خدمة الحسابات. الاتنين قيم عامة (رابط المشروع والمفتاح العام
/// "publishable/anon")، مش أسرار. فاضيين = الحسابات مش متفعّلة والتطبيق
/// شغال من غيرها. بيتحطوا هنا أو بـ --dart-define.
/// ممنوع تحط هنا مفتاح service_role أو secret أو بيانات SMTP.
/// مشروع Supabase بتاع Jostarika. القيمتين دول عامّتين ومقصود إنهم في الكود:
/// المفتاح القابل للنشر مش سر، والمفتاح السرّي عمره ما بيتحط هنا.
/// لو عايز تجرب مشروع تاني: --dart-define=JOSTARIKA_AUTH_URL=...
/// --dart-define=JOSTARIKA_AUTH_KEY=...
const String kAuthUrl = String.fromEnvironment(
  'JOSTARIKA_AUTH_URL',
  defaultValue: 'https://scdbzdxwdkfbtrkpzjir.supabase.co',
);
const String kAuthKey = String.fromEnvironment(
  'JOSTARIKA_AUTH_KEY',
  defaultValue: 'sb_publishable_hYiqr3zlxD3w-iAMamkrQg_KaBm0Z1s',
);

/// الحساب: المعرّف والإيميل بس.
class Account {
  const Account({required this.id, required this.email});

  final String id;
  final String email;

  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'email': email};

  static Account? fromJson(Map<String, dynamic> json) {
    final String email = (json['email'] ?? '') as String;
    final String id = (json['id'] ?? '') as String;
    if (email.isEmpty || id.isEmpty) return null;
    return Account(id: id, email: email);
  }
}

/// جلسة الدخول. التوكنز بتتحفظ في التخزين الآمن بس.
class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.userId,
    required this.email,
  });

  final String accessToken;
  final String refreshToken;

  /// بالميلي ثانية من epoch.
  final int expiresAt;
  final String userId;
  final String email;

  bool get expired =>
      DateTime.now().millisecondsSinceEpoch >= expiresAt - 30000;

  Account get account => Account(id: userId, email: email);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'a': accessToken,
        'r': refreshToken,
        'e': expiresAt,
        'u': userId,
        'm': email,
      };

  static AuthSession? fromJson(Map<String, dynamic> json) {
    final String a = (json['a'] ?? '') as String;
    final String u = (json['u'] ?? '') as String;
    if (a.isEmpty || u.isEmpty) return null;
    return AuthSession(
      accessToken: a,
      refreshToken: (json['r'] ?? '') as String,
      expiresAt: (json['e'] ?? 0) as int,
      userId: u,
      email: (json['m'] ?? '') as String,
    );
  }

  /// بيقرا رد الخدمة (access_token, refresh_token, expires_in, user).
  static AuthSession? fromResponse(String body) {
    try {
      final dynamic d = jsonDecode(body);
      if (d is! Map<String, dynamic>) return null;
      final dynamic user = d['user'];
      final String access = (d['access_token'] ?? '') as String;
      if (access.isEmpty || user is! Map<String, dynamic>) return null;
      final int ttl = (d['expires_in'] is num) ? (d['expires_in'] as num).toInt() : 3600;
      return AuthSession(
        accessToken: access,
        refreshToken: (d['refresh_token'] ?? '') as String,
        expiresAt: DateTime.now().millisecondsSinceEpoch + ttl * 1000,
        userId: (user['id'] ?? '') as String,
        email: (user['email'] ?? '') as String,
      );
    } catch (_) {
      return null;
    }
  }
}

bool validEmail(String email) => RegExp(
      r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}$',
    ).hasMatch(email.trim());

/// هوية الضيف وهوية النسخة اللي مفيهاش حسابات، للفصل بين خطوات أول مرة.
const String kGuestId = 'guest';
const String kLocalId = 'local';

/// بادئة الملاحظة اللي بتقول للنموذج ينادي على المستخدم إزاي.
const String kFormPrefix = 'صيغة المخاطبة: ';

/// أقل طول للباسورد في التطبيق. الخدمة ممكن تطلب أكتر وتقول للمستخدم.
const int kMinPassword = 8;

abstract class AccountAuth {
  /// الخدمة متظبطة؟ (رابط ومفتاح عام موجودين)
  bool get configured;

  /// إنشاء حساب جديد. الباسورد بيروح للخدمة بس، ومبيتحفظش ولا بيتسجّل.
  Future<AuthSession> signUp(String email, String password);

  /// تسجيل دخول لحساب موجود.
  Future<AuthSession> signIn(String email, String password);

  /// تجديد الجلسة. null = الخدمة رفضت (لازم يدخل من جديد).
  Future<AuthSession?> refresh(AuthSession session);

  Future<void> signOut(AuthSession session);
}

/// حساب بإيميل وباسورد عن طريق واجهة Supabase Auth (REST). الإيميل هنا
/// اسم بس: مش متأكد منه وعمره ما بيتستخدم لوحده لفتح بيانات أو دمج حسابات
/// أو استرجاع. الهوية هي معرّف المستخدم (user id). مفيش محادثات ولا ذاكرة
/// بتروح للخدمة.
class EmailPasswordAuth implements AccountAuth {
  EmailPasswordAuth({http.Client? client, String? url, String? key})
      : _client = client ?? http.Client(),
        _url = (url ?? kAuthUrl).trim().replaceAll(RegExp(r'/+$'), ''),
        _key = (key ?? kAuthKey).trim();

  final http.Client _client;
  final String _url;
  final String _key;

  @override
  bool get configured => _url.isNotEmpty && _key.isNotEmpty;

  Future<http.Response> _post(
    String path,
    Map<String, dynamic> body, {
    String? bearer,
  }) async {
    if (!configured) {
      throw AppError(
        l.t(
          'الحسابات مش متفعّلة في النسخة دي. محتاجة رابط ومفتاح عام لخدمة الحسابات.',
          'Accounts are not enabled in this build. They need a project URL and a public key.',
        ),
      );
    }
    final String? bad = ChatApi.urlProblem(_url);
    if (bad != null) throw AppError(bad);
    final http.Request request = http.Request('POST', Uri.parse('$_url$path'))
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'apikey': _key,
        'Authorization': 'Bearer ${bearer ?? _key}',
      })
      ..body = jsonEncode(body);
    try {
      final http.StreamedResponse streamed =
          await _client.send(request).timeout(const Duration(seconds: 30));
      final http.Response response = await http.Response.fromStream(streamed);
      if (response.statusCode >= 300 && response.statusCode < 400) {
        throw AppError(
          l.t('الخدمة حاولت تحوّلني لرابط تاني. وقفت الطلب.', 'The service tried to redirect the request. I stopped it.'),
        );
      }
      return response;
    } on AppError {
      rethrow;
    } on TimeoutException {
      throw AppError(l.t('الخدمة ماردتش في وقت معقول. جرّب تاني.', 'The service did not answer in time. Try again.'));
    } on SocketException {
      throw AppError(l.t('مفيش اتصال بالنت. اتأكد من الشبكة وجرّب تاني.', 'No internet connection. Check your network and try again.'));
    } on HandshakeException {
      throw AppError(l.t('الاتصال مش آمن. جرّب تاني.', 'The connection is not secure. Try again.'));
    } on http.ClientException {
      throw AppError(l.t('الاتصال اتقطع قبل ما يرد. جرّب تاني.', 'The connection dropped before the reply. Try again.'));
    }
  }

  /// بيحوّل خطأ الخدمة لرسالة عربي واضحة. مبيرجّعش نص الرد الخام أبداً.
  static String errorFor(int status, String body, {required bool signingUp}) {
    final String lower = body.toLowerCase();
    if (status == 429 || lower.contains('rate_limit') || lower.contains('rate limit')) {
      return l.t('طلبات كتير. استنى دقيقة وجرّب تاني.', 'Too many requests. Wait a minute and try again.');
    }
    if (lower.contains('already registered') || lower.contains('user_already_exists') || lower.contains('already been registered')) {
      return l.t('الإيميل ده عنده حساب. اختار «تسجيل الدخول».', 'This email already has an account. Choose "Sign in".');
    }
    if (lower.contains('weak_password') || lower.contains('password should')) {
      return l.t('الباسورد ضعيف أو قصير. اختار باسورد أطول وأقوى.', 'The password is too weak or short. Choose a longer, stronger one.');
    }
    if (lower.contains('email_not_confirmed') || lower.contains('not confirmed')) {
      return l.t(
        'الخدمة لسه مطلوب فيها تأكيد الإيميل. ده إعداد في الخدمة نفسها لازم يتقفل عشان الدخول من غير تأكيد.',
        'The service still requires email confirmation. That is a service setting that must be turned off for sign-in without confirmation.',
      );
    }
    if (lower.contains('signup_disabled') || lower.contains('signups not allowed')) {
      return l.t('إنشاء حسابات جديدة مقفول في الخدمة.', 'New sign-ups are turned off in the service.');
    }
    if (!signingUp && (status == 400 || status == 401 || status == 422 || lower.contains('invalid_credentials') || lower.contains('invalid login'))) {
      return l.t('الإيميل أو الباسورد غلط.', 'The email or password is wrong.');
    }
    if (lower.contains('invalid') && lower.contains('email')) {
      return l.t('الإيميل مش مقبول. اتأكد منه.', 'The email is not accepted. Check it.');
    }
    if (status == 401 || status == 403) {
      return l.t('إعداد خدمة الحسابات غلط (المفتاح العام مرفوض).', 'The accounts service is misconfigured (the public key was rejected).');
    }
    if (status >= 500) {
      return l.t('خدمة الحسابات واقعة ($status). جرّب بعد شوية.', 'The accounts service is down ($status). Try again later.');
    }
    return l.t('خدمة الحسابات رجّعت خطأ $status.', 'The accounts service returned error $status.');
  }

  void _check(String email, String password, {required bool signingUp}) {
    if (!validEmail(email)) {
      throw AppError(l.t('اكتب إيميل صحيح.', 'Type a valid email.'));
    }
    if (password.isEmpty) {
      throw AppError(l.t('اكتب الباسورد.', 'Type the password.'));
    }
    if (signingUp && password.length < kMinPassword) {
      throw AppError(
        l.t('الباسورد لازم يكون $kMinPassword حروف أو أكتر.', 'The password must be at least $kMinPassword characters.'),
      );
    }
  }

  @override
  Future<AuthSession> signUp(String email, String password) async {
    _check(email, password, signingUp: true);
    final http.Response r = await _post(
      '/auth/v1/signup',
      <String, dynamic>{'email': email.trim(), 'password': password},
    );
    final String body = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) {
      throw AppError(errorFor(r.statusCode, body, signingUp: true));
    }
    final AuthSession? session = AuthSession.fromResponse(body);
    if (session == null) {
      // الخدمة ردت بمستخدم من غير جلسة = تأكيد الإيميل لسه مطلوب عندها.
      throw AppError(errorFor(400, 'email_not_confirmed', signingUp: true));
    }
    return session;
  }

  @override
  Future<AuthSession> signIn(String email, String password) async {
    _check(email, password, signingUp: false);
    final http.Response r = await _post(
      '/auth/v1/token?grant_type=password',
      <String, dynamic>{'email': email.trim(), 'password': password},
    );
    final String body = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) {
      throw AppError(errorFor(r.statusCode, body, signingUp: false));
    }
    final AuthSession? session = AuthSession.fromResponse(body);
    if (session == null) {
      throw AppError(l.t('رد الخدمة مش مفهوم. جرّب تاني.', 'The service reply was not understood. Try again.'));
    }
    return session;
  }

  @override
  Future<AuthSession?> refresh(AuthSession session) async {
    if (session.refreshToken.isEmpty) return null;
    final http.Response r = await _post(
      '/auth/v1/token?grant_type=refresh_token',
      <String, dynamic>{'refresh_token': session.refreshToken},
    );
    if (r.statusCode == 200) {
      return AuthSession.fromResponse(utf8.decode(r.bodyBytes, allowMalformed: true));
    }
    if (r.statusCode >= 400 && r.statusCode < 500 && r.statusCode != 429) return null;
    throw AppError(errorFor(r.statusCode, utf8.decode(r.bodyBytes, allowMalformed: true), signingUp: false));
  }

  @override
  Future<void> signOut(AuthSession session) async {
    try {
      await _post('/auth/v1/logout', <String, dynamic>{}, bearer: session.accessToken);
    } catch (_) {
      // الخروج المحلي بيتم في كل الأحوال.
    }
  }
}

// ---------------------------------------------------------------------------
// الصور: اختيار من المعرض، حفظ/مشاركة، وملفات الكود
// ---------------------------------------------------------------------------

/// صورة اتختارت من المعرض.
class PickedPhoto {
  const PickedPhoto(this.bytes, this.mime);

  final Uint8List bytes;
  final String mime;
}

/// أقصى حجم للصورة بعد التصغير. تحت حد Anthropic (5MB base64).
const int kMaxPhotoBytes = 3500000;

abstract class PhotoPicker {
  /// null لو المستخدم لغى. بيرمي AppError بالعربي لو فيه مشكلة.
  Future<PickedPhoto?> pick();
}

/// المعرض عن طريق منتقي الصور بتاع النظام. مش بيطلب أي صلاحية.
class DevicePhotoPicker implements PhotoPicker {
  const DevicePhotoPicker();

  @override
  Future<PickedPhoto?> pick() async {
    try {
      final picker.XFile? file = await picker.ImagePicker().pickImage(
        source: picker.ImageSource.gallery,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (file == null) return null;
      final Uint8List bytes = await file.readAsBytes();
      return checkPhoto(bytes, file.name);
    } on AppError {
      rethrow;
    } catch (_) {
      throw AppError(
        l.t('مقدرتش أفتح المعرض. جرّب تاني.', 'Could not open the gallery. Try again.'),
      );
    }
  }
}

/// بيتأكد من حجم الصورة ونوعها.
PickedPhoto checkPhoto(Uint8List bytes, String name) {
  if (bytes.isEmpty) {
    throw AppError(l.t('الصورة فاضية.', 'The image is empty.'));
  }
  if (bytes.length > kMaxPhotoBytes) {
    throw AppError(
      l.t('الصورة كبيرة أوي. اختار صورة أصغر.', 'The image is too large. Pick a smaller one.'),
    );
  }
  final String lower = name.toLowerCase();
  String mime = 'image/jpeg';
  if (lower.endsWith('.png')) mime = 'image/png';
  if (lower.endsWith('.webp')) mime = 'image/webp';
  if (lower.endsWith('.gif')) mime = 'image/gif';
  return PickedPhoto(bytes, mime);
}

/// تنزيل/مشاركة صورة بقايمة المشاركة بتاعة الجهاز (بيحفظها في الملفات أو أي تطبيق).
abstract class ImageSaver {
  Future<bool> save(Uint8List bytes, String name);
}

class DeviceImageSaver implements ImageSaver {
  const DeviceImageSaver();

  @override
  Future<bool> save(Uint8List bytes, String name) async {
    try {
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile.fromData(bytes, mimeType: 'image/png', name: name)],
          fileNameOverrides: <String>[name],
        ),
      );
      return result.status != ShareResultStatus.dismissed;
    } catch (_) {
      throw AppError(
        l.t('مقدرتش أفتح قايمة الحفظ والمشاركة.', 'Could not open the save and share menu.'),
      );
    }
  }
}

/// جزء من الرد: نص عادي أو ملف كود.
class ReplyPart {
  const ReplyPart.text(this.text)
      : isCode = false,
        name = '',
        lang = '';
  const ReplyPart.code(this.text, {required this.name, required this.lang})
      : isCode = true;

  final bool isCode;
  final String text;
  final String name;
  final String lang;
}

const Map<String, String> _extFor = <String, String>{
  'dart': 'dart', 'python': 'py', 'py': 'py', 'javascript': 'js', 'js': 'js',
  'typescript': 'ts', 'ts': 'ts', 'html': 'html', 'css': 'css', 'json': 'json',
  'yaml': 'yaml', 'yml': 'yml', 'bash': 'sh', 'sh': 'sh', 'shell': 'sh',
  'java': 'java', 'kotlin': 'kt', 'sql': 'sql', 'cpp': 'cpp', 'c': 'c',
  'csharp': 'cs', 'cs': 'cs', 'go': 'go', 'rust': 'rs', 'php': 'php',
  'markdown': 'md', 'md': 'md', 'xml': 'xml', 'swift': 'swift',
};

final RegExp _fence = RegExp(
  r'```([A-Za-z0-9_+#.\-]*)[ \t]*([^\n]*)\n(.*?)```',
  dotAll: true,
);
final RegExp _fileLine = RegExp(
  r'^[#*\s`>\-]*(?:file(?:name)?|path|الملف)?\s*:?\s*[`*]*([\w./\\\-]+\.[A-Za-z0-9]{1,6})[`*:\s]*$',
  caseSensitive: false,
);
final RegExp _fileMarker = RegExp(
  r'^\s*(?://|#|--|<!--|/\*)\s*(?:file(?:name)?|path)\s*:\s*([\w./\\\-]+)\s*(?:-->|\*/)?\s*$',
  caseSensitive: false,
);

/// بيقسّم رد الموديل لنص وملفات كود (بلوكات ```). مش بيشغّل ولا بيجمّع حاجة.
/// اسم الملف بيتاخد من: سطر قبل البلوك، أو تعليق "file:" أول البلوك، أو نص بعد اللغة.
List<ReplyPart> parseReply(String text) {
  final List<ReplyPart> parts = <ReplyPart>[];
  int cursor = 0;
  int snippet = 0;
  final List<RegExpMatch> found = _fence.allMatches(text).toList();
  for (final RegExpMatch m in found) {
    String before = text.substring(cursor, m.start);
    final String lang = (m.group(1) ?? '').toLowerCase();
    final String info = (m.group(2) ?? '').trim();
    String body = m.group(3) ?? '';
    String name = '';
    final RegExpMatch? titled =
        RegExp(r'(?:title|file|filename)\s*=\s*.?([\w./\\\-]+)')
            .firstMatch(info);
    if (titled != null) {
      name = titled.group(1)!;
    } else if (RegExp(r'^[\w./\\\-]+\.[A-Za-z0-9]{1,6}$').hasMatch(info)) {
      name = info;
    }
    if (name.isEmpty) {
      final int nl = body.indexOf('\n');
      final String first = nl < 0 ? body : body.substring(0, nl);
      final RegExpMatch? marker = _fileMarker.firstMatch(first);
      if (marker != null) {
        name = marker.group(1)!;
        body = nl < 0 ? '' : body.substring(nl + 1);
      }
    }
    if (name.isEmpty) {
      final List<String> lines = before.trimRight().split('\n');
      if (lines.isNotEmpty) {
        final RegExpMatch? line = _fileLine.firstMatch(lines.last.trim());
        if (line != null) {
          name = line.group(1)!;
          lines.removeLast();
          before = '${lines.join('\n')}\n';
        }
      }
    }
    if (name.isEmpty) {
      snippet++;
      name = 'snippet-$snippet.${_extFor[lang] ?? 'txt'}';
    }
    if (before.trim().isNotEmpty) parts.add(ReplyPart.text(before.trim()));
    parts.add(
      ReplyPart.code(body.trimRight(), name: name, lang: lang.isEmpty ? 'text' : lang),
    );
    cursor = m.end;
  }
  final String rest = text.substring(cursor);
  if (rest.trim().isNotEmpty) parts.add(ReplyPart.text(rest.trim()));
  return parts;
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

  /// أصوات عربي متاحة على الجهاز.
  Future<List<String>> voices();

  /// السرعة والحدّة والصوت المختار.
  Future<void> configure({
    required double rate,
    required double pitch,
    required String voiceName,
  });
}

class DeviceVoice implements Voice {
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  double _rate = 0.45;
  double _pitch = 1.0;
  String _voice = '';

  Future<void> _prepare() async {
    if (_ready) return;
    _ready = true;
    try {
      await _tts.setLanguage('ar-EG');
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(_pitch);
    } catch (_) {
      // لو النطق العربي مش مدعوم، بنكمل بالإعدادات الافتراضية.
    }
  }

  @override
  Future<void> configure({
    required double rate,
    required double pitch,
    required String voiceName,
  }) async {
    _rate = rate.clamp(0.1, 1.0);
    _pitch = pitch.clamp(0.5, 2.0);
    _voice = voiceName;
    try {
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(_pitch);
      if (_voice.isNotEmpty) {
        await _tts.setVoice(<String, String>{'name': _voice});
      }
    } catch (_) {
      // مش كل الأجهزة بتقبل التغيير، مش مشكلة.
    }
  }

  @override
  Future<List<String>> voices() async {
    try {
      final dynamic raw = await _tts.getVoices;
      if (raw is! List) return <String>[];
      final List<String> names = <String>[];
      for (final dynamic item in raw) {
        if (item is Map) {
          final String locale = (item['locale'] ?? '').toString();
          final String name = (item['name'] ?? '').toString();
          if (name.isEmpty) continue;
          if (locale.toLowerCase().startsWith('ar')) names.add(name);
        }
      }
      return names;
    } catch (_) {
      return <String>[];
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
    if (!_ready) return;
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
          listenFor: Duration(seconds: 45),
          pauseFor: Duration(seconds: 3),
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
    seedColor: Color(0xFF8C6BFF),
    brightness: Brightness.dark,
  ).copyWith(surface: Color(0xFF0B0B0C));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.black,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class JostarikaApp extends StatelessWidget {
  const JostarikaApp({super.key, required this.state, this.auth});

  final AccountAuth? auth;

  final AppState state;

  @override
  Widget build(BuildContext context) {
    // بنسمع للحالة هنا عشان اللغة والاتجاه يتغيروا فوراً.
    return ListenableBuilder(
      listenable: state,
      builder: (BuildContext context, Widget? child) => _app(),
    );
  }

  Widget _app() {
    return MaterialApp(
      title: kName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.dark,
      locale: Locale(state.settings.arabic ? 'ar' : 'en'),
      supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) => Directionality(
        textDirection:
            state.settings.arabic ? TextDirection.rtl : TextDirection.ltr,
        child: child ?? SizedBox.shrink(),
      ),
      home: _home(auth),
    );
  }

  /// الشاشة الأولى: الدخول، وبعده قرار البيانات القديمة، وبعده خطوات أول مرة.
  Widget _home(AccountAuth? auth) {
    if (!state.canEnter(auth ?? EmailPasswordAuth())) {
      return AuthScreen(state: state, auth: auth);
    }
    if (state.localDataPending) return LocalDataScreen(state: state);
    if (state.welcomeDone) return ChatScreen(state: state);
    if (state.profileDone) {
      return Welcome(onDone: () => unawaited(state.finishWelcome()));
    }
    return ProfileScreen(state: state);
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
    duration: Duration(seconds: 16),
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
              child ?? SizedBox.shrink(),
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
  const Page(this.title, this.titleEn, this.body, this.bodyEn, this.icon);

  final String title;
  final String titleEn;
  final String body;
  final String bodyEn;
  final IconData icon;

  String get titleLabel => l.t(title, titleEn);
  String get bodyLabel => l.t(body, bodyEn);
}

const List<Page> kWelcomePages = <Page>[
  Page(
    'اتكلم مع Jostarika',
    'Talk to Jostarika',
    'مساعد ذكي بيرد عليك بالعربي في أي حاجة تسأل فيها، من غير حساب ولا إعداد.',
    'A smart assistant that answers about anything, with no account and no setup.',
    Icons.chat_bubble_outline,
  ),
  Page(
    'اكتب أو اتكلم',
    'Type or speak',
    'اكتب في الكبسولة اللي تحت، أو دوس المايك واتكلم وهو يسمعك ويجاوبك. '
        'والرد بيتقرا بصوت عالي، وتقدر تكتمه في أي وقت.',
    'Type in the capsule below, or tap the mic and speak. The reply is read '
        'out loud, and you can mute it any time.',
    Icons.mic_none,
  ),
  Page(
    'بيفتكرك',
    'It remembers you',
    'بيحفظ اللي تقوله عنه، فمش بتبدأ من الصفر كل مرة. وتقدر تشوف اللي فاكره '
        'وتعدله أو تمسحه.',
    'It keeps what you tell it about yourself, so you never start from zero. '
        'You can read, edit or clear it any time.',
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
      duration: Duration(milliseconds: 260),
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
                  child: Text(l.t('تخطي', 'Skip')),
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
                      padding: EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(page.icon, size: 76, color: Colors.white),
                          SizedBox(height: 28),
                          Text(
                            page.titleLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 14),
                          Text(
                            page.bodyLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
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
                      duration: Duration(milliseconds: 200),
                      margin: EdgeInsets.symmetric(horizontal: 4),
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
                padding: EdgeInsets.fromLTRB(32, 26, 32, 26),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _next,
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.primary,
                      padding: EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(
                      _last ? l.t('يلا نتكلم', 'Lets talk') : l.t('التالي', 'Next'),
                      style: TextStyle(fontSize: 16),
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

/// وقت مقروء في قايمة المحادثات.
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

// ---------------------------------------------------------------------------
// شاشة الشات
// ---------------------------------------------------------------------------

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.state,
    this.api,
    this.voice,
    this.photos,
  });

  final AppState state;
  final ChatApi? api;
  final Voice? voice;
  final PhotoPicker? photos;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatApi _api = widget.api ?? ChatApi();
  late final Voice _voice = widget.voice ?? DeviceVoice();
  late final PhotoPicker _photos = widget.photos ?? const DevicePhotoPicker();
  PickedPhoto? _pending;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _keys = <int, GlobalKey>{};
  CancelToken? _cancel;
  String _chatId = '';
  bool _sending = false;
  bool _listening = false;
  bool _learning = false;
  String? _error;
  String? _note;
  int? _editing;
  String? _clip;
  String _dismissedClip = '';

  AppState get _state => widget.state;
  List<Msg> get _messages => _state.messages;
  bool get _muted => _state.settings.muted;
  bool get _handsFree => _state.handsFree;

  @override
  void initState() {
    super.initState();
    _state.addListener(_onState);
    if (_state.chat == null) {
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (!mounted) return;
        if (_state.chat == null) _state.startChat();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) return;
      unawaited(_applyVoice());
      unawaited(_checkClipboard());
      _jumpToFocus();
    });
  }

  @override
  void dispose() {
    _state.removeListener(_onState);
    _input.dispose();
    _scroll.dispose();
    unawaited(_voice.stopListening());
    unawaited(_voice.stopSpeaking());
    if (_state.hidden) {
      final AppState state = _state;
      scheduleMicrotask(state.closeHidden);
    }
    super.dispose();
  }

  void _onState() {
    _jumpToFocus();
    if (!mounted) return;
    // لو الموديل اتغير لموديل بيقبل صور، رسالة التحذير القديمة مالهاش لازمة.
    if (_error == kNoVisionMessage() && _state.settings.activeVision) {
      setState(() => _error = null);
    }
    // التعديل بيتلغي لو الشات اتغير أو الرسالة اللي كنا بنعدلها مش موجودة.
    final int? editing = _editing;
    final String chatId = _state.chat?.id ?? '';
    if (editing != null &&
        (chatId != _chatId || editing >= _messages.length)) {
      _chatId = chatId;
      setState(() => _editing = null);
    } else {
      _chatId = chatId;
    }
  }

  /// بيروح للرسالة اللي جاية من البحث.
  void _jumpToFocus() {
    final int? focus = _state.focusIndex;
    if (focus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) return;
      final BuildContext? context = _keys[focus]?.currentContext;
      if (context != null) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: Duration(milliseconds: 300),
            alignment: 0.35,
          ),
        );
      }
      _state.clearFocus();
    });
  }

  Future<void> _applyVoice() async {
    final Settings settings = _state.settings;
    await _voice.configure(
      rate: settings.rate,
      pitch: settings.pitch,
      voiceName: settings.voiceName,
    );
  }

  Future<void> _checkClipboard() async {
    try {
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
      final String text = (data?.text ?? '').trim();
      if (!mounted) return;
      if (text.length < 20 || text == _dismissedClip) return;
      setState(() => _clip = text);
    } catch (_) {
      // مفيش كليبورد، أو مش مسموح: مفيش شيب.
    }
  }

  void _dismissClip() {
    setState(() {
      _dismissedClip = _clip ?? '';
      _clip = null;
    });
  }

  void _scrollEnd() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  // ------------------------------ إرسال ------------------------------

  Future<void> _attach() async {
    if (_sending) return;
    // بنتأكد من الموديل الشغال قبل ما نفتح المعرض أصلاً.
    if (!_state.settings.activeVision) {
      setState(() => _error = kNoVisionMessage());
      return;
    }
    try {
      final PickedPhoto? photo = await _photos.pick();
      if (!mounted || photo == null) return;
      setState(() {
        _pending = photo;
        _error = null;
      });
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  Future<void> _send([String? preset]) async {
    String text = (preset ?? _input.text).trim();
    final PickedPhoto? photo = preset == null ? _pending : null;
    if ((text.isEmpty && photo == null) || _sending) return;
    if (photo != null && _editing == null) {
      if (!_state.settings.activeVision) {
        // مفيش إرسال. الصورة بتفضل مرفقة لحد ما يغيّر النموذج.
        setState(() => _error = kNoVisionMessage());
        return;
      }
      if (text.isEmpty) text = l.t('اشرحلي الصورة دي.', 'Describe this image.');
    }
    if (text.isEmpty) return;
    if (preset == null) _input.clear();
    final int? editing = _editing;
    if (editing != null) {
      setState(() {
        _editing = null;
        _pending = null;
      });
      await _state.editMessage(editing, text);
      _scrollEnd();
      await _reply();
      return;
    }
    if (photo != null) setState(() => _pending = null);
    await _ask(text, photo: photo);
  }

  /// بيضيف رسالة المستخدم وبعدين بيروح يجيب الرد.
  Future<void> _ask(String text, {PickedPhoto? photo}) async {
    await _state.addMessage(
      Msg(
        'user',
        text,
        at: DateTime.now(),
        image: photo?.bytes,
        imageMime: photo?.mime ?? 'image/jpeg',
      ),
      epoch: _state.epoch,
    );
    _scrollEnd();
    await _reply();
  }

  String _lastUserText() {
    for (final Msg m in _messages.reversed) {
      if (m.fromUser) return m.text;
    }
    return '';
  }

  /// بيطلب الرد على الشات زي ما هو.
  Future<void> _reply() async {
    final int epoch = _state.epoch;
    final CancelToken cancel = CancelToken();
    _cancel = cancel;
    setState(() {
      _error = null;
      _note = null;
      _sending = true;
    });
    try {
      final Reply reply = await _api.ask(
        settings: _state.settings,
        messages: _messages,
        system: _state.systemInstruction,
        attachImages: true,
        cancel: cancel,
      );
      // الهوية اتغيرت والرد ده بتاع حد تاني: مبيتكتبش ومبيتقالش.
      if (!mounted || _state.epoch != epoch || cancel.cancelled) return;
      final String shown = cleanReply(reply.text, userText: _lastUserText());
      await _state.addMessage(Msg('model', shown, at: DateTime.now()), epoch: epoch);
      if (!mounted || _state.epoch != epoch) return;
      setState(() => _note = reply.note);
      _scrollEnd();
      if (!_muted) await _voice.speak(shown);
      unawaited(_learn(epoch));
      if (_handsFree) unawaited(_listenOnce());
    } on StoppedException {
      // المستخدم وقّف الرد: مفيش رسالة بتتضاف ومفيش خطأ بيتعرض.
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
      if (_handsFree) await _state.setHandsFree(false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = l.t('حصلت مشكلة مش متوقعة. جرّب تاني.', 'Something unexpected happened. Try again.'));
      if (_handsFree) await _state.setHandsFree(false);
    } finally {
      if (identical(_cancel, cancel)) _cancel = null;
      if (mounted && _sending) setState(() => _sending = false);
    }
  }

  /// بيوقف الرد اللي بيتكتب دلوقتي. الطلب بيتم رميه، ومفيش رسالة بتتضاف.
  void _stop() {
    final CancelToken? cancel = _cancel;
    if (cancel == null && !_sending) return;
    cancel?.cancel();
    unawaited(_voice.stopSpeaking());
    if (!mounted) return;
    setState(() {
      _sending = false;
      _note = l.t('الرد اتوقف.', 'Reply stopped.');
    });
  }

  /// بعد كل رد: نسأل الموديل لو فيه حقيقة جديدة عن المستخدم نحفظها.
  Future<void> _learn([int? epoch]) async {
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

  // ------------------------------ الصوت ------------------------------

  Future<void> _listenOnce() async {
    if (!_handsFree) return;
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
        _error = l.t('المايك مش متاح. اتأكد إن التطبيق واخد صلاحية المايك.', 'Microphone unavailable. Make sure the app has the mic permission.');
        _listening = false;
      });
      await _state.setHandsFree(false);
      return;
    }
    setState(() => _listening = true);
  }

  Future<void> _mic() async {
    if (_handsFree) {
      await _stopHandsFree();
      return;
    }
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
        _error = l.t('المايك مش متاح. اتأكد إن التطبيق واخد صلاحية المايك.', 'Microphone unavailable. Make sure the app has the mic permission.');
        _listening = false;
      });
      return;
    }
    setState(() => _listening = true);
  }

  Future<void> _toggleHandsFree() async {
    if (_handsFree) {
      await _stopHandsFree();
      return;
    }
    await _state.setHandsFree(true);
    await _listenOnce();
  }

  Future<void> _stopHandsFree() async {
    await _state.setHandsFree(false);
    await _voice.stopListening();
    await _voice.stopSpeaking();
    if (mounted) setState(() => _listening = false);
  }

  Future<void> _toggleMute() async {
    await _state.setMuted(!_muted);
    if (_muted) await _voice.stopSpeaking();
  }

  // ------------------------------ أفعال الرسايل ------------------------------

  void _messageMenu(int index) {
    if (index < 0 || index >= _messages.length) return;
    final Msg message = _messages[index];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: Icon(Icons.copy_all_outlined),
              title: Text(l.t('نسخ', 'Copy')),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_copy(message.text));
              },
            ),
            ListTile(
              leading: Icon(Icons.translate),
              title: Text(l.t('ترجم', 'Translate')),
              subtitle: Text(l.t('عربي ↔ إنجليزي', 'Arabic to English')),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_translate(message.text));
              },
            ),
            if (message.fromUser)
              ListTile(
                leading: Icon(Icons.edit_outlined),
                title: Text(l.t('تعديل', 'Edit')),
                onTap: () {
                  Navigator.of(context).pop();
                  _startEdit(index);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l.t('الرسالة اتنسخت.', 'Message copied.')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _startEdit(int index) {
    if (index < 0 || index >= _messages.length) return;
    if (!_messages[index].fromUser) return;
    setState(() {
      _editing = index;
      _input.text = _messages[index].text;
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
    });
  }

  void _cancelEdit() {
    setState(() {
      _editing = null;
      _input.clear();
    });
  }

  /// ترجمة رسالة لأي اتجاه، والنتيجة بتظهر كرد جديد.
  Future<void> _translate(String text) async {
    if (text.trim().isEmpty || _sending) return;
    final bool arabic = RegExp(r'[\u0600-\u06FF]').hasMatch(text);
    final String target = arabic ? 'الإنجليزي' : 'العربي';
    await _ask(
      'ترجم الرسالة دي لل$target، وحط الترجمة بس من غير شرح:\n\n${text.trim()}',
    );
  }

  /// تلخيص نص طويل، وبيتقسّم لوحده لو أطول من طلب واحد.
  Future<void> _summarize(String text) async {
    if (text.trim().isEmpty || _sending) return;
    setState(() {
      _clip = null;
      _error = null;
      _sending = true;
    });
    await _state.addMessage(
      Msg('user', l.t('لخص النص الطويل ده في نقاط', 'Summarize this long text in points'), at: DateTime.now()),
    );
    _scrollEnd();
    try {
      final String summary = cleanReply(
        await _api.summarize(
          settings: _state.settings,
          text: text,
          system: _state.systemInstruction,
        ),
      );
      if (!mounted) return;
      await _state.addMessage(Msg('model', summary, at: DateTime.now()));
      if (!mounted) return;
      setState(() => _sending = false);
      _scrollEnd();
      if (!_muted) await _voice.speak(summary);
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _sending = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t('مقدرتش ألخص النص. جرّب تاني.', 'Could not summarize that text. Try again.');
        _sending = false;
      });
    }
  }

  // ------------------------------ الشاشات ------------------------------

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

  void _openPersonas() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => PersonasSheet(state: _state),
    );
  }

  void _openPrompts() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => PromptsSheet(
        state: _state,
        onPick: (String prompt) {
          setState(() {
            _input.text = prompt;
            _input.selection =
                TextSelection.collapsed(offset: prompt.length);
          });
        },
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SettingsScreen(state: _state),
      ),
    );
  }

  void _openSearch() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SearchScreen(state: _state),
      ),
    );
  }

  void _closeHidden() {
    _state.closeHidden();
    _state.startChat();
  }

  GlobalKey _keyFor(int index) =>
      _keys.putIfAbsent(index, () => GlobalKey());

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (BuildContext context, Widget? child) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Persona persona = _state.persona;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Gradient(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: EdgeInsets.fromLTRB(10, 8, 14, 0),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      tooltip: l.t('المحادثات', 'Chats'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _openChats,
                      icon: Icon(Icons.menu, color: Colors.white70),
                    ),
                    Text(
                      kName,
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(width: 8),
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
                      tooltip: _muted ? l.t('شغّل الصوت', 'Unmute') : l.t('اكتم الصوت', 'Mute'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _toggleMute,
                      icon: Icon(
                        _muted ? Icons.volume_off : Icons.volume_up,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Row(
                  children: <Widget>[
                    ActionChip(
                      avatar: Icon(persona.icon, size: 15),
                      label: Text(
                        persona.label,
                        style: TextStyle(fontSize: 12),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: _openPersonas,
                    ),
                    Spacer(),
                    IconButton(
                      tooltip: l.t('بحث في المحادثات', 'Search chats'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _openSearch,
                      icon: Icon(Icons.search,
                          size: 20, color: Colors.white70),
                    ),
                    IconButton(
                      tooltip: l.t('الإعدادات', 'Settings'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _openSettings,
                      icon: Icon(Icons.tune,
                          size: 20, color: Colors.white70),
                    ),
                    IconButton(
                      tooltip: _handsFree
                          ? l.t('وقف الوضع الصوتي', 'Stop voice mode')
                          : l.t('الوضع الصوتي المتواصل', 'Hands-free voice mode'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _toggleHandsFree,
                      icon: Icon(
                        _handsFree ? Icons.record_voice_over : Icons.headphones,
                        size: 20,
                        color: _handsFree ? scheme.primary : Colors.white70,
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
                      EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.lock_outline,
                          size: 15, color: Colors.white54),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.t('شات خفي — مش بيتحفظ ولا بيدخل الذاكرة', 'Hidden chat - not saved, never touches memory'),
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _closeHidden,
                        child: Text(l.t('اقفله', 'Close')),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _messages.isEmpty
                    ? SizedBox.shrink()
                    : ListView(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(14, 10, 14, 10),
                        children: <Widget>[
                          for (int index = 0;
                              index < _messages.length;
                              index++)
                            KeyedSubtree(
                              key: _keyFor(index),
                              child: Bubble(
                                message: _messages[index],
                                highlight: index == _state.focusIndex,
                                onLongPress: () => _messageMenu(index),
                              ),
                            ),
                        ],
                      ),
              ),
              if (_sending)
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text(
                        l.t('بيكتب…', 'Writing…'),
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      SizedBox(width: 4),
                      TextButton.icon(
                        key: const Key('stopReply'),
                        onPressed: _stop,
                        icon: Icon(Icons.stop_circle_outlined, size: 18),
                        label: Text(l.t('وقّف', 'Stop')),
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Column(
                    children: <Widget>[
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.error, fontSize: 12),
                      ),
                      if (_error == kNoVisionMessage())
                        TextButton(
                          key: const Key('pickVisionModel'),
                          onPressed: _openModels,
                          child: Text(
                            l.t('غيّر النموذج', 'Change the model'),
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                )
              else if (_state.saveError != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _state.saveError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                )
              else if (_note != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _note!,
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                ),
              if (_handsFree)
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _stopHandsFree,
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        padding: EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: Icon(Icons.stop_circle_outlined, size: 20),
                      label: Text(l.t('وقف الوضع الصوتي', 'Stop voice mode')),
                    ),
                  ),
                ),
              if (_clip != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(12, 4, 4, 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.content_paste,
                            size: 16, color: Colors.white54),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l.t(
                              'في الكليبورد نص: ${_clip!.replaceAll('\n', ' ').substring(0, math.min(40, _clip!.length))}…',
                              'Clipboard: ${_clip!.replaceAll('\n', ' ').substring(0, math.min(40, _clip!.length))}…',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            final String text = _clip!;
                            _dismissClip();
                            unawaited(_ask('اشرح النص ده بالتفصيل:\n\n$text'));
                          },
                          child: Text(l.t('اشرح', 'Explain')),
                        ),
                        TextButton(
                          onPressed: () {
                            final String text = _clip!;
                            unawaited(_summarize(text));
                          },
                          child: Text(l.t('لخص', 'Summarize')),
                        ),
                        IconButton(
                          tooltip: l.t('تجاهل', 'Dismiss'),
                          visualDensity: VisualDensity.compact,
                          onPressed: _dismissClip,
                          icon: Icon(Icons.close, size: 16),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_editing != null)
                Container(
                  width: double.infinity,
                  color: scheme.primary.withValues(alpha: 0.18),
                  padding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.edit_outlined,
                          size: 15, color: Colors.white70),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.t('بتعدل رسالتك — اللي بعدها هيتشال', 'Editing your message - what follows will be removed'),
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _cancelEdit,
                        child: Text(l.t('إلغاء', 'Cancel')),
                      ),
                    ],
                  ),
                ),
              if (_pending != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Stack(
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            _pending!.bytes,
                            key: const Key('pendingImage'),
                            height: 72,
                            width: 72,
                            fit: BoxFit.cover,
                          ),
                        ),
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: GestureDetector(
                            key: const Key('removePhoto'),
                            onTap: () => setState(() => _pending = null),
                            child: const CircleAvatar(
                              radius: 11,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close, size: 14, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Composer(
                controller: _input,
                listening: _listening,
                busy: _sending,
                onSend: () => _send(),
                onStop: _stop,
                onMic: _mic,
                onPrompts: _openPrompts,
                onAttach: _attach,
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
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.auto_awesome, size: 14, color: Colors.white70),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            SizedBox(width: 2),
            Icon(Icons.expand_more, size: 16, color: Colors.white70),
          ],
        ),
      ),
    );
  }
}

/// فقاعة رسالة واحدة.
class Bubble extends StatelessWidget {
  const Bubble({
    super.key,
    required this.message,
    this.onLongPress,
    this.highlight = false,
  });

  final Msg message;
  final VoidCallback? onLongPress;

  /// الرسالة اللي وصلنالها من البحث.
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final bool mine = message.fromUser;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          margin: EdgeInsets.symmetric(vertical: 5),
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.82,
          ),
          // تدرّج جوه الفقاعة بيفصلها عن خلفية الصفحة، بدل اللون الواحد
          // اللي كان بيبان ملزوق في الخلفية.
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: mine
                  ? <Color>[
                      scheme.primary.withValues(alpha: 0.95),
                      scheme.primary.withValues(alpha: 0.55),
                    ]
                  : <Color>[
                      Colors.white.withValues(alpha: 0.18),
                      Colors.white.withValues(alpha: 0.07),
                    ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: highlight
                  ? Colors.amberAccent
                  : Colors.white.withValues(alpha: 0.12),
              width: highlight ? 2 : 1,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    const TextStyle style = TextStyle(color: Colors.white, fontSize: 15, height: 1.5);
    final List<Widget> kids = <Widget>[];
    if (message.image != null) {
      kids.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              message.image!,
              key: const Key('bubbleImage'),
              width: 220,
              fit: BoxFit.cover,
              errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                  Text(l.t('الصورة مش بتتعرض.', 'The image cannot be shown.'), style: style),
            ),
          ),
        ),
      );
    } else if (message.hadImage) {
      kids.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            l.t('صورة (مش محفوظة بعد قفل التطبيق)', 'Image (not kept after the app closes)'),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ),
      );
    }
    final List<ReplyPart> parts =
        message.fromUser ? <ReplyPart>[ReplyPart.text(message.text)] : parseReply(message.text);
    bool anyCode = false;
    for (final ReplyPart part in parts) {
      if (part.isCode) {
        anyCode = true;
        kids.add(CodeCard(part: part));
      } else {
        kids.add(Text(part.text, style: style));
      }
    }
    if (anyCode) {
      kids.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            l.t('الكود ده ماتشغّلش ولا اتجمّع هنا. راجعه وجرّبه قبل ما تعتمد عليه.', 'This code was not run or compiled here. Review and test it before relying on it.'),
            key: const Key('codeNotRun'),
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ),
      );
    }
    if (kids.length == 1) return kids.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: kids,
    );
  }
}

/// كارت ملف كود: الاسم، اللغة، ونسخ الملف لوحده.
class CodeCard extends StatelessWidget {
  const CodeCard({super.key, required this.part});

  final ReplyPart part;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      part.name,
                      key: const Key('codeName'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(part.lang, key: const Key('codeLang'), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                ),
                TextButton.icon(
                  key: const Key('copyFile'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: part.text));
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(
                        content: Text(l.t('اتنسخ الكود (${part.name})', 'Code copied (${part.name})')),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_all_outlined, size: 16),
                  label: Text(l.t('نسخ الكود', 'Copy code'), style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: SelectableText(
                part.text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// الكبسولة اللي تحت: كتابة، مكتبة، مايك، وإرسال.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.listening,
    required this.busy,
    required this.onSend,
    required this.onMic,
    this.onStop,
    this.onPrompts,
    this.onAttach,
  });

  final VoidCallback? onAttach;
  final TextEditingController controller;
  final bool listening;
  final bool busy;
  final VoidCallback onSend;

  /// بيتنادى بدل [onSend] وهو بيولّد رد.
  final VoidCallback? onStop;
  final VoidCallback onMic;
  final VoidCallback? onPrompts;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          children: <Widget>[
            IconButton.filled(
              tooltip: listening ? l.t('اقفل المايك', 'Stop mic') : l.t('اتكلم', 'Speak'),
              onPressed: onMic,
              style: IconButton.styleFrom(
                backgroundColor: listening
                    ? scheme.error
                    : scheme.primary.withValues(alpha: 0.9),
              ),
              icon: Icon(
                listening ? Icons.stop : Icons.mic_none,
                color: Colors.white,
              ),
            ),
            if (onAttach != null)
              IconButton(
                key: const Key('attachPhoto'),
                tooltip: l.t('صورة من المعرض', 'Photo from gallery'),
                visualDensity: VisualDensity.compact,
                onPressed: busy ? null : onAttach,
                icon: Icon(Icons.add_photo_alternate_outlined,
                    size: 22, color: Colors.white70),
              ),
            if (onPrompts != null)
              IconButton(
                tooltip: l.t('المكتبة', 'Library'),
                visualDensity: VisualDensity.compact,
                onPressed: onPrompts,
                icon: Icon(Icons.bookmark_border,
                    size: 20, color: Colors.white70),
              ),
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (String _) => onSend(),
                minLines: 1,
                maxLines: 5,
                style: TextStyle(color: Colors.white, fontSize: 15),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: l.t('اكتب سؤالك…', 'Type your question…'),
                  hintStyle: TextStyle(color: Colors.white38),
                ),
              ),
            ),
            IconButton(
              key: const Key('sendOrStop'),
              tooltip: busy
                  ? l.t('وقّف الرد', 'Stop the reply')
                  : l.t('ابعت', 'Send'),
              onPressed: busy ? onStop : onSend,
              icon: Icon(
                busy ? Icons.stop_circle_outlined : Icons.send,
                color: busy ? Colors.white : Colors.white,
              ),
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

class ChatsSheet extends StatelessWidget {
  const ChatsSheet({super.key, required this.state});

  final AppState state;

  Future<void> _confirmDelete(BuildContext context, Chat chat) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(l.t('تحذف المحادثة؟', 'Delete this chat?')),
        content: Text(l.t('متأكد إنك عايز تحذف "${chat.title}"؟ مش هترجع تاني.', 'Delete "${chat.title}"? It will not come back.')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.t('احذف', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await state.deleteChat(chat.id);
  }

  Future<void> _copyChat(BuildContext context, Chat chat) async {
    await Clipboard.setData(ClipboardData(text: state.chatToText(chat)));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l.t('المحادثة اتنسخت كنص.', 'Chat copied as text.'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Chat> chats = state.chats;
    final Chat? current = state.chat;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          ListTile(
            leading: Icon(Icons.add_comment_outlined),
            title: Text(l.t('شات جديد', 'New chat')),
            onTap: () {
              state.startChat();
              Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: Icon(Icons.lock_outline),
            title: Text(l.t('شات خفي', 'Hidden chat')),
            subtitle: Text(l.t('مش بيتحفظ ولا بيدخل الذاكرة', 'Not saved, never touches memory')),
            onTap: () {
              state.openHidden();
              Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: Icon(Icons.psychology_outlined),
            title: Text(l.t('ذاكرة Jostarika', 'Jostarika memory')),
            subtitle: Text(l.t('اللي المساعد فاكره عنك', 'What Jostarika remembers about you')),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) => MemoryScreen(state: state),
                ),
              );
            },
          ),
          if (current != null && !state.hidden)
            ListTile(
              leading: Icon(Icons.ios_share),
              title: Text(l.t('انسخ المحادثة الحالية كنص', 'Copy this chat as text')),
              subtitle: Text(l.t('تلزقها في أي مكان', 'Paste it anywhere')),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_copyChat(context, current));
              },
            ),
          Divider(height: 1),
          if (chats.isEmpty)
            ListTile(
              leading: Icon(Icons.history, color: Colors.white38),
              title: Text(l.t('مفيش محادثات محفوظة لسه', 'No saved chats yet')),
            ),
          for (final Chat chat in chats)
            ListTile(
              leading: Icon(Icons.chat_bubble_outline),
              title: Text(
                chat.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(formatWhen(chat.updatedAt)),
              onLongPress: () => _copyChat(context, chat),
              trailing: IconButton(
                tooltip: l.t('احذف', 'Delete'),
                onPressed: () => _confirmDelete(context, chat),
                icon: Icon(Icons.delete_outline, size: 20),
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
// الأوضاع
// ---------------------------------------------------------------------------

class PersonasSheet extends StatelessWidget {
  const PersonasSheet({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              l.t('الوضع', 'Mode'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          for (final Persona persona in kPersonas)
            ListTile(
              leading: Icon(
                persona.icon,
                color: persona.id == state.persona.id
                    ? scheme.primary
                    : Colors.white54,
              ),
              title: Text(persona.label),
              subtitle: Text(
                persona.instruction,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: persona.id == state.persona.id
                  ? Icon(Icons.check_circle, color: scheme.primary)
                  : null,
              onTap: () {
                // الوضع بيتطبق في الذاكرة فوراً، والشيت بيقفل على طول.
                // قبل كده كان بيستنى كتابة كل المفاتيح على الجهاز، ولو
                // الكتابة رمت خطأ الشيت كان بيفضل مفتوح والشات يتلخبط.
                Navigator.of(context).pop();
                unawaited(state.selectPersona(persona.id));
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
      SnackBar(content: Text(l.t('الذاكرة اتحفظت.', 'Memory saved.'))),
    );
    Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(l.t('تمسح الذاكرة؟', 'Clear the memory?')),
        content: Text(l.t('هيتشال كل اللي المساعد فاكره عنك. مش هيرجع تاني.', 'Everything Jostarika remembers about you will be erased. It will not come back.')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.t('امسح', 'Clear')),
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
      appBar: AppBar(title: Text(l.t('ذاكرة Jostarika', 'Jostarika memory'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          Text(
            l.t('اللي بتكتبه هنا بيتبعت مع كل رسالة، فالمساعد بيفضل فاكرك.', 'What you write here is sent with every message, so Jostarika keeps remembering you.'),
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
          SizedBox(height: 16),
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: l.t('اسمك', 'Your name'),
              border: OutlineInputBorder(),
            ),
          ),
          SizedBox(height: 16),
          TextField(
            controller: _notes,
            minLines: 6,
            maxLines: 14,
            decoration: InputDecoration(
              labelText: l.t('سطور عنه', 'Notes about you'),
              hintText: l.t('سطر لكل حاجة فاكرها عنه', 'One line per thing to remember'),
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(l.t('احفظ', 'Save')),
          ),
          SizedBox(height: 10),
          OutlinedButton(
            onPressed: _clear,
            child: Text(l.t('امسح الذاكرة', 'Clear memory')),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// مكتبة الطلبات السريعة
// ---------------------------------------------------------------------------

class PromptsSheet extends StatelessWidget {
  const PromptsSheet({super.key, required this.state, this.onPick});

  final AppState state;
  final ValueChanged<String>? onPick;

  Future<void> _edit(BuildContext context, {int? index}) async {
    final TextEditingController controller = TextEditingController(
      text: index == null ? '' : state.settings.prompts[index],
    );
    final String? value = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(index == null ? l.t('طلب سريع جديد', 'New quick prompt') : l.t('عدّل الطلب', 'Edit prompt')),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: l.t('مثلاً: لخص آخر رسالة في 3 نقاط', 'e.g. summarize the last message in 3 points'),
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(l.t('احفظ', 'Save')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    if (index == null) {
      await state.addPrompt(value);
    } else {
      await state.updatePrompt(index, value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<String> prompts = state.settings.prompts;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              l.t('المكتبة', 'Library'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          ListTile(
            leading: Icon(Icons.add),
            title: Text(l.t('ضيف طلب سريع', 'Add a quick prompt')),
            onTap: () => _edit(context),
          ),
          if (prompts.isEmpty)
            ListTile(
              leading: Icon(Icons.bookmark_border, color: Colors.white38),
              title: Text(l.t('مفيش طلبات محفوظة لسه', 'No saved prompts yet')),
            ),
          for (int index = 0; index < prompts.length; index++)
            ListTile(
              leading: Icon(Icons.bookmark_border),
              title: Text(prompts[index]),
              onTap: () {
                onPick?.call(prompts[index]);
                Navigator.of(context).pop();
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: l.t('عدّل', 'Edit'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _edit(context, index: index),
                    icon: Icon(Icons.edit_outlined, size: 18),
                  ),
                  IconButton(
                    tooltip: l.t('احذف', 'Delete'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => state.deletePrompt(index),
                    icon: Icon(Icons.delete_outline, size: 18),
                  ),
                ],
              ),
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
        title: Text(l.t('تحذف النموذج؟', 'Delete this model?')),
        content: Text(l.t('هيتشال "${model.title}" من القايمة، والمفتاح بتاعه هيتنسى.', '"${model.title}" will be removed and its key forgotten.')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.t('احذف', 'Delete')),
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
          Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Text(
              l.t('النماذج', 'Models'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          ModelRow(
            title: l.t(kFreeTitle, 'Free'),
            subtitle: kFreeSubtitle,
            badge: l.t('مجاني', 'Free'),
            active: settings.usingFree,
            onTap: () {
              Navigator.of(context).pop();
              unawaited(state.selectModel(kFreeId));
            },
          ),
          for (final Model model in settings.models)
            ModelRow(
              title: model.title,
              subtitle: model.subtitle,
              badge: model.badge,
              active: model.id == settings.activeId,
              onTap: () {
                Navigator.of(context).pop();
                unawaited(state.selectModel(model.id));
              },
              onDelete: () => _confirmDelete(context, model),
            ),
          Divider(height: 1),
          ListTile(
            leading: Icon(Icons.add_circle_outline),
            title: Text(l.t('ضيف نموذج بمفتاح', 'Add a model with a key')),
            subtitle: Text(l.t('الاسم، الرابط، اسم الموديل، والمفتاح', 'Name, base URL, model id and key')),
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
          ListTile(
            leading: Icon(Icons.info_outline),
            title: Text(l.t('الرسايل بتمر على سيرفر المزوّد', 'Messages go through the provider')),
            subtitle: Text(
              l.t('المزوّد المجاني طرف تالت بيشوف رسايلك. مفتاحك بيروح لمزوّده بس. لو المفتاح مرفوض أو اسم الموديل غلط، التطبيق بيوقف ويقولك السبب ومبيبعتش رسالتك لحد تاني. التحويل للمزوّدين المجانيين (Pollinations ثم APIAIFree ثم StoneCH) بيحصل بس لو الشبكة أو سيرفر المزوّد وقع. متبعتش حاجة خاصة لو مش مرتاح.', 'The free provider is a third party that sees your messages. Your key goes only to its own provider. If the key is rejected or the model id is wrong, the app stops and tells you why; your message is not sent anywhere else. Falling back to free providers (Pollinations, then APIAIFree, then StoneCH) happens only when the network or the provider server is down. Do not send anything private if that bothers you.'),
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
          SizedBox(width: 8),
          Container(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white24),
            ),
            child: Text(
              badge,
              style: TextStyle(fontSize: 11, color: Colors.white70),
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
        style: TextStyle(fontSize: 12),
      ),
      trailing: onDelete == null
          ? null
          : IconButton(
              tooltip: l.t('احذف', 'Delete'),
              onPressed: onDelete,
              icon: Icon(Icons.delete_outline, size: 20),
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
  final TextEditingController _name = TextEditingController(text: 'OpenAI');
  final TextEditingController _url = TextEditingController();
  final TextEditingController _model =
      TextEditingController(text: kVendors.first.defaultModel);
  final TextEditingController _key = TextEditingController();
  Vendor _vendor = kVendors.first;
  bool _visionTouched = false;
  bool _visionValue = false;
  bool _showKey = false;
  bool _saving = false;
  bool _testing = false;
  String? _error;
  String? _tested;

  @override
  void initState() {
    super.initState();
    _model.addListener(_modelChanged);
    _key.addListener(_keyChanged);
  }

  void _modelChanged() {
    if (mounted && !_visionTouched) setState(() {});
  }

  void _keyChanged() {
    if (mounted) setState(() {});
  }

  /// القيمة اللي بتتحفظ: null معناها "احسبها من المزوّد والاسم" لحد ما
  /// المستخدم يلمس المفتاح بنفسه.
  bool? get _visionOverride => _visionTouched ? _visionValue : null;

  bool get _vision => _visionOverride ?? visionDefault(_vendor.id, _model.text);

  /// لو شكل المفتاح بتاع مزوّد تاني، بنقول للمستخدم قبل ما يحفظ.
  Vendor? get _keyVendorGuess {
    final String? guess = vendorForKey(_key.text);
    if (guess == null || guess == _vendor.id) return null;
    return vendorById(guess);
  }

  @override
  void dispose() {
    _model.removeListener(_modelChanged);
    _key.removeListener(_keyChanged);
    _name.dispose();
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  void _pickVendor(Vendor vendor) {
    setState(() {
      _vendor = vendor;
      _visionTouched = false;
      _model.text = vendor.defaultModel;
      _name.text = vendor.label;
      _error = null;
      _tested = null;
    });
  }

  String get _baseUrl => _vendor.needsUrl ? _url.text.trim() : _vendor.baseUrl;

  void _openVendors(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                l.t('اختار المزوّد', 'Pick a provider'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final Vendor vendor in kVendors)
              ListTile(
                leading: Icon(
                  vendor.id == _vendor.id
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: vendor.id == _vendor.id ? Colors.white : Colors.white38,
                ),
                title: Text(vendor.label),
                subtitle: vendor.defaultModel.isEmpty
                    ? null
                    : Text(
                        vendor.defaultModel,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontSize: 11),
                      ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _pickVendor(vendor);
                },
              ),
          ],
        ),
      ),
    );
  }

  /// بيرجّع رسالة عربي لو فيه حقل ناقص أو غلط.
  String? _check() {
    if (_key.text.trim().isEmpty) {
      return l.t('اكتب المفتاح.', 'Type the key.');
    }
    if (_model.text.trim().isEmpty) {
      return l.t(
        'اكتب اسم الموديل زي ما المزوّد بيطلبه.',
        'Type the model id exactly as the provider wants it.',
      );
    }
    if (_vendor.needsUrl) {
      final String url = _url.text.trim();
      if (url.isEmpty) {
        return l.t(
          'اكتب رابط الـAPI، زي https://api.example.com/v1/chat/completions',
          'Type the API URL, e.g. https://api.example.com/v1/chat/completions',
        );
      }
      final String? bad = ChatApi.urlProblem(url);
      if (bad != null) return bad;
    }
    return null;
  }

  Provider _draft() => Provider(
        name: _name.text.trim().isEmpty ? _vendor.label : _name.text.trim(),
        url: _baseUrl,
        apiKey: _key.text.trim(),
        model: _model.text.trim(),
        kind: _vendor.kind,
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
        _error = l.t(
          'مقدرتش أختبر النموذج. جرّب تاني.',
          'Could not test the model. Try again.',
        );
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
    try {
      await widget.state.addModel(
        name: _name.text,
        baseUrl: _baseUrl,
        model: _model.text,
        apiKey: _key.text,
        kind: _vendor.kind,
        provider: _vendor.id,
        visionOverride: _visionOverride,
      );
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _saving = false;
      });
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l.t('النموذج اتضاف وبقى هو الشغال.', 'Model added and set as active.'),
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(l.t('نموذج بمفتاح', 'Model with a key'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white24),
              borderRadius: BorderRadius.circular(6),
            ),
            child: ListTile(
              key: const Key('providerPicker'),
              leading: const Icon(Icons.dns_outlined),
              title: Text(l.t('المزوّد', 'Provider')),
              subtitle: Text(_vendor.label),
              trailing: const Icon(Icons.expand_more),
              onTap: () => _openVendors(context),
            ),
          ),
          const SizedBox(height: 12),
          if (_vendor.models.isNotEmpty) ...<Widget>[
            Text(
              l.t('موديلات مقترحة', 'Suggested models'),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: <Widget>[
                for (final String id in _vendor.models)
                  ActionChip(
                    label: Text(id, style: const TextStyle(fontSize: 11)),
                    onPressed: () => setState(() => _model.text = id),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (_vendor.needsUrl) ...<Widget>[
            TextField(
              controller: _url,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: l.t('رابط الـAPI', 'API URL'),
                hintText: 'https://api.example.com/v1/chat/completions',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _model,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: l.t('اسم الموديل', 'Model id'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            textDirection: TextDirection.ltr,
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: l.t('المفتاح', 'Key'),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _showKey
                    ? l.t('اخفي المفتاح', 'Hide key')
                    : l.t('ورّي المفتاح', 'Show key'),
                onPressed: () => setState(() => _showKey = !_showKey),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              ),
            ),
          ),
          if (_keyVendorGuess != null) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Icon(Icons.info_outline, size: 16, color: Colors.amberAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.t(
                      'المفتاح ده شكله مفتاح ${_keyVendorGuess!.label}. لو هو كده، اختار المزوّد الصح، وإلا الطلب هيرجع بمفتاح مرفوض.',
                      'This key looks like a ${_keyVendorGuess!.label} key. If it is, pick that provider, or the request will come back as a rejected key.',
                    ),
                    key: const Key('keyShapeHint'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.amberAccent,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _pickVendor(_keyVendorGuess!),
                  child: Text(l.t('استخدمه', 'Use it')),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: l.t('اسم يظهر في القايمة', 'Name shown in the list'),
              border: const OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
          ],
          if (_tested != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              l.t('رد النموذج: $_tested', 'Model replied: $_tested'),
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
                  label: Text(l.t('جرّبه', 'Test it')),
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
                      : Text(l.t('احفظ', 'Save')),
                ),
              ),
            ],
          ),
          SwitchListTile(
            key: const Key('visionSwitch'),
            contentPadding: EdgeInsets.zero,
            value: _vision,
            onChanged: (bool v) => setState(() {
              _visionTouched = true;
              _visionValue = v;
            }),
            title: Text(l.t('الموديل ده بيقبل صور', 'This model accepts images')),
            subtitle: Text(
              l.t(
                'بيتفعّل لوحده للموديلات اللي وثائق المزوّد بتأكد إنها بتقبل صور. لو فعّلته بنفسك ومش مدعوم، المزوّد هيرفض الطلب.',
                'On by default only for models the provider docs confirm. If you turn it on and the model does not support images, the provider will reject the request.',
              ),
              style: const TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            l.t(
              'المفتاح بيتخزن مشفّر في التخزين الآمن بالجهاز، وبيتبعت بـHTTPS لمزوّده بس.',
              'The key is kept encrypted in the device secure storage and sent over HTTPS to its own provider only.',
            ),
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          const SizedBox(height: 8),
          Text(
            l.t(
              'تنبيه: مفتاحك بيتبعت لمزوّده بس. لو المفتاح اترفض أو اسم الموديل غلط، التطبيق بيوقف ويقولك السبب. التحويل لمزوّدين مجانيين تانيين (Pollinations ثم APIAIFree ثم StoneCH) بيحصل بس لو الشبكة أو سيرفر المزوّد وقع.',
              'Note: your key goes only to its own provider. If the key is rejected or the model id is wrong, the app stops and tells you why. Falling back to other free providers (Pollinations, then APIAIFree, then StoneCH) happens only when the network or the provider server is down.',
            ),
            key: const Key('fallbackNote'),
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الإعدادات
// ---------------------------------------------------------------------------

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state, this.voice, this.auth});

  final AppState state;
  final Voice? voice;
  final AccountAuth? auth;

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (BuildContext context) => screen),
    );
  }

  void _sheet(BuildContext context, Widget sheet) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => sheet,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Settings settings = state.settings;
    return Scaffold(
      appBar: AppBar(title: Text(l.t('الإعدادات', 'Settings'))),
      body: ListenableBuilder(
        listenable: state,
        builder: (BuildContext context, Widget? child) => ListView(
          children: <Widget>[
            ListTile(
              leading: Icon(state.persona.icon),
              title: Text(l.t('الوضع', 'Mode')),
              subtitle: Text(state.persona.label),
              onTap: () => _sheet(context, PersonasSheet(state: state)),
            ),
            ListTile(
              leading: Icon(Icons.tune),
              title: Text(l.t('تعليمات المساعد', 'Assistant instructions')),
              subtitle: Text(
                settings.instructionIsCustom
                    ? l.t('معدّلة بإيدك', 'Edited by you')
                    : l.t('الافتراضية (تقدر تغيّرها من غير build)', 'Default (change it without a rebuild)'),
              ),
              onTap: () =>
                  _push(context, InstructionScreen(state: state)),
            ),
            ListTile(
              leading: Icon(Icons.record_voice_over),
              title: Text(l.t('الصوت', 'Voice')),
              subtitle: Text(
                l.t(
                  'السرعة ${settings.rate.toStringAsFixed(2)} · '
                      'الحدّة ${settings.pitch.toStringAsFixed(1)}',
                  'Speed ${settings.rate.toStringAsFixed(2)} · '
                      'Pitch ${settings.pitch.toStringAsFixed(1)}',
                ),
              ),
              onTap: () => _push(
                context,
                VoiceScreen(state: state, voice: voice),
              ),
            ),
            ListTile(
              leading: Icon(Icons.bookmark_border),
              title: Text(l.t('مكتبة الطلبات', 'Prompt library')),
              subtitle: Text(l.t('${settings.prompts.length} طلب محفوظ', '${settings.prompts.length} saved prompts')),
              onTap: () => _sheet(context, PromptsSheet(state: state)),
            ),
            ListTile(
              leading: Icon(Icons.psychology_outlined),
              title: Text(l.t('الذاكرة', 'Memory')),
              subtitle: Text(
                state.profile.isEmpty ? l.t('فاضية', 'Empty') : l.t('فيها ${state.profile.notes.length} سطر', '${state.profile.notes.length} notes'),
              ),
              onTap: () => _push(context, MemoryScreen(state: state)),
            ),
            ListTile(
              key: const Key('devChat'),
              leading: Icon(Icons.code),
              title: Text(l.t('شات المبرمجين', 'Developer chat')),
              subtitle: Text(l.t('محادثة جديدة، الكود ملفات وكل ملف ليه نسخ', 'New chat, code as files with a copy button each')),
              onTap: () async {
                await state.startDeveloperChat();
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
            AccountTile(state: state, auth: auth),
            ListTile(
              leading: Icon(Icons.image_outlined),
              title: Text(l.t('توليد صورة', 'Generate an image')),
              subtitle: Text(
                settings.activeCanGenerateImages
                    ? l.t(
                        'بمفتاح ${settings.active!.vendor.label}، مدفوع بحسب استهلاكك',
                        'With a ${settings.active!.vendor.label} key, paid by your usage',
                      )
                    : kNoImageGenMessage(
                        settings.active?.vendor.label ?? settings.label,
                      ),
                key: const Key('imageGenTile'),
                style: const TextStyle(fontSize: 12),
              ),
              onTap: () => _push(context, ImageGenScreen(state: state)),
            ),
            ListTile(
              leading: Icon(Icons.auto_awesome),
              title: Text(l.t('النماذج', 'Models')),
              subtitle: Text(state.settings.label),
              onTap: () => _sheet(context, ModelsSheet(state: state)),
            ),
            ListTile(
              leading: const Icon(Icons.language),
              title: Text(l.t('اللغة', 'Language')),
              subtitle: Text(settings.arabic ? l.t('عربي', 'Arabic') : 'English'),
              trailing: SegmentedButton<String>(
                segments: <ButtonSegment<String>>[
                  ButtonSegment<String>(
                    value: 'ar',
                    label: Text(l.t('عربي', 'Arabic')),
                  ),
                  const ButtonSegment<String>(value: 'en', label: Text('English')),
                ],
                selected: <String>{settings.language},
                onSelectionChanged: (Set<String> value) =>
                    state.setLanguage(value.first),
              ),
            ),
            Divider(height: 1),
            ListTile(
              leading: Icon(Icons.info_outline),
              title: Text(l.t('عن التطبيق', 'About')),
              subtitle: Text(
                l.t(
                  '$kName — $kTagline. النسخة 1.0.0. '
                      'الرسايل بتمر على سيرفر المزوّد اللي شغال.',
                  '$kName — $kTagline. Version 1.0.0. '
                      'Messages go through the active provider.',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// صف الحساب في الإعدادات.
class AccountTile extends StatefulWidget {
  const AccountTile({super.key, required this.state, this.auth});

  final AppState state;
  final AccountAuth? auth;

  @override
  State<AccountTile> createState() => AccountTileState();
}

class AccountTileState extends State<AccountTile> {
  late final AccountAuth _auth = widget.auth ?? EmailPasswordAuth();

  @override
  Widget build(BuildContext context) {
    final Account? account = widget.state.account;
    if (account != null) {
      return ListTile(
        key: const Key('accountTile'),
        leading: const Icon(Icons.account_circle),
        title: Text(account.email),
        subtitle: Text(l.t('داخل بالحساب ده. الإيميل مش متأكد منه.', 'Signed in. The email is not verified.')),
        trailing: TextButton(
          key: const Key('signOut'),
          onPressed: () async {
            await widget.state.signOut(_auth);
            if (context.mounted) Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
          },
          child: Text(l.t('خروج', 'Sign out')),
        ),
      );
    }
    if (widget.state.guest) {
      return ListTile(
        key: const Key('guestTile'),
        leading: const Icon(Icons.person_outline),
        title: Text(l.t('من غير حساب', 'No account')),
        subtitle: Text(l.t(
          'بتستخدم Jostarika من غير حساب. بياناتك على الموبايل ده بس.',
          'You are using Jostarika without an account. Your data is on this phone only.',
        )),
        trailing: _auth.configured
            ? TextButton(
                key: const Key('guestSignIn'),
                onPressed: () async {
                  await widget.state.leaveGuest();
                  if (context.mounted) Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
                },
                child: Text(l.t('تسجيل الدخول', 'Sign in')),
              )
            : null,
      );
    }
    return ListTile(
      key: const Key('accountTile'),
      leading: const Icon(Icons.account_circle_outlined),
      title: Text(l.t('الحساب', 'Account')),
      subtitle: Text(
        _auth.configured
            ? l.t('مش داخل بحساب.', 'Not signed in.')
            : l.t('الحسابات مش متفعّلة في النسخة دي: محتاجة رابط ومفتاح عام لخدمة الحسابات.', 'Accounts are not enabled in this build: they need a project URL and a public key.'),
      ),
    );
  }
}

/// شاشة إنشاء حساب / تسجيل الدخول بإيميل وباسورد.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.state, this.auth});

  final AppState state;
  final AccountAuth? auth;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late final AccountAuth _auth = widget.auth ?? EmailPasswordAuth();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _pass2 = TextEditingController();
  bool _create = false;
  bool _busy = false;
  bool _show = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    _pass2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_create && _pass.text != _pass2.text) {
      setState(() => _error = l.t('الباسوردين مش زي بعض.', 'The two passwords do not match.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final AuthSession session = _create
          ? await _auth.signUp(_email.text, _pass.text)
          : await _auth.signIn(_email.text, _pass.text);
      // الباسورد اتبعت للخدمة بس. بنمسحه من الشاشة فوراً.
      _pass.clear();
      _pass2.clear();
      await widget.state.completeSignIn(session);
      if (!mounted) return;
      setState(() => _busy = false);
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (BuildContext context, Widget? child) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Gradient(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            children: <Widget>[
              Text(
                kName,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 20),
              if (!_auth.configured)
                Text(
                  l.t(
                    'الحسابات مش متفعّلة في النسخة دي، فمينفعش تنشئ حساب أو تدخل.',
                    'Accounts are not enabled in this build, so you cannot create an account or sign in.',
                  ),
                  key: const Key('authDisabled'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.error),
                )
              else ...<Widget>[
                Text(
                  _create ? l.t('إنشاء حساب', 'Create account') : l.t('تسجيل الدخول', 'Sign in'),
                  key: const Key('authTitle'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 20),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('authEmail'),
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  autocorrect: false,
                  autofillHints: const <String>[AutofillHints.email],
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: l.t('الإيميل', 'Email'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('authPassword'),
                  controller: _pass,
                  enabled: !_busy,
                  obscureText: !_show,
                  enableSuggestions: false,
                  autocorrect: false,
                  textDirection: TextDirection.ltr,
                  autofillHints: <String>[_create ? AutofillHints.newPassword : AutofillHints.password],
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: l.t('الباسورد', 'Password'),
                    suffixIcon: IconButton(
                      key: const Key('togglePassword'),
                      icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                      onPressed: () => setState(() => _show = !_show),
                    ),
                  ),
                ),
                if (_create) ...<Widget>[
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('authPassword2'),
                    controller: _pass2,
                    enabled: !_busy,
                    obscureText: !_show,
                    enableSuggestions: false,
                    autocorrect: false,
                    textDirection: TextDirection.ltr,
                    autofillHints: const <String>[AutofillHints.newPassword],
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: l.t('أكّد الباسورد', 'Confirm password'),
                      helperText: l.t('$kMinPassword حروف على الأقل', 'At least $kMinPassword characters'),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('authSubmit'),
                  onPressed: _busy ? null : _submit,
                  child: Text(
                    _busy
                        ? l.t('لحظة…', 'One moment…')
                        : (_create ? l.t('أنشئ الحساب', 'Create account') : l.t('ادخل', 'Sign in')),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, key: const Key('authError'), textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
                  ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('switchMode'),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _create = !_create;
                            _error = null;
                            _pass.clear();
                            _pass2.clear();
                          }),
                  child: Text(
                    _create
                        ? l.t('عندي حساب: تسجيل الدخول', 'I have an account: Sign in')
                        : l.t('أول مرة؟ إنشاء حساب', 'New here? Create account'),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  l.t(
                    'الإيميل مش بيتأكد منه، ومفيش استرجاع للباسورد: لو نسيته مش هتقدر تدخل الحساب ده. الباسورد بيروح لخدمة الحسابات بس عن طريق HTTPS ومبيتحفظش على موبايلك. محادثاتك وذاكرتك محفوظة على موبايلك ومش بتوصل لخدمة الحسابات، لكن اللي بتبعته للنموذج، ومعاه الذاكرة اللي بتتضاف للرسالة، بيروح لمزوّد النموذج اللي تختاره، والنص ممكن يروح لمزوّد تاني في سلسلة المفاتيح المجانية.',
                    'The email is not verified and there is no password recovery: if you forget the password you cannot get back into this account. The password goes only to the accounts service over HTTPS and is not saved on your phone. Your chats and memory are stored on your phone and do not go to the accounts service, but what you send to the model, together with the memory added to the message, goes to the model provider you choose, and text can go to another provider in the free keyless fallback chain.',
                  ),
                  key: const Key('authNote'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 11, height: 1.5),
                ),
              ],
              const SizedBox(height: 4),
              TextButton(
                key: const Key('guestButton'),
                onPressed: _busy ? null : () => widget.state.continueAsGuest(),
                child: Text(l.t('المتابعة بدون حساب', 'Continue without an account')),
              ),
              TextButton(
                key: const Key('aboutAuth'),
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (BuildContext context) => const AboutSignInScreen(),
                          ),
                        ),
                child: Text(l.t('عن تسجيل الدخول', 'About sign-in')),
              ),
            ],
          ),
        ),
      ),
    );
  }

}

/// بيانات محفوظة على الموبايل من قبل الحسابات: قرار صريح مرة واحدة.
/// مفيش مسح، ومفيش نقل من غير موافقة.
class LocalDataScreen extends StatelessWidget {
  const LocalDataScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Gradient(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  l.t(
                    'فيه محادثات وذاكرة محفوظة على الموبايل ده من قبل الحسابات. تحبها تتحط في الحساب اللي داخل بيه دلوقتي؟',
                    'This phone has chats and memory saved from before accounts. Should they go into the account you are using now?',
                  ),
                  key: const Key('localNote'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.5),
                ),
                const SizedBox(height: 10),
                Text(
                  l.t(
                    'مش هتتمسح في الحالتين. لو سيبتها، هتفضل على الموبايل ولوحدها، ومش هتظهر في الحساب ده.',
                    'Nothing gets deleted either way. If you leave them, they stay on the phone on their own and will not show in this account.',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  key: const Key('adoptLocal'),
                  onPressed: () => state.adoptLocalData(),
                  child: Text(l.t('حطها في الحساب ده', 'Put them in this account')),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  key: const Key('keepLocal'),
                  onPressed: () => state.keepLocalDataSeparate(),
                  child: Text(l.t('سيبها على الموبايل لوحدها', 'Leave them on the phone')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// صفحة توضيح: مين بيعمل حساب فين. للقراءة بس، ومش خطوة في التسجيل.
class AboutSignInScreen extends StatelessWidget {
  const AboutSignInScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final List<List<String>> points = <List<String>>[
      <String>[
        'أنت بتعمل حسابك وتدخل من جوه Jostarika، بإيميل وباسورد تختارهم هنا. مش محتاج تعمل حساب على Supabase ولا على أي خدمة تانية.',
        'You create your account and sign in inside Jostarika, with an email and a password you choose here. You do not need an account on Supabase or any other service.',
      ],
      <String>[
        'Supabase هي الخدمة اللي بتشغّل الحسابات في الخلفية: بتحفظ الحساب وتتحقق من الباسورد. المطوّر بيجهّزها مرة واحدة، والمستخدم مش بيفتحها ولا بيشوفها.',
        'Supabase is the service that runs accounts behind the app: it stores the account and checks the password. The developer sets it up once; you never open or see it.',
      ],
      <String>[
        'لو مش عايز حساب، اختار «المتابعة بدون حساب» وهتشتغل عادي، ومش محتاج الخدمة دي خالص.',
        'If you do not want an account, choose "Continue without an account" and everything works without this service at all.',
      ],
      <String>[
        'في النسخة دي الإيميل مش بيتأكد منه، ومفيش استرجاع للباسورد. الباسورد بيروح لخدمة الحسابات بس عن طريق HTTPS، ومبيتحفظش على موبايلك.',
        'In this version the email is not verified and there is no password recovery. The password goes only to the accounts service over HTTPS and is not saved on your phone.',
      ],
    ];
    return Scaffold(
      key: const Key('aboutSignIn'),
      appBar: AppBar(title: Text(l.t('عن تسجيل الدخول', 'About sign-in'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: <Widget>[
          for (final List<String> point in points)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.only(top: 6, left: 10, right: 10),
                    child: Icon(Icons.circle, size: 7, color: Colors.white38),
                  ),
                  Expanded(
                    child: Text(
                      l.t(point[0], point[1]),
                      style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.6),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// أول مرة: الاسم وصيغة الكلام، عشان Jostarika يعرف ينادي على المستخدم.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.state.profile.name);
  String? _form;

  @override
  void initState() {
    super.initState();
    for (final String note in widget.state.profile.notes) {
      if (!note.startsWith(kFormPrefix)) continue;
      final String value = note.substring(kFormPrefix.length);
      if (value == 'مؤنث') _form = 'f';
      if (value == 'مذكر') _form = 'm';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready => _name.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Gradient(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
            children: <Widget>[
              Text(
                kName,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 28),
              Text(
                l.t('قبل ما نبدأ', 'Before we start'),
                key: const Key('profileTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 20),
              ),
              const SizedBox(height: 8),
              Text(
                l.t('اسمك إيه؟ عشان Jostarika يعرف ينادي عليك.', 'What should Jostarika call you?'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 20),
              TextField(
                key: const Key('profileName'),
                controller: _name,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: l.t('الاسم', 'Name'),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                l.t('صيغة الكلام (اختياري)', 'Form of address (optional)'),
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                children: <Widget>[
                  ChoiceChip(
                    key: const Key('profileMale'),
                    label: Text(l.t('مذكر', 'Masculine')),
                    selected: _form == 'm',
                    onSelected: (bool picked) => setState(() => _form = picked ? 'm' : null),
                  ),
                  ChoiceChip(
                    key: const Key('profileFemale'),
                    label: Text(l.t('مؤنث', 'Feminine')),
                    selected: _form == 'f',
                    onSelected: (bool picked) => setState(() => _form = picked ? 'f' : null),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              FilledButton(
                key: const Key('profileContinue'),
                onPressed: _ready
                    ? () => widget.state.finishProfile(name: _name.text, form: _form)
                    : null,
                child: Text(l.t('متابعة', 'Continue')),
              ),
              const SizedBox(height: 14),
              Text(
                l.t(
                  'الاسم وصيغة الكلام بيتحفظوا على موبايلك، وبيتبعتوا لمزوّد النموذج اللي تختاره عشان يعرف يكلمك.',
                  'The name and form of address are saved on your phone and go to the model provider you choose so it can address you.',
                ),
                key: const Key('profileNote'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 11, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// توليد صور من OpenAI بمفتاح المستخدم. مدفوع، ومفيش مزوّد بديل.
class ImageGenScreen extends StatefulWidget {
  const ImageGenScreen({super.key, required this.state, this.api, this.saver});

  final AppState state;
  final ChatApi? api;
  final ImageSaver? saver;

  @override
  State<ImageGenScreen> createState() => _ImageGenScreenState();
}

class _ImageGenScreenState extends State<ImageGenScreen> {
  late final ChatApi _api = widget.api ?? ChatApi();
  late final ImageSaver _saver = widget.saver ?? const DeviceImageSaver();
  final TextEditingController _prompt = TextEditingController();
  late final TextEditingController _model = TextEditingController(
    text: imageModelDefault(_providerOf(widget.state)),
  );
  String _size = '1024x1024';
  String _provider = '';
  bool _busy = false;
  String? _error;
  String? _info;
  Uint8List? _image;

  /// الموديل الشغال في الشات. توليد الصور بيمشي على مزوّده ومفتاحه.
  Model? get _active => widget.state.settings.active;

  /// المزوّد الشغال بيعمل صور؟ (المجاني وموديلات النص: لأ)
  bool get _can => widget.state.settings.activeCanGenerateImages;

  String get _label => _active?.vendor.label ?? widget.state.settings.label;

  static String _providerOf(AppState state) =>
      state.settings.active?.provider ?? 'openai';

  @override
  void initState() {
    super.initState();
    _provider = _providerOf(widget.state);
    widget.state.addListener(_onState);
  }

  void _onState() {
    final String provider = _providerOf(widget.state);
    if (provider == _provider) return;
    _provider = provider;
    if (!mounted) return;
    setState(() {
      // مزوّد تاني: اسم موديل الصور الافتراضي بيتغير معاه.
      _model.text = imageModelDefault(provider);
      _error = null;
      _image = null;
      _info = null;
    });
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    _prompt.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final Model? account = _active;
    if (account == null || !_can) {
      // الرسالة دي هي نفسها اللي ظاهرة فوق؛ مش بنبعت طلب فاشل.
      setState(() => _error = kNoImageGenMessage(_label));
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final Uint8List bytes = await _api.generateImage(
        account: account,
        prompt: _prompt.text,
        imageModel: _model.text,
        size: _size,
      );
      if (!mounted) return;
      setState(() {
        _image = bytes;
        _busy = false;
      });
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t('حصلت مشكلة مش متوقعة. جرّب تاني.', 'Something unexpected happened. Try again.');
        _busy = false;
      });
    }
  }

  Future<void> _download() async {
    final Uint8List? bytes = _image;
    if (bytes == null) return;
    try {
      final bool done = await _saver.save(
        bytes,
        'jostarika-${DateTime.now().millisecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      setState(() => _info = done
          ? l.t('اتفتحت قايمة الحفظ والمشاركة.', 'The save and share menu was opened.')
          : l.t('اتلغى.', 'Cancelled.'));
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool openAi = _active?.provider == 'openai';
    return Scaffold(
      appBar: AppBar(title: Text(l.t('توليد صورة', 'Generate an image'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  _can ? Icons.check_circle_outline : Icons.block,
                  size: 18,
                  color: _can ? Colors.greenAccent : scheme.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _can
                        ? l.t(
                            'بيولّد بمفتاح $_label · ${_active?.model ?? ''}',
                            'Generates with the $_label key · ${_active?.model ?? ''}',
                          )
                        : kNoImageGenMessage(_label),
                    key: const Key('imageCapability'),
                    style: TextStyle(
                      fontSize: 12,
                      color: _can ? Colors.white70 : scheme.error,
                    ),
                  ),
                ),
                if (!_can)
                  TextButton(
                    key: const Key('imageGenChangeModel'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (BuildContext context) =>
                            AddModelScreen(state: widget.state),
                      ),
                    ),
                    child: Text(
                      l.t('غيّر النموذج', 'Change the model'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l.t(
              'الوصف بيتبعت للمزوّد الشغال بمفتاحك، والخدمة مدفوعة بحسب استهلاكك عنده (مش مجانية)، ومفيش مزوّد تاني بيستلم حاجة. موديلات الصور ممكن تحتاج تفعيل أو توثيق من لوحة المزوّد.',
              'The description goes to the active provider with your key. The service is paid on your usage there (not free) and no other provider receives anything. Image models may need enabling or verification in the provider console.',
            ),
            key: const Key('imageGenNote'),
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('imagePrompt'),
            controller: _prompt,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: l.t('وصف الصورة', 'Image description'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('imageModel'),
            controller: _model,
            enabled: _can,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: l.t('اسم موديل الصور', 'Image model id'),
              helperText: l.t(
                'اسم الموديل زي ما المزوّد بيطلبه',
                'The model id exactly as the provider lists it',
              ),
            ),
          ),
          if (openAi) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: <Widget>[
                for (final String size in const <String>['1024x1024', '1536x1024', '1024x1536'])
                  ChoiceChip(
                    label: Text(size),
                    selected: _size == size,
                    onSelected: (bool _) => setState(() => _size = size),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('generateImage'),
            onPressed: (_busy || !_can) ? null : _generate,
            icon: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome),
            label: Text(
              _busy
                  ? l.t('بولّد…', 'Generating…')
                  : l.t('ولّد', 'Generate'),
            ),
          ),
          if (!_can)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                l.t(
                  'الزرار مقفول لحد ما تختار نموذج من مزوّد بيعمل صور (OpenAI أو Google Gemini).',
                  'The button stays disabled until you pick a model from a provider that generates images (OpenAI or Google Gemini).',
                ),
                key: const Key('imageGenDisabled'),
                style: const TextStyle(fontSize: 12, color: Colors.white54),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('imageError'), style: TextStyle(color: scheme.error)),
            ),
          if (_image != null) ...<Widget>[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.memory(_image!, key: const Key('generatedImage'), fit: BoxFit.contain),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('downloadImage'),
              onPressed: _download,
              icon: const Icon(Icons.download_outlined),
              label: Text(l.t('نزّل / شارك', 'Download / share')),
            ),
            if (_info != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_info!, style: const TextStyle(fontSize: 12, color: Colors.white60)),
              ),
          ],
        ],
      ),
    );
  }
}

/// تعليمات المساعد، قابلة للتعديل من غير build.
class InstructionScreen extends StatefulWidget {
  const InstructionScreen({super.key, required this.state});

  final AppState state;

  @override
  State<InstructionScreen> createState() => _InstructionScreenState();
}

class _InstructionScreenState extends State<InstructionScreen> {
  late final TextEditingController _text =
      TextEditingController(text: widget.state.settings.baseInstruction);
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final String value = _text.text.trim();
    if (value == kDefaultInstruction) {
      await widget.state.resetInstruction();
    } else {
      await widget.state.setInstruction(value);
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l.t('التعليمات اتحفظت.', 'Instructions saved.'))),
    );
    Navigator.of(context).pop();
  }

  Future<void> _reset() async {
    await widget.state.resetInstruction();
    if (!mounted) return;
    _text.text = kDefaultInstruction;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(l.t('تعليمات المساعد', 'Assistant instructions'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          Text(
            'ده النص اللي بيتبعت مع كل رسالة قبل كلامك. عدّله زي ما تحب، '
            'ومحتاجش build.',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
          SizedBox(height: 16),
          TextField(
            controller: _text,
            minLines: 8,
            maxLines: 20,
            decoration: InputDecoration(
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(l.t('احفظ', 'Save')),
          ),
          SizedBox(height: 10),
          OutlinedButton(
            onPressed: _reset,
            child: Text(l.t('رجّع الافتراضي', 'Reset to default')),
          ),
        ],
      ),
    );
  }
}

/// سرعة وحدّة الصوت، واختيار الصوت.
class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key, required this.state, this.voice});

  final AppState state;
  final Voice? voice;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  late final Voice _voice = widget.voice ?? DeviceVoice();
  late double _rate = widget.state.settings.rate;
  late double _pitch = widget.state.settings.pitch;
  late String _name = widget.state.settings.voiceName;
  List<String> _voices = <String>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final List<String> list = await _voice.voices();
    if (!mounted) return;
    setState(() {
      _voices = list;
      _loading = false;
    });
  }

  Future<void> _save() async {
    await widget.state.setVoice(rate: _rate, pitch: _pitch, voiceName: _name);
    await _voice.configure(rate: _rate, pitch: _pitch, voiceName: _name);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l.t('إعدادات الصوت اتحفظت.', 'Voice settings saved.'))),
    );
    Navigator.of(context).pop();
  }

  Future<void> _try() async {
    await _voice.configure(rate: _rate, pitch: _pitch, voiceName: _name);
    await _voice.speak(l.t('أهلاً، أنا Jostarika. الصوت ده مناسب؟', 'Hi, I am Jostarika. Is this voice okay?'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(l.t('الصوت', 'Voice'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          Text(l.t('السرعة ${_rate.toStringAsFixed(2)}', 'Speed ${_rate.toStringAsFixed(2)}')),
          Slider(
            value: _rate,
            min: 0.1,
            max: 1.0,
            divisions: 18,
            label: _rate.toStringAsFixed(2),
            onChanged: (double value) => setState(() => _rate = value),
          ),
          Text(l.t('الحدّة ${_pitch.toStringAsFixed(1)}', 'Pitch ${_pitch.toStringAsFixed(1)}')),
          Slider(
            value: _pitch,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: _pitch.toStringAsFixed(1),
            onChanged: (double value) => setState(() => _pitch = value),
          ),
          SizedBox(height: 8),
          if (_loading)
            Padding(
              padding: EdgeInsets.all(12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (_voices.isEmpty)
            ListTile(
              leading: Icon(Icons.volume_off, color: Colors.white38),
              title: Text(l.t('مفيش أصوات عربي ظاهرة على الجهاز', 'No Arabic voices found on this device')),
              subtitle: Text(l.t('هيستخدم الصوت الافتراضي. تقدر تنزّل صوت عربي من إعدادات النظام.', 'The default voice will be used. You can install an Arabic voice from system settings.')),
            )
          else
            Column(
              children: <Widget>[
                ListTile(
                  leading: Icon(
                    _name.isEmpty
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(l.t('الافتراضي', 'Default')),
                  onTap: () => setState(() => _name = ''),
                ),
                for (final String voice in _voices)
                  ListTile(
                    leading: Icon(
                      _name == voice
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(voice, textDirection: TextDirection.ltr),
                    onTap: () => setState(() => _name = voice),
                  ),
              ],
            ),
          SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _try,
            icon: Icon(Icons.play_arrow),
            label: Text(l.t('جرّب الصوت', 'Test voice')),
          ),
          SizedBox(height: 10),
          FilledButton(
            onPressed: _save,
            child: Text(l.t('احفظ', 'Save')),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// البحث في المحادثات
// ---------------------------------------------------------------------------

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.state});

  final AppState state;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _query = TextEditingController();
  List<SearchHit> _hits = <SearchHit>[];

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _run(String value) {
    setState(() => _hits = widget.state.search(value));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(l.t('بحث في المحادثات', 'Search chats'))),
      body: Column(
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _query,
              autofocus: true,
              onChanged: _run,
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: l.t('اكتب كلمة', 'Type a word'),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: _query.text.trim().isEmpty
                ? Center(
                    child: Text(
                      l.t('اكتب كلمة وهتلاقيها في كل محادثاتك', 'Type a word to search all your chats'),
                      style: TextStyle(color: Colors.white38),
                    ),
                  )
                : _hits.isEmpty
                    ? Center(
                        child: Text(
                          l.t('مفيش نتايج', 'No results'),
                          style: TextStyle(color: Colors.white38),
                        ),
                      )
                    : ListView.builder(
                        itemCount: _hits.length,
                        itemBuilder: (BuildContext context, int index) {
                          final SearchHit hit = _hits[index];
                          return ListTile(
                            leading: Icon(Icons.chat_bubble_outline),
                            title: Text(
                              hit.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(hit.chatTitle),
                            onTap: () {
                              widget.state.openChat(hit.chatId, at: hit.index);
                              Navigator.of(context).popUntil(
                                (Route<dynamic> route) => route.isFirst,
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}