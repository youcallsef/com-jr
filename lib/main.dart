// ============================================================================
// Jostarika — مساعد ذكي بالصوت، في ملف واحد: lib/main.dart
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:file_picker/file_picker.dart' as picker_file;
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
// قراءة آمنة من البيانات المحفوظة
// ---------------------------------------------------------------------------

/// أي قيمة محفوظة ممكن تكون بشكل قديم أو تالفة. الدوال دي بترجع الافتراضي
/// بدل ما ترمي استثناء، عشان التطبيق يفتح دايماً حتى لو الملف المحفوظ باظ.
String jsonText(Object? value, [String fallback = '']) {
  if (value is String) return value;
  if (value == null) return fallback;
  if (value is num || value is bool) return value.toString();
  return fallback;
}

bool jsonFlag(Object? value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final String text = value.trim().toLowerCase();
    if (text == 'true' || text == '1' || text == 'yes') return true;
    if (text == 'false' || text == '0' || text == 'no') return false;
  }
  return fallback;
}

int jsonInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

double jsonNumber(Object? value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? fallback;
  return fallback;
}

/// خريطة JSON كخريطة نصية، أو null لو مش خريطة.
Map<String, dynamic>? jsonMap(Object? value) {
  if (value is! Map) return null;
  final Map<String, dynamic> out = <String, dynamic>{};
  value.forEach((Object? key, Object? item) {
    if (key != null) out[key.toString()] = item;
  });
  return out;
}

/// بيقص النص من غير ما يقطع إيموجي أو أي حرف مركّب في النص.
String clipText(String text, int max) {
  if (max <= 0) return '';
  if (text.length <= max) return text;
  int end = max;
  final int unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF && end < text.length) end -= 1;
  return '${text.substring(0, end)}…';
}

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

/// عنوان المحادثة اللي لسه مفيش فيها كلام من المستخدم.
const String kNewChatTitle = 'محادثة جديدة';

/// معرّف الشات الخفي. ثابت، ومش بيتحفظ على الجهاز.
const String kHiddenChatId = 'hidden';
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

/// أقصى طول لرسالة واحدة. أطول من كده بيتهزّ المزوّد والرد بيرجع خطأ،
/// فبنقول للمستخدم قبل ما نبعت.
const int kMaxMessageChars = 12000;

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
  const AppError(
    this.message, {
    this.status,
    this.blocking = false,
    this.rejection,
  });

  final String message;
  final int? status;

  /// لو الخطأ ده رفض مفتاح أو موديل، هنا السبب والتفاصيل. الواجهة بتعرض
  /// بلوك [KeyRejectCard] بدل سطر الخطأ العادي.
  final KeyRejection? rejection;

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
    this.attachmentName = '',
    this.attachmentKind = '',
    this.attachmentSize = 0,
  });

  final String role;
  final String text;
  final DateTime? at;

  /// صورة مرفقة. بتفضل في الذاكرة طول الجلسة بس، مبتتحفظش على الجهاز.
  final Uint8List? image;
  final String imageMime;

  /// الرسالة كان فيها صورة قبل ما التطبيق يتقفل (الصورة نفسها مش محفوظة).
  final bool hadImage;

  /// اسم المرفق ونوعه (image / video / file) وحجمه بالبايت.
  final String attachmentName;
  final String attachmentKind;
  final int attachmentSize;

  bool get hasAttachment => attachmentKind.isNotEmpty;

  bool get hasImage => image != null || hadImage;

  bool get fromUser => role == 'user';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'text': text,
        'at': at?.toIso8601String(),
        if (hasImage) 'img': true,
        if (attachmentName.isNotEmpty) 'attName': attachmentName,
        if (attachmentKind.isNotEmpty) 'attKind': attachmentKind,
        if (attachmentSize > 0) 'attSize': attachmentSize,
      };

  static Msg fromJson(Map<String, dynamic> json) => Msg(
        jsonText(json['role'], 'user') == 'model' ? 'model' : 'user',
        jsonText(json['text']),
        at: json['at'] is String ? DateTime.tryParse(json['at'] as String) : null,
        hadImage: jsonFlag(json['img']),
        attachmentName: jsonText(json['attName']),
        attachmentKind: jsonText(json['attKind']),
        attachmentSize: jsonInt(json['attSize']),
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

  static Chat fromJson(Map<String, dynamic> json) {
    final List<Msg> messages = <Msg>[];
    final Object? raw = json['messages'];
    if (raw is List) {
      for (final Object? item in raw) {
        final Map<String, dynamic>? map = jsonMap(item);
        if (map != null) messages.add(Msg.fromJson(map));
      }
    }
    final String title = jsonText(json['title'], 'محادثة').trim();
    return Chat(
      id: jsonText(json['id']),
      title: title.isEmpty ? 'محادثة' : title,
      messages: messages,
      updatedAt:
          DateTime.tryParse(jsonText(json['updatedAt'])) ?? DateTime.now(),
    );
  }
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

  static Profile fromJson(Map<String, dynamic> json) {
    final List<String> notes = <String>[];
    final Object? raw = json['notes'];
    if (raw is List) {
      for (final Object? item in raw) {
        final String note = jsonText(item).trim();
        if (note.isNotEmpty) notes.add(note);
      }
    }
    return Profile(name: jsonText(json['name']), notes: notes);
  }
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

bool vendorExists(String id) {
  for (final Vendor vendor in kVendors) {
    if (vendor.id == id) return true;
  }
  return false;
}

/// المفتاح بيتلزق ساعات وفيه مسافات أو سطر جديد في الآخر، أو بيتقسم على
/// سطرين. المفاتيح مالهاش مسافات، فبنشيلهم كلهم قبل ما نحفظ أو نستخدم.
String normalizeKey(String key) => key.replaceAll(RegExp(r'\s+'), '').trim();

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
      'النموذج الشغال ($providerLabel) نص بس ومايولّدش صور. توليد الصور شغال بمفتاح OpenAI أو Google Gemini، أو من غير مفتاح على «المجاني».',
      'The current model ($providerLabel) is text only and cannot generate images. Image generation works with an OpenAI or Google Gemini key, or with no key on Free.',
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
        apiKey: normalizeKey(key),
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

  static Model fromJson(Map<String, dynamic> json) {
    final String kind = jsonText(json['kind'], 'openai').trim().toLowerCase();
    final String provider = jsonText(json['provider'], 'custom').trim();
    return Model(
      id: jsonText(json['id']).trim(),
      name: jsonText(json['name']),
      baseUrl: jsonText(json['baseUrl']).trim(),
      model: jsonText(json['model']).trim(),
      // المفتاح القديم اللي كان جوه JSON بيتنقل للتخزين الآمن بعدين.
      apiKey: normalizeKey(jsonText(json['apiKey'])),
      kind: kind == 'gemini' || kind == 'anthropic' ? kind : 'openai',
      provider: vendorExists(provider) ? provider : 'custom',
      // القيمة القديمة 'vision' كانت بتتحسب مرة واحدة وقت الإضافة وبتبقى
      // قديمة بعد كده. بنحسبها من المزوّد والاسم كل مرة، والمستخدم بس هو
      // اللي يثبّتها بنفسه.
      visionOverride: json['visionOverride'] is bool
          ? json['visionOverride'] as bool
          : null,
    );
  }
}

/// إعدادات التطبيق: النماذج، الوضع، التعليمات، الصوت، المكتبة.
class Settings {
  const Settings({
    this.models = const <Model>[],
    this.activeId = kFreeId,
    this.muted = false,
    this.personaId = 'normal',
    this.instruction = '',
    this.rate = 0.46,
    this.pitch = 0.9,
    this.voiceName = '',
    this.toneId = kDefaultToneId,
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

  /// اسم الصوت المختار من أصوات الجهاز. فاضي = أحسن صوت عربي على الجهاز.
  final String voiceName;

  /// النبرة المختارة من [kTones]. السرعة والحدّة بيتحسبوا منها.
  final String toneId;

  Tone get tone => toneById(toneId);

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
    String? toneId,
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
        toneId: toneId ?? this.toneId,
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
        'toneId': toneId,
        'prompts': prompts,
        'handsFree': handsFree,
        'language': language,
      };

  static Settings fromJson(Map<String, dynamic> json) {
    final List<Model> models = <Model>[];
    final Set<String> seen = <String>{};
    final Object? raw = json['models'];
    if (raw is List) {
      for (final Object? item in raw) {
        final Map<String, dynamic>? map = jsonMap(item);
        if (map == null) continue;
        final Model model = Model.fromJson(map);
        // نموذج من غير معرّف أو مكرر مش ممكن يتحفظ أو يتشال صح، فبنعديه.
        if (model.id.isEmpty || !seen.add(model.id)) continue;
        models.add(model);
      }
    }
    final List<String> prompts = <String>[];
    final Object? rawPrompts = json['prompts'];
    if (rawPrompts is List) {
      for (final Object? item in rawPrompts) {
        final String text = jsonText(item).trim();
        if (text.isNotEmpty && !prompts.contains(text)) prompts.add(text);
      }
    }
    final String activeId = jsonText(json['activeId'], kFreeId).trim();
    final bool activeExists =
        models.any((Model model) => model.id == activeId);
    final String language =
        jsonText(json['language'], 'ar').trim().toLowerCase();
    final String personaId = jsonText(json['personaId'], 'normal').trim();
    return Settings(
      models: models,
      // موديل شغال مش موجود في القايمة (اتشال أو البيانات باظت) = المجاني.
      activeId: activeExists || activeId == kFreeId ? activeId : kFreeId,
      muted: jsonFlag(json['muted']),
      personaId: kPersonas.any((Persona p) => p.id == personaId)
          ? personaId
          : 'normal',
      instruction: jsonText(json['instruction']),
      rate: jsonNumber(json['rate'], 0.46).clamp(0.1, 1.0),
      pitch: jsonNumber(json['pitch'], 0.9).clamp(0.5, 2.0),
      voiceName: jsonText(json['voiceName']),
      toneId: kTones.any((Tone t) => t.id == jsonText(json['toneId']))
          ? jsonText(json['toneId'])
          : kDefaultToneId,
      prompts: prompts,
      handsFree: jsonFlag(json['handsFree']),
      language: language == 'en' ? 'en' : 'ar',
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

/// واجهة صغيرة فوق التخزين المحلي، عشان التطبيق يفتح ويشتغل حتى لو التخزين
/// نفسه مش متاح على الجهاز، ونفس الواجهة بتخلي الاختبارات ملهاش لازمة الجهاز.
abstract class Prefs {
  String? getString(String key);
  bool? getBool(String key);
  Future<bool> setString(String key, String value);
  Future<bool> setBool(String key, bool value);
  Future<bool> remove(String key);
}

class DevicePrefs implements Prefs {
  DevicePrefs(this._prefs);

  final SharedPreferences _prefs;

  @override
  String? getString(String key) => _prefs.getString(key);

  @override
  bool? getBool(String key) => _prefs.getBool(key);

  @override
  Future<bool> setString(String key, String value) =>
      _prefs.setString(key, value);

  @override
  Future<bool> setBool(String key, bool value) => _prefs.setBool(key, value);

  @override
  Future<bool> remove(String key) => _prefs.remove(key);
}

/// تخزين في الذاكرة بس: للاختبارات، ولما التخزين على الجهاز يرفض يفتح.
/// كل حاجة بتشتغل عادي في الجلسة دي، وبس مش بتفضل بعد قفل التطبيق.
class MemoryPrefs implements Prefs {
  MemoryPrefs([Map<String, Object>? values]) {
    if (values != null) _values.addAll(values);
  }

  final Map<String, Object> _values = <String, Object>{};

  /// للاختبار: كل كتابة بترجع فاشلة.
  bool failWrites = false;

  @override
  String? getString(String key) {
    final Object? value = _values[key];
    return value is String ? value : null;
  }

  @override
  bool? getBool(String key) {
    final Object? value = _values[key];
    return value is bool ? value : null;
  }

  @override
  Future<bool> setString(String key, String value) async {
    if (failWrites) return false;
    _values[key] = value;
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    if (failWrites) return false;
    _values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    if (failWrites) return false;
    _values.remove(key);
    return true;
  }
}

class Store {
  Store(this._prefs, [SecretStore? secrets])
      : secrets = secrets ?? const DeviceSecretStore();

  final Prefs _prefs;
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
      Store(DevicePrefs(await SharedPreferences.getInstance()), secrets);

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
    final bool ok = await _prefs.setString(
      scoped(settingsKey),
      jsonEncode(settings.toJson()),
    );
    if (!ok) {
      throw AppError(
        l.t(
          'الإعدادات ماتحفظتش على الجهاز. جرّب تاني.',
          'The settings were not saved on the device. Try again.',
        ),
      );
    }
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

  Future<void> saveChats(List<Chat> chats) async {
    final bool ok = await _prefs.setString(
      scoped(chatsKey),
      jsonEncode(chats.map((Chat chat) => chat.toJson()).toList()),
    );
    if (!ok) {
      throw AppError(
        l.t(
          'المحادثات ماتحفظتش على الجهاز. جرّب تاني.',
          'The chats were not saved on the device. Try again.',
        ),
      );
    }
  }

  Profile loadProfile() {
    final Map<String, dynamic>? json = _readMap(scoped(profileKey));
    return json == null ? Profile() : Profile.fromJson(json);
  }

  Future<void> saveProfile(Profile profile) async {
    final bool ok = await _prefs.setString(
      scoped(profileKey),
      jsonEncode(profile.toJson()),
    );
    if (!ok) {
      throw AppError(
        l.t(
          'الذاكرة ماتحفظتش على الجهاز. جرّب تاني.',
          'The memory was not saved on the device. Try again.',
        ),
      );
    }
  }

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
      this.session,
      this.degraded = false})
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

  /// التخزين على الجهاز مش متاح، فالتطبيق شغال في الذاكرة بس. لازم تظهر
  /// للمستخدم عشان يعرف إن اللي بيكتبه مش هيتحفظ بعد القفل.
  bool degraded = false;

  /// بيزيد كل ما صاحب البيانات يتغير، عشان أي رد جاي متأخر يتلغي.
  int _epoch = 0;

  int get epoch => _epoch;

  /// هوية البيانات الحالية: معرّف الحساب، أو الضيف، أو النسخة المحلية.
  String get identity => account?.id ?? (guest ? kGuestId : kLocalId);

  /// الشاشة الرئيسية متاحة؟ (الحسابات مش متفعّلة، أو داخل بحساب، أو ضيف،
  /// ومفيش قرار معلّق)
  bool canEnter(AccountAuth? auth) =>
      !(auth?.configured ??
          (kAuthUrl.trim().isNotEmpty && kAuthKey.trim().isNotEmpty)) ||
      guest ||
      account != null;

  /// بتفتح بيانات الهوية الحالية لوحدها: محادثاتها وذاكرتها بس.
  /// أي رد أو صوت جاي من الهوية اللي قبلها بيتلغي.
  Future<void> activateIdentity() async {
    final String id = identity;
    _store.useOwner(id == kLocalId ? null : id);
    try {
      _settings = await _store.loadSettingsSecure();
    } catch (_) {
      // تخزين تالف أو مقفول: بنكمل بالإعدادات الافتراضية بدل ما نقع.
      _settings = Settings();
      degraded = true;
    }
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

  /// بتفتح التطبيق دايماً: لو التخزين على الجهاز مش متاح أو البيانات
  /// المحفوظة تالفة، بتشتغل في الذاكرة بدل ما ترمي وتقفل التطبيق.
  static Future<AppState> load({AccountAuth? auth}) async {
    Store store;
    bool degraded = false;
    try {
      store = await Store.open();
    } catch (_) {
      store = Store(MemoryPrefs());
      degraded = true;
    }
    final AppState state = AppState(
      store,
      Settings(),
      <Chat>[],
      const Profile(),
      degraded: degraded,
    );
    try {
      state._settings = await store.loadSettingsSecure();
      state.welcomeDone = store.loadWelcome();
      state.guest = store.loadGuest();
      state.account = store.loadAccount();
      state.session = await store.loadSession();
    } catch (_) {
      state._settings = Settings();
      state.degraded = true;
    }
    applyLanguage(state._settings.arabic);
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

  /// محادثة بمعرّفها، أو المحادثة المفتوحة لو المعرّف null. الردود الجاية
  /// بتتكتب في المحادثة اللي طلبتها بالظبط، مش في اللي مفتوحة وقت وصولها.
  Chat? chatById(String? id) {
    if (id == null) return chat;
    if (_hidden != null && _hidden!.id == id) return _hidden;
    if (_open != null && _open!.id == id) return _open;
    for (final Chat item in _chats) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// رسايل محادثة معيّنة.
  List<Msg> messagesOf(String? id) => chatById(id)?.messages ?? const <Msg>[];
  bool get handsFree => _settings.handsFree;

  /// اللي بيتحط في رسالة النظام. الشات الخفي مش بياخد ذاكرة.
  String get memory => hidden ? '' : _profile.prompt;

  /// التعليمات كاملة: الأساس + الوضع + الذاكرة.
  String get systemInstruction => systemInstructionFor(null);

  /// نفس التعليمات لمحادثة معيّنة. الشات الخفي مش بياخد ذاكرة، حتى لو
  /// المستخدم فتح محادثة تانية قبل ما الطلب يتبني.
  String systemInstructionFor(String? chatId) {
    final bool hideMemory =
        chatId == kHiddenChatId || (chatId == null && hidden);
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
    final String facts = hideMemory ? '' : _profile.prompt;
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

  Future<void> setVoice({
    double? rate,
    double? pitch,
    String? voiceName,
    String? toneId,
  }) =>
      _saveSettings(
        _settings.copyWith(
          rate: rate,
          pitch: pitch,
          voiceName: voiceName,
          toneId: toneId,
        ),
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
    final String key = normalizeKey(apiKey);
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
    final Settings next = _settings.copyWith(
      models: _settings.models.where((Model m) => m.id != id).toList(),
      activeId: _settings.activeId == id ? kFreeId : _settings.activeId,
    );
    _settings = next;
    applyLanguage(next.arabic);
    notifyListeners();
    try {
      await _write(next);
      if (saveError != null) saveError = null;
    } catch (_) {
      saveError = l.t(
        'النموذج ماتشالش من الجهاز. جرّب تاني.',
        'The model was not removed from the device. Try again.',
      );
      notifyListeners();
      return;
    }
    // المفتاح بيتشال بعد ما القايمة الجديدة تتحفظ فعلاً، عشان لو الحفظ فشل
    // النموذج يفضل شغال بمفتاحه بدل ما يبقى في القايمة من غير مفتاح.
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
        title: kNewChatTitle,
        messages: <Msg>[Msg('model', l.t(kGreeting, kGreetingEn))],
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
    _hidden = _blank(kHiddenChatId);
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
    if (_hidden?.id == id) _hidden = null;
    if (_open?.id == id) {
      // المحادثة المفتوحة اتشالت: بنفتح واحدة جديدة فاضية، عشان الشاشة
      // متفضلش من غير محادثة والرسالة الجديدة تضيع في الفراغ.
      _open = _blank(DateTime.now().microsecondsSinceEpoch.toString());
      focusIndex = null;
    }
    notifyListeners();
    await _saveChatsQuiet();
  }

  Future<void> _touch(Chat session) async {
    // الشات الخفي مش بيتحفظ، ورد جايله مش بيفتحه لو المستخدم قافله.
    if (session.id == kHiddenChatId) {
      notifyListeners();
      return;
    }
    final int index = _chats.indexWhere((Chat chat) => chat.id == session.id);
    if (index >= 0) {
      _chats[index] = session;
    } else {
      _chats.insert(0, session);
    }
    _chats.sort((Chat a, Chat b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
    await _saveChatsQuiet();
  }

  /// بتحفظ المحادثات، ولو الحفظ فشل بتظهر رسالة للمستخدم بدل ما ترمي
  /// استثناء في مكان مش مستنيها.
  Future<void> _saveChatsQuiet() async {
    try {
      await _store.saveChats(_chats);
      if (saveError != null) {
        saveError = null;
        notifyListeners();
      }
    } catch (_) {
      saveError = l.t(
        'المحادثات ماتحفظتش على الجهاز. جرّب تاني.',
        'The chats were not saved on the device. Try again.',
      );
      notifyListeners();
    }
  }

  Future<void> addMessage(Msg message, {int? epoch, String? chatId}) async {
    // رد جاي من هوية تانية اتغيّرت في النص: بيتلغي، مش بيتحط في شات حد تاني.
    if (epoch != null && epoch != _epoch) return;
    final Chat? session = chatById(chatId);
    if (session == null) return;
    session.messages.add(message);
    session.updatedAt = DateTime.now();
    if (message.fromUser && session.title == kNewChatTitle) {
      final String text = message.text.trim();
      if (text.isNotEmpty) session.title = clipText(text, 40);
    }
    await _touch(session);
  }

  /// بيعدل رسالة من المستخدم في مكانها، وبيرمي كل اللي بعدها.
  Future<void> editMessage(int index, String text, {String? chatId}) async {
    final Chat? session = chatById(chatId);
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
    this.vendor = '',
  });

  final String name;
  final bool vision;
  final String url;
  final String apiKey;
  final String model;

  /// openai أو gemini
  final String kind;
  final bool keyless;

  /// معرّف المزوّد اللي الموديل جاي منه ('openai'، 'groq'، 'free'...).
  /// مش بيحدد طريقة الاتصال (ده شغل [kind])، بس بيحدد شكل جسم الطلب:
  /// OpenAI بترفض باراميترات معينة في موديلات معينة، والمزوّدين التانيين لأ.
  final String vendor;

  bool get isGemini => kind == 'gemini';
  bool get isAnthropic => kind == 'anthropic';
}

/// السلسلة المجانية: من غير مفتاح، وبنفس الترتيب.
const List<Provider> kFreeChain = <Provider>[
  // APIAIFree الأول: ده الافتراضي في التطبيق.
  Provider(
    name: 'APIAIFree',
    url: 'https://api.apiaifree.com/v1/chat/completions',
    model: 'free-ai',
    keyless: true,
    vendor: 'free',
  ),
  Provider(
    name: 'Pollinations',
    url: 'https://text.pollinations.ai/openai',
    model: 'openai',
    keyless: true,
    vendor: 'free',
  ),
  Provider(
    name: 'StoneCH',
    url: 'https://flm.stonech.at/v1/chat/completions',
    keyless: true,
    vendor: 'free',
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

/// هل اسم الموديل ده من عيلة الاستدلال (gpt-5، gpt-6، o1، o3، o4)؟
/// العيلة دي بتقبل `max_completion_tokens` بس، وبترفض `max_tokens` و
/// `temperature` و`top_p` بخطأ 400. الحساب على آخر جزء من الاسم، عشان
/// أسماء زي `openai/gpt-5` من OpenRouter تتقري صح.
bool isReasoningModelId(String model) {
  final String m = model.trim().toLowerCase();
  if (m.isEmpty) return false;
  final String tail = m.contains('/') ? m.substring(m.lastIndexOf('/') + 1) : m;
  if (tail.isEmpty) return false;
  if (tail.startsWith('gpt-5') || tail.startsWith('gpt-6')) return true;
  if (tail.startsWith('chatgpt-5') || tail.startsWith('chatgpt-6')) return true;
  return RegExp(r'^o[1-9][0-9]?(-|$)').hasMatch(tail);
}

/// أي حاجة شكلها مفتاح API. بتتمسح من أي نص جاي من مزوّد قبل ما يتعرض
/// للمستخدم، عشان المفتاح ميتكتبش في الشات ولا في رسالة خطأ.
final RegExp _secretPattern = RegExp(
  r'(AIza[0-9A-Za-z_\-]{10,}'
  r'|sk-ant-[0-9A-Za-z_\-]{8,}'
  r'|sk-or-[0-9A-Za-z_\-]{8,}'
  r'|gsk_[0-9A-Za-z_\-]{8,}'
  r'|xai-[0-9A-Za-z_\-]{8,}'
  r'|sk-[0-9A-Za-z_\-]{12,}'
  r'|(?:api[_-]?key|apikey|access_token|key|token)=[^\s&,;\"\x27]+)',
);

String redactSecrets(String text) => text.replaceAll(_secretPattern, '•••');

/// جوجل بترجّع سبب وقف الطلب ككود إنجليزي (SAFETY، BLOCKLIST...). بنحوّله
/// لجملة عربي تفهم منها السبب بدل ما يتعرض الكود لوحده.
String blockReasonText(String code) {
  switch (code.trim().toUpperCase()) {
    case 'SAFETY':
    case 'PROHIBITED_CONTENT':
    case 'BLOCKLIST':
    case 'IMAGE_SAFETY':
      return l.t(
        'المحتوى نفسه مرفوض لأسباب أمان.',
        'the content itself was refused for safety reasons.',
      );
    case 'RECITATION':
      return l.t(
        'الرد كان فيه نص منقول من مصدر محمي.',
        'the reply repeated text from a protected source.',
      );
    case 'SPII':
      return l.t(
        'المحتوى فيه بيانات شخصية حساسة.',
        'the content contains sensitive personal data.',
      );
    case 'OTHER':
      return l.t('السبب مش واضح في رد جوجل.', 'Google did not say why.');
    default:
      return l.t('السبب مش معروف للتطبيق.', 'the app does not know the reason.');
  }
}

/// خطأ المزوّد زي ما هو بعته: الرسالة الحقيقية اللي بتشرح السبب.
class ProviderError {
  const ProviderError(this.message, {this.code = '', this.type = ''});

  final String message;
  final String code;
  final String type;

  bool get isEmpty => message.trim().isEmpty;

  /// الرسالة ومعاها الكود والنوع لو المزوّد بعتهم. سطر واحد ومحدود الطول،
  /// عشان تتحط جوه جملة عربي وتتعرض في الشات.
  String get detail {
    String text =
        redactSecrets(message.replaceAll(RegExp(r'\s+'), ' ').trim());
    if (text.length > 400) text = '${text.substring(0, 400)}…';
    final List<String> extra = <String>[
      if (code.trim().isNotEmpty) 'code: ${code.trim()}',
      if (type.trim().isNotEmpty) 'type: ${type.trim()}',
    ];
    if (extra.isEmpty) return text;
    return '$text (${extra.join(', ')})';
  }
}

String _errText(dynamic value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  return '';
}

/// بيقرا رسالة الخطأ من جسم رد المزوّد، وكل مزوّد وبيعته بشكله:
/// OpenAI: {"error": {"message": ..., "type": ..., "code": ...}}
/// Google: {"error": {"code": 400, "message": ..., "status": "INVALID_ARGUMENT"}}
/// Anthropic: {"type": "error", "error": {"type": ..., "message": ...}}
/// وبعض المزوّدين بيرجّعوا {"message": ...} أو {"detail": ...} على طول.
/// بيرجّع null لو مفيش رسالة مفهومة في الجسم.
ProviderError? parseProviderError(String body) {
  final String raw = body.trim();
  if (raw.isEmpty) return null;
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is List && decoded.isNotEmpty) decoded = decoded.first;
  if (decoded is! Map) return null;
  final dynamic error = decoded['error'];
  if (error is String && error.trim().isNotEmpty) {
    return ProviderError(error, code: _errText(decoded['code']));
  }
  if (error is Map) {
    final String message = _errText(error['message']);
    final String type = _errText(error['type']).isNotEmpty
        ? _errText(error['type'])
        : _errText(error['status']);
    if (message.isEmpty) {
      // جوجل ساعات بيبعت الحالة بس من غير رسالة.
      if (type.isEmpty) return null;
      return ProviderError(type, code: _errText(error['code']));
    }
    return ProviderError(
      message,
      code: _errText(error['code']),
      type: type,
    );
  }
  for (final String key in <String>[
    'message',
    'detail',
    'error_description',
    'msg',
  ]) {
    final String message = _errText(decoded[key]);
    if (message.isNotEmpty) {
      return ProviderError(
        message,
        code: _errText(decoded['code']),
        type: _errText(decoded['type']),
      );
    }
  }
  return null;
}

/// أربع حالات مختلفة بييجي بيهم 429، وكل واحدة ليها كلام مختلف للمستخدم:
/// فلوس/رصيد خلص، حصة يومية بترجع لوحدها، حد سريع بيتحل بالاستنى، أو حاجة
/// التطبيق مش عارف يصنّفها.
enum _LimitKind { billing, dailyQuota, shortThrottle, unknown }

class ChatApi {
  ChatApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// بيقفل الاتصالات المفتوحة. بيتنادى لما الشاشة اللي عملته تتقفل.
  void close() {
    try {
      _client.close();
    } catch (_) {
      // خلاص.
    }
  }

  static const Duration _timeout = Duration(seconds: 60);

  /// أقصى عدد رسايل بيتبعت للموديل في الطلب الواحد. المحادثة كلها بتفضل
  /// محفوظة على الجهاز، بس مش كلها بتتبعت كل مرة: الطلب بيكبر بلا حدود
  /// والمزوّد بيرفضه أو بيرد ببطء.
  static const int kContextMessages = 24;

  static List<Msg> context(List<Msg> messages) {
    if (messages.length <= kContextMessages) return messages;
    return messages.sublist(messages.length - kContextMessages);
  }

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
          apiKey: normalizeKey(chosen.apiKey),
          model: chosen.isGemini && chosen.model.trim().isEmpty
              ? kGeminiModel
              : chosen.model,
          kind: chosen.kind,
          vision: chosen.vision,
          vendor: chosen.provider,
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
    // أول رفض مفتاح/موديل في السلسلة، عشان لو كل المزوّدين فشلوا يظهر
    // السبب الحقيقي في البلوك بدل رسالة عامة.
    KeyRejection? rejection;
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
      // محاولتين زيادة بنفس المزوّد قبل ما نسيب المكان: الشبكة بتقطع لحظة،
      // وسيرفر المزوّد بيرجع 502/503 لثانية. الاستنى قصير وبيتضاعف، ومش
      // بنعيد المحاولة خالص لو المشكلة في المفتاح أو الموديل.
      for (int attempt = 0;; attempt++) {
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
          final int? code = error.status;
          final bool transient =
              !error.blocksFallback && (code == null || code >= 500);
          if (transient && attempt < 2) {
            await Future<void>.delayed(
              Duration(milliseconds: attempt == 0 ? 700 : 1800),
            );
            cancel?.throwIfCancelled();
            continue;
          }
          if (keyed && error.blocksFallback) rethrow;
          rejection ??= error.rejection;
          failures.add('${provider.name}: ${error.message}');
          break;
        } catch (_) {
          if (attempt < 1) {
            await Future<void>.delayed(const Duration(milliseconds: 900));
            cancel?.throwIfCancelled();
            continue;
          }
          failures.add(
            '${provider.name}: ${l.t('مشكلة مش متوقعة في الاتصال بالمزوّد.', 'An unexpected problem talking to the provider.')}',
          );
          break;
        }
      }
    }
    throw AppError(
      failures.isEmpty
          ? l.t('مفيش مزوّد متاح دلوقتي.', 'No provider available right now.')
          : 'مقدرتش أوصل لأي مزوّد. ${failures.join(' | ')}'
              '${attach ? ' ${l.t('الصورة ماتبعتتش لأي مزوّد تاني.', 'The image was not sent to any other provider.')}' : ''}',
      rejection: rejection,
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
    CancelToken? cancel,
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
      cancel: cancel,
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
    CancelToken? cancel,
  }) async {
    final List<String> parts = split(text);
    if (parts.isEmpty) throw AppError(l.t('مفيش نص يتلخص.', 'Nothing to summarize.'));
    if (parts.length == 1) {
      cancel?.throwIfCancelled();
      final Reply reply = await ask(
        settings: settings,
        system: system,
        messages: <Msg>[
          Msg('user', 'لخص النص ده بالعربي في نقاط قصيرة وواضحة:\n\n${parts.first}'),
        ],
        cancel: cancel,
      );
      return reply.text;
    }
    final List<String> summaries = <String>[];
    for (int index = 0; index < parts.length; index++) {
      // المستخدم ممكن يوقف في أي جزء، مش بعد ما كل الأجزاء تخلص.
      cancel?.throwIfCancelled();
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
        cancel: cancel,
      );
      summaries.add('الجزء ${index + 1}:\n${reply.text}');
    }
    cancel?.throwIfCancelled();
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
      cancel: cancel,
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
      if (normalizeKey(provider.apiKey).isEmpty) {
        throw AppError(
          l.t('مفيش مفتاح متظبط.', 'No key is set.'),
          blocking: true,
        );
      }
      final String? bad = urlProblem(provider.url);
      if (bad != null) {
        throw AppError(bad, rejection: const KeyRejection(KeyRejectReason.wrongUrl));
      }
      uri = Uri.parse(provider.url.trim());
      headers['x-api-key'] = normalizeKey(provider.apiKey);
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
      if (normalizeKey(provider.apiKey).isEmpty) {
        throw AppError(
          l.t('مفيش مفتاح Gemini متظبط.', 'No Gemini key is set.'),
          blocking: true,
        );
      }
      uri = Uri.parse(
        '$kGeminiHost/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
      );
      headers['x-goog-api-key'] = normalizeKey(provider.apiKey);
      body = geminiBody(messages, system: system, images: images);
    } else {
      if (provider.url.trim().isEmpty) {
        throw AppError(l.t('المزوّد ده مالوش رابط.', 'This provider has no URL.'));
      }
      final String? bad = urlProblem(provider.url);
      if (bad != null) {
        throw AppError(bad, rejection: const KeyRejection(KeyRejectReason.wrongUrl));
      }
      uri = Uri.parse(provider.url.trim());
      if (normalizeKey(provider.apiKey).isEmpty && !provider.keyless) {
        throw AppError(
          l.t(
            'مفيش مفتاح محفوظ للنموذج ده على الجهاز. افتح "النماذج" وأدخل المفتاح تاني.',
            'No saved key for this model on this device. Open Models and enter the key again.',
          ),
          blocking: true,
        );
      }
      if (normalizeKey(provider.apiKey).isNotEmpty) {
        headers['Authorization'] = 'Bearer ${normalizeKey(provider.apiKey)}';
      }
      // المزوّد المتوافق اللي مالوش معرّف بنعرف اسمه من الرابط: لو رايح
      // لـ api.openai.com بنعامله كـ OpenAI، وغير كده بنعتبره مزوّد تاني.
      final String declared = provider.vendor.trim();
      final String vendor = declared.isEmpty || declared == 'custom'
          ? (provider.url.toLowerCase().contains('api.openai.com')
              ? 'openai'
              : 'custom')
          : declared;
      body = openAiBody(
        messages,
        provider.model,
        system: system,
        images: images,
        provider: vendor,
      );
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
    } on SocketException catch (error) {
      throw AppError(ChatApi.connectionError(error));
    } on http.ClientException catch (error) {
      throw AppError(ChatApi.connectionError(error));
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
        rejection: keyRejectionFor(status: response.statusCode, body: payload),
      );
    }
    if (provider.isAnthropic) return anthropicText(payload);
    return provider.isGemini ? geminiText(payload) : openAiText(payload);
  }

  /// توليد صور من غير مفتاح: Pollinations، نفس مزوّد النص المجاني.
  static const String kFreeImageUrl = 'https://image.pollinations.ai/prompt/';

  /// بيولّد صورة من غير مفتاح. بيرجّع البايتس، وأي مشكلة بترجع بسببها.
  Future<Uint8List> generateFreeImage({
    required String prompt,
    String size = '1024x1024',
  }) async {
    final String clean = prompt.trim();
    if (clean.isEmpty) {
      throw AppError(l.t('اكتب وصف للصورة.', 'Describe the image first.'));
    }
    final int side = int.tryParse(size.split('x').first) ?? 1024;
    final Uri uri = Uri.parse(
      '$kFreeImageUrl${Uri.encodeComponent(clean)}'
      '?width=$side&height=$side&nologo=true&model=flux',
    );
    http.Response response;
    try {
      response = await _client
          .get(uri, headers: <String, String>{'Accept': 'image/*'})
          .timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw AppError(
        l.t(
          'المزوّد المجاني ماردش في الوقت المسموح. جرّب تاني، أو اختار وصف أقصر.',
          'The free provider did not answer in time. Try again, or use a shorter description.',
        ),
      );
    } on SocketException catch (error) {
      throw AppError(ChatApi.connectionError(error));
    } on http.ClientException catch (error) {
      throw AppError(ChatApi.connectionError(error));
    }
    final String type = response.headers['content-type'] ?? '';
    if (response.statusCode != 200) {
      throw AppError(
        errorFor(
          response.statusCode,
          utf8.decode(response.bodyBytes, allowMalformed: true),
        ),
        status: response.statusCode,
      );
    }
    if (!type.startsWith('image/') || response.bodyBytes.isEmpty) {
      throw AppError(
        l.t(
          'المزوّد المجاني رجّع رد مش صورة. جرّب تاني، ولو فضل كده غيّر الوصف أو اختار مفتاح OpenAI.',
          'The free provider returned something that is not an image. Try again, and if it keeps happening change the description or use an OpenAI key.',
        ),
        status: 200,
      );
    }
    return response.bodyBytes;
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
    final String key = normalizeKey(account.apiKey);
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
    } on SocketException catch (error) {
      throw AppError(ChatApi.connectionError(error));
    } on http.ClientException catch (error) {
      throw AppError(ChatApi.connectionError(error));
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
      throw AppError(
        errorFor(response.statusCode, payload),
        status: response.statusCode,
        rejection: keyRejectionFor(status: response.statusCode, body: payload),
      );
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

  /// أقصى عدد توكنز في الرد للموديلات العادية.
  static const int kChatMaxTokens = 1024;

  /// عيلة الاستدلال بتحسب توكنز التفكير جوه نفس الميزانية، فميزانية صغيرة
  /// بتخلص قبل ما تكتب أي كلام وترجع رد فاضي. عشان كده الميزانية أكبر.
  static const int kReasoningMaxTokens = 8192;

  /// جسم طلب OpenAI وأي مزوّد متوافق معاه.
  /// الباراميترات بتتبني على حسب المزوّد وعيلة الموديل، مش شكل واحد للكل:
  /// عيلة gpt-5/gpt-6 وo-series بتقبل `max_completion_tokens` بس وبترفض
  /// `max_tokens` و`temperature` و`top_p` بخطأ 400، وباقي الموديلات
  /// (وكل المزوّدين المتوافقين) بتقبل `max_tokens` و`temperature` عادي.
  /// مش بنبعت أي باراميتر تاني، عشان الطلب ميرجعش 400 على حاجة زيادة.
  static Map<String, dynamic> openAiBody(
    List<Msg> messages,
    String model, {
    String system = kDefaultInstruction,
    bool images = false,
    String provider = 'openai',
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
    final bool reasoning = usesReasoningParams(provider, model);
    return <String, dynamic>{
      if (model.trim().isNotEmpty) 'model': model.trim(),
      'messages': list,
      if (reasoning)
        'max_completion_tokens': kReasoningMaxTokens
      else ...<String, dynamic>{
        'max_tokens': kChatMaxTokens,
        'temperature': 0.6,
      },
    };
  }

  /// هل نبعت باراميترات عيلة الاستدلال؟ أيوه لو الموديل من العيلة دي
  /// والطلب رايح لـ OpenAI نفسها. المزوّدين المتوافقين (Groq، OpenRouter،
  /// Mistral، ...) بيقبلوا `max_tokens` و`temperature` حتى لو اسم الموديل
  /// فيه gpt-5، فبنبعتلهم الشكل القديم.
  static bool usesReasoningParams(String provider, String model) {
    final String p = provider.trim().toLowerCase();
    if (p != 'openai') return false;
    return isReasoningModelId(model);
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
    final ProviderError? failure = parseProviderError(body);
    if (failure != null && !failure.isEmpty) {
      throw AppError(failure.detail, rejection: keyRejectionFor(body: body));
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
      final ProviderError? failure = parseProviderError(raw);
      if (failure != null && !failure.isEmpty) {
        throw AppError(
          l.t('المزوّد رفض الطلب: ${failure.detail}',
              'The provider rejected the request: ${failure.detail}'),
        );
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
    // جوجل بيحط السبب في {"error": {"code": 400, "message": ...,
    // "status": "INVALID_ARGUMENT"}}. بنعرض رسالته زي ما هي.
    final ProviderError? failure = parseProviderError(body);
    if (failure != null && !failure.isEmpty) {
      throw AppError(
        l.t('جوجل رفض الطلب: ${failure.detail}',
            'Google rejected the request: ${failure.detail}'),
      );
    }
    final dynamic candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      final dynamic feedback = decoded['promptFeedback'];
      final String blocked =
          feedback is Map ? _errText(feedback['blockReason']) : '';
      if (blocked.isNotEmpty) {
        throw AppError(
          l.t('جوجل وقف الطلب: ${blockReasonText(blocked)} جرّب صياغة تانية.',
              'Google stopped the request: ${blockReasonText(blocked)} Try rephrasing.'),
        );
      }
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

  /// كلمات معناها إن رصيد الحساب نفسه خلص أو محتاج فلوس. الحالة دي الاستنى
  /// وإعادة المحاولة مش بيحلوها.
  static const List<String> _billingSignals = <String>[
    'insufficient_quota',
    'exceeded your current quota',
    'exceed your current quota',
    'credit balance is too low',
    'insufficient credit',
    'insufficient funds',
    'no credits',
    'out of credits',
    'payment required',
    'payment_required',
    'account is deactivated',
    'billing',
  ];

  /// حد "كل دقيقة" أو "كل ثانية" ده rate limit عادي بيتحل بالاستنى، حتى لو
  /// جوجل كتبت كلمة quota في الرسالة (بتكتبها في الحالتين).
  static final RegExp _perUnitLimit =
      RegExp(r'per[\s_-]*(minute|min|second|sec)\b');

  /// المدة اللي المزوّد طلب الانتظارها: "Please try again in 7.66s" أو
  /// {"retryDelay": "37s"}. بالثواني، أو null لو مفيش طلب واضح.
  static final RegExp _retryDelay = RegExp(
    r'(?:try again in|retry after|retrydelay"?\s*:?)\s*"?(\d+(?:\.\d+)?)\s*'
    r'(milliseconds?|ms|seconds?|secs?|sec|s|minutes?|mins?|min|m)\b',
  );

  /// رسالة الخطأ بالعربي، ومعاها سبب المزوّد الحقيقي لما يبعته.
  /// الغلاف عربي زي ما هو، وجواه رسالة المزوّد نفسه (`error.message`) مع
  /// الكود والنوع لو موجودين، عشان المستخدم يعرف السبب بدل "رفض الطلب (400)"
  /// وبس. عمرها ما بتعرض stack trace ولا استثناء من جوه التطبيق.
  ///
  /// كل حالة ليها جملة عربي واحدة بتقول حصل إيه واللي المستخدم يعمله بعد كده،
  /// والكود الرقمي مبيظهرش لوحده أبداً.
  static String errorFor(int status, String body) {
    final String lower = body.toLowerCase();
    final ProviderError? failure = parseProviderError(body);
    final String? detail =
        (failure == null || failure.isEmpty) ? null : failure.detail;
    final String codeType =
        '${failure?.code ?? ''} ${failure?.type ?? ''}'.toLowerCase();
    String withDetail(String ar, String en) =>
        detail == null ? l.t(ar, en) : l.t('$ar: $detail', '$en: $detail');

    // 429 مش حالة واحدة، ولكل حالة كلام مختلف: فلوس خلصت (الحل مش الاستنى)،
    // حصة يومية بترجع لوحدها، حد سريع بيتحل بالاستنى، أو حاجة مش واضحة.
    final _LimitKind kind = _limitKind(lower, codeType);
    if (status == 402 || kind == _LimitKind.billing) {
      return withDetail(
        'الحساب اللي ورا المفتاح ده مفيش فيه رصيد خلاص، والاستنى مش هيحل '
            'المشكلة. زوّد رصيد في حساب المزوّد، أو غيّر لمزوّد تاني '
            '(Gemini عنده حصة مجانية).',
        'The account behind this key is out of credit, and waiting will not '
            'fix it. Add credit in the provider account, or switch to another '
            'provider (Gemini has a free tier).',
      );
    }
    if (status == 429) {
      if (kind == _LimitKind.dailyQuota) {
        if (_looksLikeGoogle(lower)) {
          final int hour = _dailyResetLocalHour();
          return withDetail(
            'الحصة اليومية المجانية للموديل ده خلصت، وبترجع تاني بعد نص ليل '
                'بتوقيت كاليفورنيا (حوالي الساعة $hour بتوقيت جهازك). مش محتاج '
                'تدفع حاجة: استنى لبكرة أو جرّب موديل تاني.',
            'The free daily allowance for this model is used up. It comes back '
                'after midnight Pacific time (about $hour:00 on this device '
                'clock). You do not need to pay anything: wait until tomorrow '
                'or try another model.',
          );
        }
        return withDetail(
          'الحصة اليومية المسموحة للموديل ده خلصت، وبترجع تاني بكرة. مش محتاج '
              'تدفع حاجة: استنى لبكرة أو جرّب موديل تاني.',
          'The daily allowance for this model is used up and comes back '
              'tomorrow. You do not need to pay anything: wait until tomorrow '
              'or try another model.',
        );
      }
      if (kind == _LimitKind.shortThrottle) {
        final String wait = _waitHint(_retryAfterSeconds(lower));
        return withDetail(
          'المزوّد وقف الطلبات دلوقتي لأنه وصل للحد المسموح في الوقت ده. $wait',
          'The provider is throttling requests right now. $wait',
        );
      }
      return withDetail(
        'المزوّد رفض الطلب دلوقتي لأنه وصل لحد استخدام، والتطبيق مش عارف نوع '
            'الحد. جرّب تاني بعد شوية، ولو فضل يحصل جرّب مزوّد أو موديل تاني.',
        'The provider refused the request because a usage limit was hit, and '
            'the app cannot tell which limit. Try again in a while, and if it '
            'keeps happening try another provider or model.',
      );
    }
    if (status == 413 || _looksTooLarge(lower)) {
      return withDetail(
        'الطلب كبير على المزوّد (كلام كتير أو صورة كبيرة). قصّر الرسالة أو '
            'صغّر الصورة وجرّب تاني.',
        'The request is too large for the provider (too much text or a big '
            'image). Shorten the message or the image and try again.',
      );
    }
    if (status == 401) {
      return withDetail(
        'المفتاح غلط أو منتهي أو اتقفل. افتح "النماذج" وحدّث المفتاح.',
        'The key is wrong, expired or revoked. Open Models and update the key.',
      );
    }
    if (status == 403) {
      return withDetail(
        'المفتاح مش مسموح له بالطلب ده: ممكن الموديل مش متاح لحسابك، أو بلدك '
            'مش مدعومة، أو الحساب محتاج توثيق. راجع حساب المزوّد أو جرّب موديل '
            'تاني.',
        'The key is not allowed to make this request: the model may not be '
            'available for your account, your region may not be supported, or '
            'the account may need verification. Check the provider account or '
            'try another model.',
      );
    }
    if (status == 404) {
      if (_looksLikeBadUrl(lower)) {
        return withDetail(
          'رابط الطلب مش صح (المزوّد مش لاقي المسار ده). راجع رابط الـAPI في '
              'شاشة "النماذج".',
          'The request URL is wrong (the provider has no such path). Check the '
              'API URL in Models.',
        );
      }
      return withDetail(
        'اسم الموديل مش موجود عند المزوّد. افتح "النماذج" واختار اسم من '
            'القايمة.',
        'The provider has no such model id. Open Models and pick an id from '
            'the list.',
      );
    }
    if (status == 400) {
      if (lower.contains('api key not valid') ||
          lower.contains('api_key_invalid') ||
          lower.contains('api key expired') ||
          lower.contains('invalid api key')) {
        return withDetail(
          'المفتاح مش صحيح. اتأكد إنك نسخته كامل.',
          'The key is not valid. Make sure you copied all of it.',
        );
      }
      if (_looksUnsupported(lower)) {
        return withDetail(
          'الموديل ده مش بيدعم الإعداد اللي التطبيق بيبعته (زي إعداد مش '
              'موجود في الموديل ده). جرّب موديل تاني من قايمة النماذج.',
          'This model does not support the settings the app sends. Try another '
              'model from the list.',
        );
      }
      return withDetail(
        'المزوّد رفض الطلب لأن فيه حاجة في الطلب نفسه مش مقبولة عنده. جرّب '
            'موديل تاني من قايمة النماذج.',
        'The provider rejected the request because something in it is not '
            'accepted. Try another model from the list.',
      );
    }
    if (status >= 500) {
      return withDetail(
        'سيرفر المزوّد فيه مشكلة دلوقتي، ومش من عندك. جرّب تاني بعد شوية.',
        'The provider server has a problem right now, not on your side. Try '
            'again in a little while.',
      );
    }
    return withDetail(
      'المزوّد رجّع خطأ مش متوقع (كود $status). جرّب تاني، ولو فضل يحصل جرّب '
          'مزوّد تاني.',
      'The provider returned an unexpected error (code $status). Try again, '
          'and if it keeps happening try another provider.',
    );
  }

  /// بيصنّف 429 من جسم رد المزوّد.
  static _LimitKind _limitKind(String lower, String codeType) {
    final String text = '$lower $codeType';
    // 1) فلوس أو رصيد: الحل مش الاستنى.
    for (final String signal in _billingSignals) {
      if (text.contains(signal)) return _LimitKind.billing;
    }
    // 2) حصة يومية: بترجع تاني لوحدها، ومش محتاج تدفع حاجة.
    if (_looksDailyQuota(text)) return _LimitKind.dailyQuota;
    // 3) حد سريع (في الدقيقة أو الثانية، أو المزوّد طلب وقت انتظار).
    if (_perUnitLimit.hasMatch(text) ||
        text.contains('rate_limit') ||
        text.contains('rate limit') ||
        text.contains('too many requests') ||
        _retryAfterSeconds(text) != null) {
      return _LimitKind.shortThrottle;
    }
    // 4) مش واضح.
    return _LimitKind.unknown;
  }

  /// حد يومي: "per day" أو quotaId زي GenerateRequestsPerDay... أو RPD.
  static bool _looksDailyQuota(String text) {
    if (text.contains('per day') ||
        text.contains('per_day') ||
        text.contains('perday') ||
        text.contains('daily limit') ||
        text.contains('daily quota') ||
        text.contains('requests per day') ||
        text.contains('tokens per day')) {
      return true;
    }
    return RegExp(r'\brpd\b').hasMatch(text);
  }

  /// هل الرد ده من جوجل؟ (علامات خاصة بجوجل بس، عشان موديل اسمه
  /// "google/gemini" عند مزوّد تاني ميخليش التطبيق يحسبها جوجل.)
  static bool _looksLikeGoogle(String text) =>
      text.contains('googleapis') ||
      text.contains('resource_exhausted') ||
      text.contains('generativelanguage') ||
      text.contains('quota metric') ||
      text.contains('quotaid');

  /// الساعة اللي الحصة اليومية بترجع فيها بتوقيت الجهاز. جوجل بترجّعها بعد
  /// نص ليل بتوقيت المحيط الهادي، اللي هو 8 الصبح UTC في الشتا و7 الصبح UTC
  /// في الصيف.
  static int _dailyResetLocalHour() {
    final DateTime now = DateTime.now();
    final bool summer = now.month >= 4 && now.month <= 10;
    return DateTime.utc(now.year, now.month, now.day, summer ? 7 : 8)
        .toLocal()
        .hour;
  }

  /// الطلب نفسه أكبر من اللي المزوّد بيقبله (رسايل كتير أو صورة كبيرة).
  static bool _looksTooLarge(String lower) {
    for (final String signal in <String>[
      'too large',
      'too long',
      'payload too large',
      'request entity',
      'maximum context length',
      'context_length_exceeded',
      'exceeds the maximum',
      'too many tokens',
      'reduce the length',
      'image exceeds',
    ]) {
      if (lower.contains(signal)) return true;
    }
    return false;
  }

  /// 404 في الغالب معناه اسم موديل غلط، بس لو الرد بيتكلم عن المسار نفسه
  /// يبقى الرابط هو الغلط.
  static bool _looksLikeBadUrl(String lower) {
    if (lower.contains('model')) return false;
    for (final String signal in <String>[
      'page not found',
      'no route',
      'unknown path',
      'cannot post',
      'invalid url',
      'not a valid url',
      '<!doctype',
      '<html',
    ]) {
      if (lower.contains(signal)) return true;
    }
    return false;
  }

  /// الموديل مش بيدعم الإعداد اللي التطبيق بيبعته (باراميتر أو نوع رسالة).
  static bool _looksUnsupported(String lower) {
    for (final String signal in <String>[
      'unsupported',
      'not supported',
      'does not support',
      'not allowed for this model',
      'only supports',
      'unknown parameter',
      'unrecognized',
    ]) {
      if (lower.contains(signal)) return true;
    }
    return false;
  }

  /// مدة الانتظار اللي المزوّد طلبها بالثواني، من غير ما نعدي ساعة.
  static int? _retryAfterSeconds(String text) {
    final Match? match = _retryDelay.firstMatch(text);
    if (match == null) return null;
    final double value = double.tryParse(match.group(1) ?? '') ?? 0;
    if (value <= 0) return null;
    final String unit = (match.group(2) ?? 's').toLowerCase();
    final bool millis = unit.startsWith('ms') || unit.startsWith('milli');
    final bool minutes = !millis && unit.startsWith('m');
    double seconds = value;
    if (millis) seconds = value / 1000;
    if (minutes) seconds = value * 60;
    final int rounded = seconds.ceil();
    if (rounded < 1) return 1;
    return rounded > 3600 ? 3600 : rounded;
  }

  /// جملة الانتظار، ومكتوبة بالوقت اللي المزوّد طلبه لو طلبه.
  static String _waitHint(int? seconds) {
    if (seconds == null) {
      return l.t('استنى دقيقة وجرّب تاني.', 'Wait a minute and try again.');
    }
    if (seconds < 60) {
      if (seconds == 1) {
        return l.t(
          'استنى ثانية واحدة وجرّب تاني.',
          'Wait a second and try again.',
        );
      }
      if (seconds == 2) {
        return l.t(
          'استنى ثانيتين وجرّب تاني.',
          'Wait two seconds and try again.',
        );
      }
      // من 3 لـ 10 بالجمع المصري: "8 ثواني"، وفوق كده "37 ثانية".
      final String unit = seconds <= 10 ? 'ثواني' : 'ثانية';
      return l.t(
        'استنى $seconds $unit وجرّب تاني.',
        'Wait $seconds seconds and try again.',
      );
    }
    final int minutes = (seconds / 60).ceil();
    if (minutes == 1) {
      return l.t('استنى دقيقة وجرّب تاني.', 'Wait a minute and try again.');
    }
    if (minutes == 2) {
      return l.t(
        'استنى دقيقتين وجرّب تاني.',
        'Wait two minutes and try again.',
      );
    }
    final String unit = minutes <= 10 ? 'دقايق' : 'دقيقة';
    return l.t(
      'استنى $minutes $unit وجرّب تاني.',
      'Wait $minutes minutes and try again.',
    );
  }

  /// رسالة الاتصال بالعربي. SocketException واحدة بتطلع لحالات مختلفة:
  /// مفيش نت خالص، أو النت شغال واسم السيرفر مش بيتحوّل لعنوان (DNS)، أو
  /// السيرفر نفسه مش بيرد. كل واحدة ليها كلام مختلف، عشان المستخدم ميشوفش
  /// "مفيش اتصال بالنت" وهو واصل النت.
  static String connectionError(Object error) {
    final String text = _connectionText(error).toLowerCase();
    if (text.contains('host lookup') ||
        text.contains('name or service not known') ||
        text.contains('nodename nor servname') ||
        text.contains('no address associated') ||
        text.contains('name resolution') ||
        text.contains('dns')) {
      return l.t(
        'الجهاز مش عارف يوصل لسيرفر المزوّد (اسم الموقع مش بيتحوّل لعنوان، '
            'غالباً مشكلة DNS أو حجب في الشبكة). جرّب شبكة تانية أو بيانات '
            'الموبايل.',
        'The device cannot reach the provider server (the host name does not '
            'resolve, usually a DNS or network block). Try another network or '
            'mobile data.',
      );
    }
    if (text.contains('network is unreachable') ||
        text.contains('no route to host') ||
        text.contains('network is down') ||
        text.contains('offline')) {
      return l.t(
        'الجهاز مش واصل للنت. اتأكد من الواي فاي أو بيانات الموبايل وجرّب تاني.',
        'The device has no internet connection. Check Wi-Fi or mobile data and '
            'try again.',
      );
    }
    if (text.contains('connection refused')) {
      return l.t(
        'سيرفر المزوّد رفض الاتصال. جرّب تاني بعد شوية.',
        'The provider server refused the connection. Try again in a little '
            'while.',
      );
    }
    if (error is SocketException) {
      return l.t(
        'مفيش اتصال بسيرفر المزوّد. اتأكد من النت وجرّب تاني.',
        'There is no connection to the provider server. Check your internet '
            'and try again.',
      );
    }
    return l.t(
      'الاتصال بالسيرفر اتقطع قبل ما يرد. جرّب تاني.',
      'The connection to the server dropped before it replied. Try again.',
    );
  }

  /// نص الخطأ من غير أي تنسيق، عشان ندوّر على السبب الحقيقي جواه.
  static String _connectionText(Object error) {
    if (error is SocketException) {
      final String os = error.osError?.message ?? '';
      return '${error.message} $os';
    }
    if (error is http.ClientException) return error.message;
    return error.toString();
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
    final String email = jsonText(json['email']).trim();
    final String id = jsonText(json['id']).trim();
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
    final String a = jsonText(json['a']).trim();
    final String u = jsonText(json['u']).trim();
    if (a.isEmpty || u.isEmpty) return null;
    return AuthSession(
      accessToken: a,
      refreshToken: jsonText(json['r']),
      expiresAt: jsonInt(json['e']),
      userId: u,
      email: jsonText(json['m']),
    );
  }

  /// بيقرا رد الخدمة (access_token, refresh_token, expires_in, user).
  static AuthSession? fromResponse(String body) {
    try {
      final Map<String, dynamic>? d = jsonMap(jsonDecode(body));
      if (d == null) return null;
      final Map<String, dynamic>? user = jsonMap(d['user']);
      final String access = jsonText(d['access_token']).trim();
      final String userId = user == null ? '' : jsonText(user['id']).trim();
      if (access.isEmpty || userId.isEmpty) return null;
      final int ttl = jsonInt(d['expires_in'], 3600);
      return AuthSession(
        accessToken: access,
        refreshToken: jsonText(d['refresh_token']),
        expiresAt: DateTime.now().millisecondsSinceEpoch +
            (ttl > 0 ? ttl : 3600) * 1000,
        userId: userId,
        email: user == null ? '' : jsonText(user['email']),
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

  /// بيقفل أي اتصالات مفتوحة. الشاشة بتنده عليه لما تتقفل.
  void close() {}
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
    if (bad != null) {
        throw AppError(bad, rejection: const KeyRejection(KeyRejectReason.wrongUrl));
      }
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
    } on SocketException catch (error) {
      throw AppError(ChatApi.connectionError(error));
    } on HandshakeException {
      throw AppError(l.t('الاتصال مش آمن. جرّب تاني.', 'The connection is not secure. Try again.'));
    } on http.ClientException catch (error) {
      throw AppError(ChatApi.connectionError(error));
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

  @override
  void close() {
    try {
      _client.close();
    } catch (_) {
      // خلاص.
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

/// مرفق جاهز للإرسال: صورة أو فيديو أو ملف.
class PickedAttachment {
  const PickedAttachment({
    required this.bytes,
    required this.mime,
    required this.name,
    required this.kind,
  });

  final Uint8List bytes;
  final String mime;
  final String name;

  /// image أو video أو file.
  final String kind;

  int get size => bytes.length;
}

/// الحدود اللي المزوّدين بيقبلوها فعلاً، ورسالة واضحة لو اتعدت.
const int kMaxImageBytes = 3500000;
const int kMaxVideoBytes = 15000000;
const int kMaxFileBytes = 8000000;

String humanSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميجا';
  }
  return '${(bytes / 1024).toStringAsFixed(0)} كيلو';
}

/// بيرفض المرفق الكبير برسالة فيها الحجم المسموح، بدل ما المزوّد يرفضه بعدين.
void checkAttachmentSize(int bytes, String kind) {
  final int limit = kind == 'video'
      ? kMaxVideoBytes
      : (kind == 'image' ? kMaxImageBytes : kMaxFileBytes);
  if (bytes <= limit) return;
  throw AppError(
    l.t(
      'حجم الملف ${humanSize(bytes)} أكبر من المسموح (${humanSize(limit)}). '
          'صغّره أو اختار ملف أصغر.',
      'This file is ${humanSize(bytes)}, over the ${humanSize(limit)} limit. '
          'Compress it or pick a smaller one.',
    ),
    blocking: true,
  );
}

/// منتقي المرفقات: صورة أو فيديو من الجهاز، أو أي ملف.
class AttachmentPicker {
  const AttachmentPicker();

  Future<PickedAttachment?> pick(String kind) async {
    try {
      if (kind == 'image') {
        final picker.XFile? file = await picker.ImagePicker().pickImage(
          source: picker.ImageSource.gallery,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 85,
        );
        if (file == null) return null;
        final Uint8List bytes = await file.readAsBytes();
        final String mime = file.mimeType ?? 'image/jpeg';
        if (!kPhotoMimes.contains(mime)) {
          throw AppError(
            l.t(
              'نوع الصورة ده مش مدعوم ($mime). الصور المدعومة: JPG وPNG وWEBP.',
              'This image type is not supported ($mime). Supported: JPG, PNG, WEBP.',
            ),
            blocking: true,
          );
        }
        checkAttachmentSize(bytes.length, 'image');
        return PickedAttachment(
          bytes: bytes,
          mime: mime,
          name: file.name,
          kind: 'image',
        );
      }
      if (kind == 'video') {
        final picker.XFile? file = await picker.ImagePicker().pickVideo(
          source: picker.ImageSource.gallery,
          maxDuration: const Duration(minutes: 2),
        );
        if (file == null) return null;
        final Uint8List bytes = await file.readAsBytes();
        checkAttachmentSize(bytes.length, 'video');
        return PickedAttachment(
          bytes: bytes,
          mime: file.mimeType ?? 'video/mp4',
          name: file.name,
          kind: 'video',
        );
      }
      final picker_file.PlatformFile? file =
          await picker_file.FilePicker.pickFile();
      if (file == null) return null;
      final Uint8List bytes;
      try {
        bytes = await file.xFile.readAsBytes();
      } catch (_) {
        throw AppError(
          l.t('مقدرتش أقرا الملف ده.', 'Could not read this file.'),
          blocking: true,
        );
      }
      checkAttachmentSize(bytes.length, 'file');
      return PickedAttachment(
        bytes: bytes,
        mime: 'application/octet-stream',
        name: file.name,
        kind: 'file',
      );
    } on AppError {
      rethrow;
    } catch (_) {
      throw AppError(
        l.t('مقدرتش أفتح منتقي الملفات. جرّب تاني.', 'Could not open the file picker. Try again.'),
      );
    }
  }
}

/// رسالة واضحة لما المرفق مش مدعوم على الموديل الشغال.
String kVideoNeedsGemini() => l.t(
      'الفيديو بيتبعت لموديلات Google Gemini بس. الموديل الشغال مش بيقرا فيديو. '
          'اختار موديل Gemini من «النماذج»، أو ابعت صورة بدل الفيديو.',
      'Video goes to Google Gemini models only. The current model cannot read video. '
          'Pick a Gemini model in Models, or send an image instead.',
    );

String kFileNotSupported() => l.t(
      'المزوّدين دول بيقبلوا صور وفيديو، مش ملفات زي PDF أو Word. '
          'ابعت صورة أو فيديو، أو الصق نص الملف في الشات.',
      'These providers accept images and video, not documents like PDF or Word. '
          'Send an image or a video, or paste the text of the file into the chat.',
    );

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
      return checkPhoto(bytes, file.name, mimeType: file.mimeType);
    } on AppError {
      rethrow;
    } catch (_) {
      throw AppError(
        l.t('مقدرتش أفتح المعرض. جرّب تاني.', 'Could not open the gallery. Try again.'),
      );
    }
  }
}

/// الأنواع اللي المزوّدين بيقبلوها فعلاً. أي نوع تاني بيترفض هنا برسالة
/// عربي واضحة، بدل ما المزوّد يرفض الطلب بعد ما الصورة تتبعت.
const Set<String> kPhotoMimes = <String>{
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
};

/// بيتأكد من حجم الصورة ونوعها.
PickedPhoto checkPhoto(Uint8List bytes, String name, {String? mimeType}) {
  if (bytes.isEmpty) {
    throw AppError(l.t('الصورة فاضية.', 'The image is empty.'));
  }
  if (bytes.length > kMaxPhotoBytes) {
    throw AppError(
      l.t('الصورة كبيرة أوي. اختار صورة أصغر.', 'The image is too large. Pick a smaller one.'),
    );
  }
  final String declared = (mimeType ?? '').trim().toLowerCase();
  final String lower = name.toLowerCase();
  String mime = '';
  if (kPhotoMimes.contains(declared)) {
    mime = declared;
  } else if (lower.endsWith('.png')) {
    mime = 'image/png';
  } else if (lower.endsWith('.webp')) {
    mime = 'image/webp';
  } else if (lower.endsWith('.gif')) {
    mime = 'image/gif';
  } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    mime = 'image/jpeg';
  }
  if (mime.isEmpty) {
    throw AppError(
      l.t(
        'نوع الصورة ده مش مدعوم. اختار صورة JPG أو PNG أو WebP أو GIF.',
        'This image type is not supported. Pick a JPG, PNG, WebP or GIF image.',
      ),
    );
  }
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

/// بيحفظ الصورة فعلياً في تخزين الموبايل وبيرجّع المسار اللي اتحفظت فيه.
/// الأولوية لمجلد التطبيق نفسه (بيبان في مدير الملفات تحت Android/data)،
/// وبعده التخزين الداخلي بتاع التطبيق. لو الاتنين فشلوا، بيرمي خطأ مفهوم.
Future<String> saveImageToPhone(Uint8List bytes, String name) async {
  final List<String> roots = <String>[];

  // بنلاقي مجلد التطبيق بنفسه من غير ما نعرف اسم الحزمة بالظبط.
  for (final String base in const <String>[
    '/storage/emulated/0/Android/data',
    '/sdcard/Android/data',
  ]) {
    try {
      final Directory root = Directory(base);
      if (!await root.exists()) continue;
      await for (final FileSystemEntity entity in root.list(followLinks: false)) {
        final String package = entity.path.split('/').last;
        if (package.contains('jr') || package.contains('jostarika')) {
          roots.add('${entity.path}/files/Pictures');
        }
      }
    } catch (_) {
      // مش مسموح نقرا المجلد ده؛ بنكمل بالمسارات المعروفة.
    }
  }
  roots.add('/storage/emulated/0/Android/data/com.comjr.jr/files/Pictures');
  roots.add('/data/data/com.comjr.jr/files/Pictures');

  for (final String root in roots) {
    try {
      final Directory dir = Directory(root);
      await dir.create(recursive: true);
      final File file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      // المسار ده مش متاح على الجهاز ده؛ بنجرب اللي بعده.
    }
  }
  throw AppError(
    l.t(
      'مقدرتش أكتب الصورة في تخزين الموبايل. اتأكد إن فيه مساحة فاضية وجرّب تاني.',
      'Could not write the image to the phone storage. Check free space and try again.',
    ),
  );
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

/// ذاكرة صغيرة لنتيجة تحليل الرد. الشات بيعيد بناء الرسايل كتير (كل تغيير
/// حالة)، وتحليل نفس النص كل مرة بيتعب الشاشة على المحادثات الطويلة.
final Map<String, List<ReplyPart>> _partsCache = <String, List<ReplyPart>>{};

List<ReplyPart> replyParts(String text) {
  final List<ReplyPart>? hit = _partsCache[text];
  if (hit != null) return hit;
  final List<ReplyPart> parts = parseReply(text);
  if (_partsCache.length >= 120) _partsCache.clear();
  _partsCache[text] = parts;
  return parts;
}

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
    // علامة التنصيص اللي بعد = اختيارية. قبل كده كانت بتاكل أول حرف من
    // اسم الملف لما الموديل يكتب title=main.dart من غير علامات.
    final RegExpMatch? titled = RegExp(
      r'''(?:title|file|filename)\s*=\s*["']?([\w./\\\-]+)''',
    ).firstMatch(info);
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

  /// أصوات الجهاز اللي بتتكلم عربي.
  Future<List<VoiceInfo>> voices();

  /// السرعة والحدّة والصوت المختار.
  Future<void> configure({
    required double rate,
    required double pitch,
    required String voiceName,
  });

  /// بيقفل جلسات الصوت بتاعة الشاشة دي. الافتراضي: يوقف الاستماع والنطق.
  Future<void> dispose() async {
    await stopListening();
    await stopSpeaking();
  }
}

/// صوت واحد موجود على الجهاز: اسمه واللغة اللي بيتكلمها.
class VoiceInfo {
  const VoiceInfo(this.name, this.locale);

  final String name;
  final String locale;

  bool get isArabic => locale.toLowerCase().startsWith('ar');

  /// صوت مصري؟ ده اللي بنفضّله لأنه بينطق زي كلامنا.
  bool get isEgyptian {
    final String l = locale.toLowerCase().replaceAll('_', '-');
    return l == 'ar-eg' || l.startsWith('ar-eg-');
  }

  /// صوت سعودي/خليجي؟ تاني اختيار لو مفيش مصري.
  bool get isGulf {
    final String l = locale.toLowerCase().replaceAll('_', '-');
    return l.startsWith('ar-sa') ||
        l.startsWith('ar-ae') ||
        l.startsWith('ar-kw') ||
        l.startsWith('ar-qa') ||
        l.startsWith('ar-bh') ||
        l.startsWith('ar-om');
  }

  @override
  String toString() => name;
}

/// نبرة صوت: اسم عربي واضح + سرعة + حدّة + الصوت اللي تفضّله.
/// النبرة المختارة بتتطبق على كل الكلام في التطبيق.
class Tone {
  const Tone({
    required this.id,
    required this.ar,
    required this.en,
    required this.male,
    required this.rate,
    required this.pitch,
  });

  final String id;
  final String ar;
  final String en;
  final bool male;

  /// سرعة الكلام: 1.0 هي الطبيعية في flutter_tts، وأقل منها أبطأ.
  final double rate;
  final double pitch;

  String get label => l.t(ar, en);
  String get genderLabel =>
      male ? l.t('رجالي', 'Male') : l.t('نسائي', 'Female');
}

/// عشر نبرات: خمسة رجالي وخمسة نسائي.
const List<Tone> kTones = <Tone>[
  Tone(id: 'calm_m', ar: 'راجل هادي', en: 'Calm man', male: true, rate: 0.46, pitch: 0.90),
  Tone(id: 'warm_m', ar: 'راجل دافي', en: 'Warm man', male: true, rate: 0.50, pitch: 1.00),
  Tone(id: 'deep_m', ar: 'راجل جاد', en: 'Serious man', male: true, rate: 0.42, pitch: 0.78),
  Tone(id: 'young_m', ar: 'شاب خفيف', en: 'Light young man', male: true, rate: 0.56, pitch: 1.08),
  Tone(id: 'news_m', ar: 'مذيع أخبار', en: 'News reader', male: true, rate: 0.52, pitch: 0.95),
  Tone(id: 'calm_f', ar: 'ست هادية', en: 'Calm woman', male: false, rate: 0.46, pitch: 1.10),
  Tone(id: 'warm_f', ar: 'ست دافية', en: 'Warm woman', male: false, rate: 0.50, pitch: 1.20),
  Tone(id: 'young_f', ar: 'بنت خفيفة', en: 'Light young woman', male: false, rate: 0.56, pitch: 1.28),
  Tone(id: 'news_f', ar: 'مذيعة أخبار', en: 'News reader (f)', male: false, rate: 0.52, pitch: 1.14),
  Tone(id: 'firm_f', ar: 'ست حازمة', en: 'Firm woman', male: false, rate: 0.42, pitch: 1.04),
];

const String kDefaultToneId = 'calm_m';

Tone toneById(String id) {
  for (final Tone tone in kTones) {
    if (tone.id == id) return tone;
  }
  return kTones.first;
}

/// النص اللي بيتنطق فعلاً. الصوت بيقرا اللي بيوصله حرف بحرف، فأي مارك داون
/// أو كود أو إيموجي أو تطويل (ـ) بيطلع كلام غريب زي «السالامو عالاييكوووم».
/// الدالة دي بتشيل كل ده وبتسيب الكلام والترقيم بس، عشان يوقف في مكانه الصح.
String speakableText(String input) {
  String t = input;

  // كود: البلوكات اللي بين ``` والكود اللي بين ` بيتشالوا خلاص.
  t = t.replaceAll(RegExp(r'```[\s\S]*?```'), ' ');
  t = t.replaceAll(RegExp(r'`[^`\n]*`'), ' ');

  // صور وروابط مارك داون: الصورة بتتشال، والرابط بيسيب نصه.
  t = t.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ');
  t = t.replaceAllMapped(
    RegExp(r'\[([^\]]*)\]\([^)]*\)'),
    (Match m) => ' ${m.group(1) ?? ''} ',
  );

  // روابط خام وإيميلات: مبتتنطقش.
  t = t.replaceAll(RegExp(r'https?://\S+'), ' ');
  t = t.replaceAll(RegExp(r'www\.\S+'), ' ');
  t = t.replaceAll(RegExp(r'\S+@\S+\.\S+'), ' ');

  // عناوين وقوايم واقتباس وجداول.
  t = t.replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]*', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^[ \t]*[>*•][ \t]*', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^[ \t]*[-+][ \t]+', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^[ \t]*\d{1,3}[.)][ \t]+', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^[ \t]*[-=_*]{3,}[ \t]*$', multiLine: true), ' ');
  t = t.replaceAll(RegExp(r'\|'), ' ');

  // علامات التنسيق نفسها.
  t = t.replaceAll(RegExp(r'[*_~^#>=\\]+'), ' ');

  // حروف مخفية بتلخبط المحرّك.
  t = t.replaceAll(
    RegExp(r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]'),
    '',
  );

  // التطويل (ـ) هو أهم سبب في مد الحروف، وبيتشال خالص.
  t = t.replaceAll('\u0640', '');

  // إيموجي ورموز مش بتتنطق. لو سيبناها، بعض الأصوات بتقراها كلام.
  t = t.replaceAll(
    RegExp(r'[\u2190-\u2BFF\u2600-\u27BF\u2E00-\u2E7F\uFE0F\u20E3]'),
    ' ',
  );
  t = t.replaceAll(
    RegExp(r'[\u{1F000}-\u{1FAFF}\u{1F1E6}-\u{1F1FF}]', unicode: true),
    ' ',
  );

  // مسافات وترقيم: سطر جديد = وقفة قصيرة، وسطرين = وقفة أطول.
  t = t.replaceAll(RegExp(r'[ \t]+'), ' ');
  t = t.replaceAll(RegExp(r' *\n *'), '\n');
  t = t.replaceAll(RegExp(r'\n{2,}'), '. ');
  t = t.replaceAll(RegExp(r'\n'), '. ');
  t = t.replaceAll(RegExp(r'\s+([،,.!؟?;:])'), r'$1');
  t = t.replaceAll(RegExp(r'([،,.!؟?;:])(?=[^\s،,.!؟?;:])'), r'$1 ');
  t = t.replaceAll(RegExp(r'([.!؟?])\1{2,}'), r'$1');
  t = t.replaceAll(RegExp(r'([،,])\1+'), r'$1');
  t = t.replaceAll(RegExp(r'\s{2,}'), ' ');
  t = t.trim();

  // جملة من غير أي حرف أو رقم ملهاش لازمة.
  if (!RegExp(r'[A-Za-z\u0600-\u06FF0-9]').hasMatch(t)) return '';
  return t;
}

class DeviceVoice implements Voice {
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  double _rate = 0.46;
  double _pitch = 0.9;
  String _voice = '';
  String _autoVoice = '';

  /// آخر مرة اتأكدنا من الأصوات العربية: في صوت ولا لأ.
  bool _checkedVoices = false;
  bool _arabicAvailable = true;

  /// مشكلة النطق اللي المستخدم لازم يعرفها (مفيش صوت عربي مثلاً).
  String? _problem;

  String? get problem => _problem;

  /// في صوت عربي على الجهاز؟ بيتقرا بعد أول نطق.
  bool get hasArabicVoice => _arabicAvailable;

  /// بيقرا أصوات الجهاز مرة واحدة وبيختار أحسن صوت عربي.
  Future<List<VoiceInfo>> _allVoices() async {
    try {
      final dynamic raw = await _tts.getVoices;
      if (raw is! List) return <VoiceInfo>[];
      final List<VoiceInfo> list = <VoiceInfo>[];
      for (final dynamic item in raw) {
        if (item is! Map) continue;
        final String name = (item['name'] ?? '').toString();
        final String locale = (item['locale'] ?? '').toString();
        if (name.isEmpty) continue;
        if (!locale.toLowerCase().startsWith('ar') &&
            !name.toLowerCase().contains('ar-')) {
          continue;
        }
        list.add(VoiceInfo(name, locale));
      }
      list.sort((VoiceInfo a, VoiceInfo b) {
        int score(VoiceInfo v) {
          if (v.isEgyptian) return 0;
          if (v.isGulf) return 1;
          return 2;
        }

        final int byScore = score(a).compareTo(score(b));
        return byScore != 0 ? byScore : a.name.compareTo(b.name);
      });
      return list;
    } catch (_) {
      return <VoiceInfo>[];
    }
  }

  Future<String> _pickAutoVoice() async {
    if (_checkedVoices) return _autoVoice;
    _checkedVoices = true;
    final List<VoiceInfo> arabic = await _allVoices();
    _arabicAvailable = arabic.isNotEmpty;
    if (arabic.isEmpty) {
      _autoVoice = '';
      _problem = l.t(
        'مفيش صوت عربي متسطّب على الجهاز، فالصوت الحالي بيقرا العربي غلط '
            '(بيطوّل الحروف). نزّل صوت عربي من: إعدادات الجهاز ← النظام ← '
            'اللغات والإدخال ← تحويل النص لكلام ← تثبيت بيانات الصوت ← عربي.',
        'No Arabic voice is installed on this device, so the current voice '
            'reads Arabic wrong (stretching the letters). Install one from: '
            'device Settings > System > Languages & input > Text-to-speech '
            'output > Install voice data > Arabic.',
      );
    } else {
      _autoVoice = arabic.first.name;
      _problem = null;
    }
    return _autoVoice;
  }

  Future<void> _prepare() async {
    if (_ready) return;
    _ready = true;
    try {
      // ar-EG الأول: النطق المصري هو اللي بيفهم «السلام عليكم» صح.
      await _tts.setLanguage('ar-EG');
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(_pitch);
      await _tts.awaitSpeakCompletion(false);
      final String auto = await _pickAutoVoice();
      if (_voice.isEmpty && auto.isNotEmpty) {
        await _tts.setVoice(<String, String>{'name': auto});
      }
    } catch (_) {
      // لو المحرّك رفض إعداد، بنكمل بالباقي.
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
      await _tts.setLanguage('ar-EG');
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(_pitch);
      if (_voice.isNotEmpty) {
        await _tts.setVoice(<String, String>{'name': _voice});
      } else {
        final String auto = await _pickAutoVoice();
        if (auto.isNotEmpty) {
          await _tts.setVoice(<String, String>{'name': auto});
        }
      }
    } catch (_) {
      // مش كل الأجهزة بتقبل التغيير، مش مشكلة.
    }
  }

  @override
  Future<List<VoiceInfo>> voices() => _allVoices();

  @override
  Future<void> speak(String text) async {
    // التنضيف قبل النطق: ده اللي بيمنع «السالامو عالاييكوووم».
    final String clean = speakableText(text);
    if (clean.isEmpty) return;
    await _prepare();
    try {
      await _tts.stop();
      await _tts.speak(clean);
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

  @override
  Future<void> dispose() async {
    // جلسة الاستماع لازم تتقفل، وإلا المايك بيفضل ماسك بعد ما الشاشة تقفل.
    try {
      await _stt.cancel();
    } catch (_) {
      // خلاص.
    }
    await stopListening();
    await stopSpeaking();
  }
}

// ---------------------------------------------------------------------------
// نقطة البداية والثيم
// ---------------------------------------------------------------------------

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // لو شاشة وقعت، المستخدم يشوف كلام مفهوم بدل شاشة فيها استثناء خام.
  ErrorWidget.builder = (FlutterErrorDetails details) => Directionality(
        textDirection: TextDirection.rtl,
        child: Container(
          color: Ink.paper,
          alignment: Alignment.center,
          padding: EdgeInsets.all(24),
          child: Text(
            'حصلت مشكلة في الشاشة دي. اقفل التطبيق وافتحه تاني.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Ink.ink70, fontSize: 14),
          ),
        ),
      );
  AppState state;
  try {
    state = await AppState.load();
  } catch (_) {
    // آخر خطة: التطبيق بيفتح في الذاكرة حتى لو التخزين نفسه وقع.
    state = AppState(
      Store(MemoryPrefs()),
      Settings(),
      <Chat>[],
      const Profile(),
      degraded: true,
    );
    try {
      await state.activateIdentity();
    } catch (_) {}
  }
  runApp(JostarikaApp(state: state));
}

/// ألوان التطبيق: أبيض وأسود بس. مفيش ولا لون تاني في أي شاشة.
class Ink {
  const Ink._();

  /// الخلفية البيضا.
  static const Color paper = Color(0xFFFFFFFF);

  /// الحبر الأسود: كل الكلام والأيقونات.
  static const Color ink = Color(0xFF111114);

  static const Color ink70 = Color(0xB3111114);
  static const Color ink60 = Color(0x99111114);
  static const Color ink54 = Color(0x8A111114);
  static const Color ink38 = Color(0x61111114);

  /// خط رفيع جداً للحدود.
  static const Color hairline = Color(0x1F111114);
  static const Color hairlineSoft = Color(0x12111114);

  /// خلفية كارت الكود: أسود، والكلام أبيض.
  static const Color codeBg = Color(0xF2111114);
  static const Color codeFg = Color(0xFFF7F7F8);
  static const Color codeMuted = Color(0x8AF7F7F8);
  static const Color codeBorder = Color(0x1FFFFFFF);
}

ThemeData buildTheme() {
  const ColorScheme scheme = ColorScheme.light(
    primary: Ink.ink,
    onPrimary: Ink.paper,
    secondary: Ink.ink,
    onSecondary: Ink.paper,
    surface: Ink.paper,
    onSurface: Ink.ink,
    error: Color(0xFF2C2C31),
    onError: Ink.paper,
    outline: Ink.hairline,
    shadow: Color(0x14111114),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: Ink.paper,
    canvasColor: Ink.paper,
    dividerColor: Ink.hairline,
    iconTheme: const IconThemeData(color: Ink.ink),
    appBarTheme: const AppBarTheme(
      backgroundColor: Ink.paper,
      foregroundColor: Ink.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Ink.ink,
      contentTextStyle: TextStyle(color: Ink.paper, fontSize: 13),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Ink.paper,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Ink.paper,
      surfaceTintColor: Colors.transparent,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: Ink.ink70,
      textColor: Ink.ink,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Ink.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Ink.ink,
        foregroundColor: Ink.paper,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Ink.ink,
        side: const BorderSide(color: Ink.hairline),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      labelStyle: TextStyle(color: Ink.ink60),
      hintStyle: TextStyle(color: Ink.ink38),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(color: Ink.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: Ink.ink, width: 1.4),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: Ink.ink,
      thumbColor: Ink.ink,
      inactiveTrackColor: Ink.hairline,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Ink.ink),
    chipTheme: ChipThemeData(
      backgroundColor: Ink.paper,
      selectedColor: Ink.ink,
      labelStyle: const TextStyle(color: Ink.ink, fontSize: 12),
      secondaryLabelStyle: const TextStyle(color: Ink.paper, fontSize: 12),
      side: const BorderSide(color: Ink.hairline),
    ),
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
      themeMode: ThemeMode.light,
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
    if (!state.canEnter(auth)) {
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
  // حركة بطيئة جداً (٤٠ ثانية للفة) عشان تبان زي مية بتتحرك، مش وميض.
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 40),
  )..repeat();

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _drift,
      builder: (BuildContext context, Widget? child) {
        return DecoratedBox(
          decoration: const BoxDecoration(color: Ink.paper),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // نقط الحبر الشفافة اللي بتتحرك. في RepaintBoundary لوحدها عشان
              // الشاشة اللي فوقها مش تترسم معاها ٦٠ مرة في الثانية.
              RepaintBoundary(
                child: CustomPaint(painter: _WaterPainter(_drift.value)),
              ),
              RepaintBoundary(child: child ?? SizedBox.shrink()),
            ],
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// خلفية بيضا فيها كذا بقعة حبر سودة شفافة بتتحرك ببطء في مسارات متداخلة.
class _WaterPainter extends CustomPainter {
  const _WaterPainter(this.t);

  final double t;

  static const List<List<double>> _spots = <List<double>>[
    // x speed, y speed, x phase, y phase, radius (نسبة من أصغر ضلع), شفافية
    <double>[0.13, 0.09, 0.00, 0.25, 0.62, 0.075],
    <double>[0.09, 0.15, 0.35, 0.00, 0.48, 0.060],
    <double>[0.17, 0.11, 0.70, 0.55, 0.54, 0.050],
    <double>[0.11, 0.07, 0.20, 0.80, 0.40, 0.055],
    <double>[0.07, 0.19, 0.85, 0.40, 0.34, 0.045],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Ink.paper);
    if (size.isEmpty) return;
    final double side = size.shortestSide;
    for (final List<double> spot in _spots) {
      final double x =
          0.5 + 0.36 * math.sin(2 * math.pi * (spot[0] * t + spot[2]));
      final double y =
          0.5 + 0.34 * math.cos(2 * math.pi * (spot[1] * t + spot[3]));
      final Offset center = Offset(size.width * x, size.height * y);
      final double radius = side * spot[4];
      final Paint paint = Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Ink.ink.withValues(alpha: spot[5]),
            Ink.ink.withValues(alpha: spot[5] * 0.45),
            Ink.ink.withValues(alpha: 0),
          ],
          stops: const <double>[0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_WaterPainter oldDelegate) => oldDelegate.t != t;
}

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
      backgroundColor: Ink.paper,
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
                          Icon(page.icon, size: 76, color: Ink.ink),
                          SizedBox(height: 28),
                          Text(
                            page.titleLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Ink.ink,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 14),
                          Text(
                            page.bodyLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Ink.ink70,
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
                        color: i == _index ? Ink.ink : Ink.ink38,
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
  if (today) return l.t('النهاردة $clock', 'Today $clock');
  return '${two(time.day)}/${two(time.month)} $clock';
}

// ---------------------------------------------------------------------------
// شاشة الشات
/// علامة واضحة إن التطبيق بيبعت وبيستنى الرد: فقاعة صغيرة فيها تلات نقط
/// بتتحرك بالدور، مش دايرة فاضية بتلف.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key});

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('typingDots'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      decoration: BoxDecoration(
        color: Ink.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Ink.hairline),
      ),
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (BuildContext context, Widget? child) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < 3; i++)
                Padding(
                  padding: EdgeInsetsDirectional.only(end: i == 2 ? 0 : 3),
                  child: Opacity(
                    opacity: _dotOpacity(i),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: const BoxDecoration(
                        color: Ink.ink,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  double _dotOpacity(int index) {
    final double phase = (_pulse.value + index * 0.22) % 1.0;
    final double wave = phase < 0.5 ? phase * 2 : (1 - phase) * 2;
    return 0.25 + 0.75 * wave;
  }
}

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
  PickedAttachment? _pending;
  static const AttachmentPicker _attachments = AttachmentPicker();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _keys = <int, GlobalKey>{};

  /// رد شغال، لكل محادثة على حدة. المحادثة اللي فيها رد مش بتقبل رد تاني،
  /// فالدوس مرتين على الإرسال بيبعت رسالة واحدة. والمحادثة التانية بتقدر
  /// تسأل عادي والرد بيروح لمكانه.
  final Map<String, CancelToken> _turns = <String, CancelToken>{};

  /// الخطأ والملاحظة لكل محادثة، عشان رد فشل في محادثة مايظهرش في غيرها.
  final Map<String, String> _errorByChat = <String, String>{};
  final Map<String, String> _noteByChat = <String, String>{};
  final Map<String, KeyRejection> _rejectionByChat = <String, KeyRejection>{};

  String _chatId = '';
  bool _listening = false;
  bool _learning = false;
  bool _startingChat = false;
  int? _editing;
  String? _clip;
  String _dismissedClip = '';

  AppState get _state => widget.state;
  List<Msg> get _messages => _state.messages;
  bool get _muted => _state.settings.muted;
  bool get _handsFree => _state.handsFree;

  /// معرّف المحادثة المفتوحة دلوقتي.
  String get _openChatId => _state.chat?.id ?? '';

  /// فيه رد شغال في المحادثة المفتوحة؟
  bool get _sending => _turns.containsKey(_openChatId);
  String? get _error => _errorByChat[_openChatId];
  String? get _note => _noteByChat[_openChatId];
  KeyRejection? get _rejection => _rejectionByChat[_openChatId];

  @override
  void initState() {
    super.initState();
    _chatId = _openChatId;
    _state.addListener(_onState);
    _ensureChat();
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
    // أي رد لسه شغال بيتلغي: مفيش شاشة هتستقبله، ومفيش setState على State ميت.
    for (final CancelToken token in _turns.values) {
      token.cancel();
    }
    _turns.clear();
    if (widget.api == null) _api.close();
    if (widget.voice == null) {
      unawaited(_voice.dispose());
    } else {
      unawaited(_voice.stopListening());
      unawaited(_voice.stopSpeaking());
    }
    _input.dispose();
    _scroll.dispose();
    _keys.clear();
    if (_state.hidden) {
      final AppState state = _state;
      scheduleMicrotask(state.closeHidden);
    }
    super.dispose();
  }

  /// الشاشة محتاجة محادثة مفتوحة دايماً. لو المحادثة اتمسحت أو الهوية
  /// اتغيرت، بنفتح واحدة جديدة بدل ما الرسالة تتبعت في الفراغ.
  void _ensureChat() {
    if (_state.chat != null || _startingChat) return;
    _startingChat = true;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      _startingChat = false;
      if (!mounted) return;
      if (_state.chat == null) _state.startChat();
    });
  }

  void _onState() {
    if (!mounted) return;
    final String chatId = _openChatId;
    bool changed = false;
    if (chatId != _chatId) {
      _chatId = chatId;
      // مفاتيح الرسايل وعرض الكليبورد بتاع المحادثة اللي قبلها مالهاش لازمة.
      _keys.clear();
      _clip = null;
      if (_editing != null) {
        _editing = null;
      }
      changed = true;
    }
    // التعديل بيتلغي لو الرسالة اللي كنا بنعدلها مش موجودة.
    final int? editing = _editing;
    if (editing != null && editing >= _messages.length) {
      _editing = null;
      changed = true;
    }
    // لو الموديل اتغير لموديل بيقبل صور، تحذير الصور مالهاش لازمة.
    final String? error = _errorByChat[chatId];
    if (error != null &&
        error == kNoVisionMessage() &&
        _state.settings.activeVision) {
      _errorByChat.remove(chatId);
      changed = true;
    }
    if (changed) setState(() {});
    _jumpToFocus();
    _ensureChat();
  }

  /// بتحط رسالة خطأ للمحادثة المفتوحة، أو بتشيلها بـnull.
  void _setError(String? text) {
    if (!mounted) return;
    final String chatId = _openChatId;
    setState(() {
      _rejectionByChat.remove(chatId);
      if (text == null) {
        _errorByChat.remove(chatId);
      } else {
        _errorByChat[chatId] = text;
      }
    });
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
    final String? kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              key: const Key('attachImage'),
              leading: const Icon(Icons.image_outlined),
              title: Text(l.t('صورة', 'Image')),
              onTap: () => Navigator.of(context).pop('image'),
            ),
            ListTile(
              key: const Key('attachVideo'),
              leading: const Icon(Icons.videocam_outlined),
              title: Text(l.t('فيديو', 'Video')),
              subtitle: Text(
                l.t('لموديلات Gemini فقط', 'Gemini models only'),
                style: const TextStyle(fontSize: 11, color: Ink.ink38),
              ),
              onTap: () => Navigator.of(context).pop('video'),
            ),
            ListTile(
              key: const Key('attachFile'),
              leading: const Icon(Icons.attach_file),
              title: Text(l.t('ملف', 'File')),
              subtitle: Text(
                l.t('PDF أو Word أو أي ملف', 'PDF, Word or any file'),
                style: const TextStyle(fontSize: 11, color: Ink.ink38),
              ),
              onTap: () => Navigator.of(context).pop('file'),
            ),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    try {
      final PickedAttachment? picked = kind == 'image'
          ? await _photoAttachment()
          : await _attachments.pick(kind);
      if (!mounted || picked == null) return;
      // الملف العادي مش بيتبعت للمزوّد، فبنقول السبب قبل ما يتحط في الشات.
      if (picked.kind == 'file') {
        _setProblem(AppError(kFileNotSupported(), blocking: true));
        return;
      }
      if (picked.kind == 'video' &&
          _state.settings.active?.provider != 'gemini') {
        _setProblem(AppError(kVideoNeedsGemini(), blocking: true));
        return;
      }
      if (picked.kind == 'image' && !_state.settings.activeVision) {
        _setProblem(AppError(kNoVisionMessage(), blocking: true));
        return;
      }
      setState(() {
        _pending = picked;
        _errorByChat.remove(_openChatId);
        _rejectionByChat.remove(_openChatId);
      });
    } on AppError catch (error) {
      _setProblem(error);
    } catch (_) {
      _setError(
        l.t(
          'مقدرتش أفتح المعرض. جرّب تاني.',
          'Could not open the gallery. Try again.',
        ),
      );
    }
  }

  /// الصور بتمر على منتقي الصور القديم (بصغّر وبفحص النوع)، وبنلفّها كمرفق.
  Future<PickedAttachment?> _photoAttachment() async {
    final PickedPhoto? photo = await _photos.pick();
    if (photo == null) return null;
    checkAttachmentSize(photo.bytes.length, 'image');
    return PickedAttachment(
      bytes: photo.bytes,
      mime: photo.mime,
      name: 'صورة.${photo.mime.split('/').last}',
      kind: 'image',
    );
  }

  /// بيحط المشكلة في الشات بنفس شكل بلوك التفاصيل.
  void _setProblem(AppError error) {
    if (!mounted) return;
    final String chatId = _openChatId;
    setState(() {
      _errorByChat[chatId] = error.message;
      _rejectionByChat[chatId] = problemFor(error);
    });
  }

  /// بتشغّل دور واحد (رسالة وردها) في المحادثة المفتوحة. بترجع فوراً لو فيه
  /// دور شغال في نفس المحادثة، والحجز بيحصل قبل أي انتظار عشان الدوس مرتين
  /// ميبعتش مرتين.
  Future<void> _turn(
    Future<void> Function(CancelToken token, int epoch, String chatId) work,
  ) async {
    final String chatId = _openChatId;
    if (chatId.isEmpty || _turns.containsKey(chatId)) return;
    final CancelToken token = CancelToken();
    _turns[chatId] = token;
    final int epoch = _state.epoch;
    if (mounted) {
      setState(() {
        _errorByChat.remove(chatId);
        _noteByChat.remove(chatId);
        _rejectionByChat.remove(chatId);
      });
    }
    try {
      await work(token, epoch, chatId);
    } on StoppedException {
      if (mounted) {
        setState(
          () => _noteByChat[chatId] = l.t('الرد اتوقف.', 'Reply stopped.'),
        );
      }
    } on AppError catch (error) {
      if (mounted) {
        setState(() {
          _errorByChat[chatId] = error.message;
          // كل مشكلة بتاخد بلوك التفاصيل، مشاكل المفتاح بس.
          _rejectionByChat[chatId] = problemFor(error);
        });
      }
      await _dropHandsFree();
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorByChat[chatId] = l.t(
            'حصلت مشكلة مش متوقعة. جرّب تاني.',
            'Something unexpected happened. Try again.',
          ),
        );
      }
      await _dropHandsFree();
    } finally {
      _turns.remove(chatId);
      if (mounted) setState(() {});
    }
  }

  /// الوضع الصوتي بيتقفل لو الرد فشل، عشان مايفضلش مستني رد مش جاي.
  Future<void> _dropHandsFree() async {
    if (!_state.handsFree) return;
    try {
      await _state.setHandsFree(false);
    } catch (_) {
      // الحفظ فشل، لكن الحالة في الذاكرة اتغيرت خلاص.
    }
  }

  Future<void> _send([String? preset]) async {
    final String chatId = _openChatId;
    if (chatId.isEmpty || _turns.containsKey(chatId)) return;
    String text = (preset ?? _input.text).trim();
    final PickedAttachment? photo = preset == null ? _pending : null;
    if (text.isEmpty && photo == null) return;
    final int? editing = _editing;
    if (photo != null && editing == null) {
      if (photo.kind == 'image' && !_state.settings.activeVision) {
        // مفيش إرسال. المرفق بيفضل في الشات لحد ما يغيّر النموذج.
        _setProblem(AppError(kNoVisionMessage(), blocking: true));
        return;
      }
      if (photo.kind == 'video' &&
          _state.settings.active?.provider != 'gemini') {
        _setProblem(AppError(kVideoNeedsGemini(), blocking: true));
        return;
      }
      if (text.isEmpty) {
        text = photo.kind == 'video'
            ? l.t('شوف الفيديو ده وقولي إيه اللي فيه.', 'Watch this video and tell me what is in it.')
            : l.t('اشرحلي الصورة دي.', 'Describe this image.');
      }
    }
    if (text.isEmpty) return;
    if (text.length > kMaxMessageChars) {
      _setError(
        l.t(
          'الرسالة طويلة أوي (${text.length} حرف، والحد $kMaxMessageChars). اقسمها لجزئين، أو حط النص في الكليبورد واستخدم "لخص".',
          'This message is too long (${text.length} characters, the limit is $kMaxMessageChars). Split it, or put the text on the clipboard and use "Summarize".',
        ),
      );
      return;
    }
    if (preset == null) _input.clear();
    if (editing != null) {
      setState(() {
        _editing = null;
        _pending = null;
      });
      await _turn((CancelToken token, int epoch, String id) async {
        await _state.editMessage(editing, text, chatId: id);
        if (!mounted || token.cancelled) return;
        _scrollEnd();
        await _reply(id, token, epoch);
      });
      return;
    }
    if (photo != null) {
      if (mounted) setState(() => _pending = null);
    }
    await _turn((CancelToken token, int epoch, String id) async {
      await _state.addMessage(
        Msg(
          'user',
          text,
          at: DateTime.now(),
          image: photo?.bytes,
          imageMime: photo?.mime ?? 'image/jpeg',
          attachmentName: photo?.name ?? '',
          attachmentKind: photo?.kind ?? '',
          attachmentSize: photo?.size ?? 0,
        ),
        epoch: epoch,
        chatId: id,
      );
      if (!mounted || token.cancelled) return;
      _scrollEnd();
      await _reply(id, token, epoch);
    });
  }

  String _lastUserText(List<Msg> messages) {
    for (final Msg message in messages.reversed) {
      if (message.fromUser) return message.text;
    }
    return '';
  }

  /// بيطلب الرد على المحادثة [chatId] زي ما كانت في لحظة الإرسال، وبيكتب
  /// الرد فيها بالظبط حتى لو المستخدم فتح محادثة تانية في النص.
  Future<void> _reply(String chatId, CancelToken cancel, int epoch) async {
    final List<Msg> snapshot =
        ChatApi.context(List<Msg>.of(_state.messagesOf(chatId)));
    final String userText = _lastUserText(snapshot);
    final Reply reply = await _api.ask(
      settings: _state.settings,
      messages: snapshot,
      system: _state.systemInstructionFor(chatId),
      attachImages: true,
      cancel: cancel,
    );
    // الهوية اتغيرت أو الرد اتلغى: مبيتكتبش ومبيتقالش.
    if (!mounted || _state.epoch != epoch || cancel.cancelled) return;
    final String shown = cleanReply(reply.text, userText: userText);
    await _state.addMessage(
      Msg('model', shown, at: DateTime.now()),
      epoch: epoch,
      chatId: chatId,
    );
    if (!mounted || _state.epoch != epoch) return;
    if (reply.note != null) {
      setState(() => _noteByChat[chatId] = reply.note!);
    }
    _scrollEnd();
    if (!_muted) await _voice.speak(shown);
    if (!mounted || _state.epoch != epoch) return;
    unawaited(_learn(epoch, chatId));
    if (_handsFree) unawaited(_listenOnce());
  }

  /// بيوقف الرد اللي بيتولد في المحادثة المفتوحة. الدوس مرتين مش بيضر.
  void _stop() {
    final String chatId = _openChatId;
    final CancelToken? cancel = _turns[chatId];
    if (cancel == null) return;
    cancel.cancel();
    unawaited(_voice.stopSpeaking());
    if (!mounted) return;
    setState(() => _noteByChat[chatId] = l.t('الرد اتوقف.', 'Reply stopped.'));
  }

  /// بعد كل رد: نسأل الموديل لو فيه حقيقة جديدة عن المستخدم نحفظها.
  /// بنبعت آخر شوية رسايل بس، والرد اللي مش من المحادثة دي مبيتعلمش منها.
  Future<void> _learn(int epoch, String chatId) async {
    if (_learning || _state.hidden || chatId == kHiddenChatId) return;
    if (_state.epoch != epoch) return;
    final List<Msg> all = _state.messagesOf(chatId);
    if (all.length < 4) return;
    final List<Msg> recent =
        all.length > 8 ? all.sublist(all.length - 8) : List<Msg>.of(all);
    _learning = true;
    try {
      final List<String> facts = await _api.facts(
        settings: _state.settings,
        messages: recent,
      );
      if (!mounted || _state.epoch != epoch) return;
      if (facts.isNotEmpty) await _state.mergeFacts(facts);
    } catch (_) {
      // الذاكرة ميزة إضافية: لو فشلت مش بنزعج المستخدم.
    } finally {
      _learning = false;
    }
  }

  // ------------------------------ الصوت ------------------------------

  /// الكلام اللي بيتحول لنص بيتكتب في الكبسولة من غير setState، عشان
  /// الشاشة ما تتبنيش من الأول مع كل كلمة جزئية.
  void _onSpeech(String text, bool isFinal) {
    if (!mounted) return;
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: text.length);
    if (!isFinal) return;
    setState(() => _listening = false);
    unawaited(_send(text));
  }

  Future<void> _listenOnce() async {
    if (!_handsFree) return;
    final bool ok = await _voice.startListening(_onSpeech);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _listening = false;
        _errorByChat[_openChatId] = l.t(
          'المايك مش متاح. اتأكد إن التطبيق واخد صلاحية المايك.',
          'Microphone unavailable. Make sure the app has the mic permission.',
        );
      });
      await _dropHandsFree();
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
    _setError(null);
    final bool ok = await _voice.startListening(_onSpeech);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _listening = false;
        _errorByChat[_openChatId] = l.t(
          'المايك مش متاح. اتأكد إن التطبيق واخد صلاحية المايك.',
          'Microphone unavailable. Make sure the app has the mic permission.',
        );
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
    await _send(
      'ترجم الرسالة دي لل$target، وحط الترجمة بس من غير شرح:\n\n${text.trim()}',
    );
  }

  /// تلخيص نص طويل، وبيتقسّم لوحده لو أطول من طلب واحد.
  Future<void> _summarize(String text) async {
    if (text.trim().isEmpty) return;
    final String chatId = _openChatId;
    if (chatId.isEmpty || _turns.containsKey(chatId)) return;
    if (mounted) setState(() => _clip = null);
    await _turn((CancelToken token, int epoch, String id) async {
      await _state.addMessage(
        Msg(
          'user',
          l.t('لخص النص الطويل ده في نقاط', 'Summarize this long text in points'),
          at: DateTime.now(),
        ),
        epoch: epoch,
        chatId: id,
      );
      if (!mounted || token.cancelled) return;
      _scrollEnd();
      final String summary = cleanReply(
        await _api.summarize(
          settings: _state.settings,
          text: text,
          system: _state.systemInstructionFor(id),
          cancel: token,
        ),
      );
      if (!mounted || _state.epoch != epoch || token.cancelled) return;
      await _state.addMessage(
        Msg('model', summary, at: DateTime.now()),
        epoch: epoch,
        chatId: id,
      );
      if (!mounted || _state.epoch != epoch) return;
      _scrollEnd();
      if (!_muted) await _voice.speak(summary);
    });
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
      backgroundColor: Ink.paper,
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
                      icon: Icon(Icons.menu, color: Ink.ink70),
                    ),
                    Text(
                      kName,
                      maxLines: 1,
                      style: TextStyle(
                        color: Ink.ink,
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
                        color: Ink.ink70,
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
                          size: 20, color: Ink.ink70),
                    ),
                    IconButton(
                      tooltip: l.t('الإعدادات', 'Settings'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _openSettings,
                      icon: Icon(Icons.tune,
                          size: 20, color: Ink.ink70),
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
                        color: _handsFree ? scheme.primary : Ink.ink70,
                      ),
                    ),
                  ],
                ),
              ),
              if (_state.hidden)
                Container(
                  width: double.infinity,
                  color: Ink.ink.withValues(alpha: 0.06),
                  padding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.lock_outline,
                          size: 15, color: Ink.ink54),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.t('شات خفي — مش بيتحفظ ولا بيدخل الذاكرة', 'Hidden chat - not saved, never touches memory'),
                          style: TextStyle(color: Ink.ink70, fontSize: 12),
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
                    // builder مش children: الرسايل الطويلة مش بتتبني كلها في
                    // كل مرة، واللي بره الشاشة مبيتبنيش خالص.
                    : ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(14, 10, 14, 10),
                        itemCount: _messages.length,
                        itemBuilder: (BuildContext context, int index) {
                          final List<Msg> messages = _messages;
                          if (index >= messages.length) {
                            return SizedBox.shrink();
                          }
                          return KeyedSubtree(
                            key: _keyFor(index),
                            child: Bubble(
                              message: messages[index],
                              highlight: index == _state.focusIndex,
                              onLongPress: () => _messageMenu(index),
                            ),
                          );
                        },
                      ),
              ),
              if (_sending)
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      const TypingDots(),
                      const SizedBox(width: 8),
                      Text(
                        l.t('بيبعت وبيكتب…', 'Sending and writing…'),
                        style: const TextStyle(color: Ink.ink54, fontSize: 12),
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
                      if (_rejection != null)
                        KeyRejectCard(
                          rejection: _rejection!,
                          onOpenModels: _openModels,
                        )
                      else ...<Widget>[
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
                    ],
                  ),
                )
              else if (_state.saveError != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _state.saveError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Ink.ink38, fontSize: 11),
                  ),
                )
              else if (_note != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _note!,
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Ink.ink38, fontSize: 11),
                  ),
                ),
              if (_state.degraded && _error == null)
                Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    l.t(
                      'التخزين على الموبايل مش شغال دلوقتي، فاللي بتكتبه مش هيتحفظ بعد ما تقفل التطبيق.',
                      'Storage on this phone is not working right now, so what you write will not be kept after you close the app.',
                    ),
                    key: const Key('degradedStorage'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Ink.ink38, fontSize: 11),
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
                      color: Ink.ink.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Ink.hairline),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.content_paste,
                            size: 16, color: Ink.ink54),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l.t(
                              'في الكليبورد نص: ${clipText(_clip!.replaceAll('\n', ' '), 40)}',
                              'Clipboard: ${clipText(_clip!.replaceAll('\n', ' '), 40)}',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Ink.ink70,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            final String text = _clip!;
                            _dismissClip();
                            unawaited(
                              _send('اشرح النص ده بالتفصيل:\n\n$text'),
                            );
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
                          size: 15, color: Ink.ink70),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.t('بتعدل رسالتك — اللي بعدها هيتشال', 'Editing your message - what follows will be removed'),
                          style: TextStyle(color: Ink.ink70, fontSize: 12),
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
                        if (_pending!.kind == 'image')
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              _pending!.bytes,
                              key: const Key('pendingImage'),
                              height: 72,
                              width: 72,
                              cacheWidth: 216,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          Container(
                            key: const Key('pendingAttachment'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Ink.ink.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Ink.hairline),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  _pending!.kind == 'video'
                                      ? Icons.videocam_outlined
                                      : Icons.insert_drive_file_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${_pending!.name} · ${humanSize(_pending!.size)}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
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
                              backgroundColor: Ink.ink,
                              child: Icon(Icons.close, size: 14, color: Ink.paper),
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
          color: Ink.ink.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Ink.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.auto_awesome, size: 14, color: Ink.ink70),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Ink.ink, fontSize: 12),
              ),
            ),
            SizedBox(width: 2),
            Icon(Icons.expand_more, size: 16, color: Ink.ink70),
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
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Ink.ink.withValues(alpha: 0.05),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          // فقاعة زجاجية: شفافة، وبتعمل بلور للخلفية اللي وراها، وحد رفيع
          // أسود. رسايلي بتبقى أغمق شوية من ردوده.
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.82,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.topStart,
                    end: AlignmentDirectional.bottomEnd,
                    colors: mine
                        ? <Color>[
                            Ink.ink.withValues(alpha: 0.10),
                            Ink.ink.withValues(alpha: 0.045),
                          ]
                        : <Color>[
                            Ink.paper.withValues(alpha: 0.74),
                            Ink.paper.withValues(alpha: 0.46),
                          ],
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: highlight ? Ink.ink : Ink.hairline,
                    width: highlight ? 2 : 1,
                  ),
                ),
                child: _content(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    const TextStyle style = TextStyle(color: Ink.ink, fontSize: 15, height: 1.5);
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
              // الصورة بتتفك بحجم العرض بس، مش بحجمها الأصلي.
              cacheWidth: 660,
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
            style: const TextStyle(color: Ink.ink60, fontSize: 12),
          ),
        ),
      );
    }
    // الفيديو والملفات بتظهر كشريحة في الشات، مش صورة.
    if (message.attachmentKind == 'video' ||
        message.attachmentKind == 'file') {
      kids.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Container(
            key: const Key('attachmentChip'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: Ink.ink.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Ink.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  message.attachmentKind == 'video'
                      ? Icons.videocam_outlined
                      : Icons.insert_drive_file_outlined,
                  size: 15,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    message.attachmentSize > 0
                        ? '${message.attachmentName} · ${humanSize(message.attachmentSize)}'
                        : message.attachmentName,
                    style: const TextStyle(fontSize: 11),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final List<ReplyPart> parts = message.fromUser
        ? <ReplyPart>[ReplyPart.text(message.text)]
        : replyParts(message.text);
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
            style: const TextStyle(color: Ink.ink54, fontSize: 11),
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
        color: Ink.codeBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Ink.codeBorder),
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
                      style: const TextStyle(color: Ink.codeFg, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(part.lang, key: const Key('codeLang'), style: const TextStyle(color: Ink.codeMuted, fontSize: 11)),
                ),
                TextButton.icon(
                  key: const Key('copyFile'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: Ink.codeFg,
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
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4, color: Ink.codeFg),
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
          color: Ink.ink.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Ink.hairline),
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
                color: Ink.ink,
              ),
            ),
            if (onAttach != null)
              IconButton(
                key: const Key('attachPhoto'),
                tooltip: l.t('صورة من المعرض', 'Photo from gallery'),
                visualDensity: VisualDensity.compact,
                onPressed: busy ? null : onAttach,
                icon: Icon(Icons.add_photo_alternate_outlined,
                    size: 22, color: Ink.ink70),
              ),
            if (onPrompts != null)
              IconButton(
                tooltip: l.t('المكتبة', 'Library'),
                visualDensity: VisualDensity.compact,
                onPressed: onPrompts,
                icon: Icon(Icons.bookmark_border,
                    size: 20, color: Ink.ink70),
              ),
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (String _) => onSend(),
                minLines: 1,
                maxLines: 5,
                style: TextStyle(color: Ink.ink, fontSize: 15),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: l.t('اكتب سؤالك…', 'Type your question…'),
                  hintStyle: TextStyle(color: Ink.ink38),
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
                color: busy ? Ink.ink : Ink.ink,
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
              leading: Icon(Icons.history, color: Ink.ink38),
              title: Text(l.t('مفيش محادثات محفوظة لسه', 'No saved chats yet')),
            ),
          for (final Chat chat in chats)
            ListTile(
              leading: Icon(Icons.chat_bubble_outline),
              title: Text(
                chat.title == kNewChatTitle
                    ? l.t(kNewChatTitle, 'New chat')
                    : chat.title,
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
                    : Ink.ink54,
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
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.state.saveProfile(
        Profile(name: _name.text.trim(), notes: _lines),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l.t(
              'الذاكرة ماتحفظتش على الجهاز. جرّب تاني.',
              'The memory was not saved on the device. Try again.',
            ),
          ),
        ),
      );
      return;
    }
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
    try {
      await widget.state.clearProfile();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l.t(
              'الذاكرة ماتمسحتش من الجهاز. جرّب تاني.',
              'The memory was not cleared on the device. Try again.',
            ),
          ),
        ),
      );
      return;
    }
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
            style: TextStyle(color: Ink.ink54, fontSize: 13),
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
      text: index == null || index >= state.settings.prompts.length
          ? ''
          : state.settings.prompts[index],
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
              leading: Icon(Icons.bookmark_border, color: Ink.ink38),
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
              l.t('المزوّد المجاني طرف تالت بيشوف رسايلك. مفتاحك بيروح لمزوّده بس. لو المفتاح مرفوض أو اسم الموديل غلط، التطبيق بيوقف ويقولك السبب ومبيبعتش رسالتك لحد تاني. التحويل للمزوّدين المجانيين (APIAIFree ثم Pollinations ثم StoneCH) بيحصل بس لو الشبكة أو سيرفر المزوّد وقع. متبعتش حاجة خاصة لو مش مرتاح.', 'The free provider is a third party that sees your messages. Your key goes only to its own provider. If the key is rejected or the model id is wrong, the app stops and tells you why; your message is not sent anywhere else. Falling back to free providers (APIAIFree, then Pollinations, then StoneCH) happens only when the network or the provider server is down. Do not send anything private if that bothers you.'),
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
        color: active ? scheme.primary : Ink.ink38,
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
              color: Ink.ink.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Ink.hairline),
            ),
            child: Text(
              badge,
              style: TextStyle(fontSize: 11, color: Ink.ink70),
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
  KeyRejection? _rejection;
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

  /// المفتاح بيتكتب حرف حرف. بنعيد بناء الشاشة بس لما تنبيه شكل المفتاح
  /// يتغير، مش مع كل حرف.
  String? _keyGuess;

  void _keyChanged() {
    if (!mounted) return;
    final String? guess = vendorForKey(_key.text);
    if (guess == _keyGuess) return;
    _keyGuess = guess;
    setState(() {});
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
    if (widget.api == null) _api.close();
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
                  color: vendor.id == _vendor.id ? Ink.ink : Ink.ink38,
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
        apiKey: normalizeKey(_key.text),
        model: _model.text.trim(),
        kind: _vendor.kind,
        vendor: _vendor.id,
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
      _rejection = null;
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
        _rejection = error.rejection;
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
        _rejection = error.rejection;
        _saving = false;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t(
          'النموذج ماتحفظش. جرّب تاني.',
          'The model was not saved. Try again.',
        );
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
              border: Border.all(color: Ink.hairline),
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
              style: const TextStyle(color: Ink.ink54, fontSize: 12),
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
                Icon(Icons.info_outline, size: 16, color: Ink.ink),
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
                      color: Ink.ink,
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
            if (_rejection != null)
              KeyRejectCard(
                rejection: _rejection!,
                onOpenModels: () => Navigator.of(context).pop(),
                modelsLabel: l.t('ارجع واختار نموذج تاني', 'Back and pick another model'),
              )
            else
              Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
          ],
          if (_tested != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              l.t('رد النموذج: $_tested', 'Model replied: $_tested'),
              style: const TextStyle(color: Ink.ink70, fontSize: 13),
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
            style: const TextStyle(fontSize: 12, color: Ink.ink54),
          ),
          const SizedBox(height: 8),
          Text(
            l.t(
              'تنبيه: مفتاحك بيتبعت لمزوّده بس. لو المفتاح اترفض أو اسم الموديل غلط، التطبيق بيوقف ويقولك السبب. التحويل لمزوّدين مجانيين تانيين (APIAIFree ثم Pollinations ثم StoneCH) بيحصل بس لو الشبكة أو سيرفر المزوّد وقع.',
              'Note: your key goes only to its own provider. If the key is rejected or the model id is wrong, the app stops and tells you why. Falling back to other free providers (APIAIFree, then Pollinations, then StoneCH) happens only when the network or the provider server is down.',
            ),
            key: const Key('fallbackNote'),
            style: const TextStyle(fontSize: 12, color: Ink.ink54),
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
                  'النبرة: ${settings.tone.label} · '
                      'سرعة ${settings.rate.toStringAsFixed(2)}',
                  'Tone: ${settings.tone.en} · '
                      'speed ${settings.rate.toStringAsFixed(2)}',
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
  void dispose() {
    if (widget.auth == null) _auth.close();
    super.dispose();
  }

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

  /// تفاصيل المشكلة، بنفس الشكل اللي في الشات والنماذج.
  KeyRejection? _problem;

  @override
  void dispose() {
    if (widget.auth == null) _auth.close();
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
      _problem = null;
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
        _problem = problemFor(error);
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t(
          'مقدرتش أدخل دلوقتي. جرّب تاني.',
          'Could not sign in right now. Try again.',
        );
        _problem = const KeyRejection(KeyRejectReason.network);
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
                style: const TextStyle(color: Ink.ink, fontSize: 28, fontWeight: FontWeight.bold),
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
                  style: const TextStyle(color: Ink.ink, fontSize: 20),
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
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: KeyRejectCard(
                      rejection: _problem!,
                      onOpenModels: () {},
                      modelsLabel: l.t('تمام', 'OK'),
                    ),
                  )
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, key: const Key('authError'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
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
                  style: const TextStyle(color: Ink.ink54, fontSize: 11, height: 1.5),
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
                  style: const TextStyle(color: Ink.ink, fontSize: 16, height: 1.5),
                ),
                const SizedBox(height: 10),
                Text(
                  l.t(
                    'مش هتتمسح في الحالتين. لو سيبتها، هتفضل على الموبايل ولوحدها، ومش هتظهر في الحساب ده.',
                    'Nothing gets deleted either way. If you leave them, they stay on the phone on their own and will not show in this account.',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Ink.ink54, fontSize: 12, height: 1.5),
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
                    child: Icon(Icons.circle, size: 7, color: Ink.ink38),
                  ),
                  Expanded(
                    child: Text(
                      l.t(point[0], point[1]),
                      style: const TextStyle(color: Ink.ink, fontSize: 14, height: 1.6),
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

  Future<void> _finish() async {
    try {
      await widget.state.finishProfile(name: _name.text, form: _form);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l.t(
              'الاسم ماتحفظش على الجهاز. جرّب تاني.',
              'The name was not saved on the device. Try again.',
            ),
          ),
        ),
      );
    }
  }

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
                style: const TextStyle(color: Ink.ink, fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 28),
              Text(
                l.t('قبل ما نبدأ', 'Before we start'),
                key: const Key('profileTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Ink.ink, fontSize: 20),
              ),
              const SizedBox(height: 8),
              Text(
                l.t('اسمك إيه؟ عشان Jostarika يعرف ينادي عليك.', 'What should Jostarika call you?'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Ink.ink70, fontSize: 13, height: 1.5),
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
                style: const TextStyle(color: Ink.ink70, fontSize: 13),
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
                onPressed: _ready ? _finish : null,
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
                style: const TextStyle(color: Ink.ink54, fontSize: 11, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// كبسولة زجاجية صغيرة بتتحط فوق الصورة.
class _GlassCapsule extends StatelessWidget {
  const _GlassCapsule({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Ink.paper.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Ink.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 14),
                const SizedBox(width: 5),
                Text(label, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// الصورة بحجم كامل: تقدر تزوّم بإيدك، وتقفل بالضغط على الصورة أو السهم.
class FullImageViewer extends StatelessWidget {
  const FullImageViewer({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.paper,
      appBar: AppBar(
        leading: IconButton(
          key: const Key('closeFullImage'),
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(l.t('الصورة', 'Image')),
      ),
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 5,
          child: Center(
            child: Image.memory(bytes, key: const Key('fullImage'), fit: BoxFit.contain),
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

  /// آخر وصف نجح، والتعديل بيتبني عليه.
  String _lastPrompt = '';

  /// تفاصيل أي مشكلة، عشان المستخدم يشوف السبب واللي يعمله.
  KeyRejection? _problem;

  /// الموديل الشغال في الشات. توليد الصور بيمشي على مزوّده ومفتاحه.
  Model? get _active => widget.state.settings.active;

  /// بيعمل صور؟ مفتاح OpenAI/Gemini، أو المجاني من غير مفتاح.
  bool get _can =>
      widget.state.settings.activeCanGenerateImages ||
      widget.state.settings.usingFree;

  bool get _free => widget.state.settings.usingFree;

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
    if (widget.api == null) _api.close();
    _prompt.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _generate({String? extra}) async {
    final Model? account = _active;
    if (!_can) {
      // الرسالة دي هي نفسها اللي ظاهرة فوق؛ مش بنبعت طلب فاشل.
      setState(() => _error = kNoImageGenMessage(_label));
      return;
    }
    if (_busy) return;
    final String base = _lastPrompt.trim().isEmpty
        ? _prompt.text.trim()
        : _lastPrompt.trim();
    final String prompt = extra == null || extra.trim().isEmpty
        ? _prompt.text.trim()
        : '$base، ${extra.trim()}';
    if (prompt.isEmpty) {
      setState(
        () => _error = l.t('اكتب وصف للصورة الأول.', 'Describe the image first.'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _problem = null;
      _info = null;
    });
    try {
      final Uint8List bytes = _free
          ? await _api.generateFreeImage(prompt: prompt, size: _size)
          : await _api.generateImage(
              account: account!,
              prompt: prompt,
              imageModel: _model.text,
              size: _size,
            );
      if (!mounted) return;
      setState(() {
        _image = bytes;
        _lastPrompt = prompt;
        _busy = false;
        _info = l.t(
          'الصورة جاهزة. دوس عليها تشوفها بحجم كامل، أو «تعديل» تكمل عليها.',
          'The image is ready. Tap it to see it full size, or use Edit to build on it.',
        );
      });
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _problem = problemFor(error);
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t('حصلت مشكلة مش متوقعة. جرّب تاني.', 'Something unexpected happened. Try again.');
        _problem = const KeyRejection(KeyRejectReason.unknown);
        _busy = false;
      });
    }
  }

  /// تعديل: بيكتب وصف إضافي، والطلب الجديد بيبني على الوصف القديم.
  Future<void> _edit() async {
    final TextEditingController extra = TextEditingController();
    final String? text = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(l.t('عدّل الصورة', 'Edit the image')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              l.t(
                'الوصف الحالي: ${_lastPrompt.isEmpty ? _prompt.text : _lastPrompt}',
                'Current description: ${_lastPrompt.isEmpty ? _prompt.text : _lastPrompt}',
              ),
              style: const TextStyle(fontSize: 12, color: Ink.ink54, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('editExtra'),
              controller: extra,
              autofocus: true,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: l.t('إيه اللي تغيّر؟', 'What should change?'),
                hintText: l.t('خليها بالليل، ألوان أهدى…', 'Make it night, calmer colors…'),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            key: const Key('editRegenerate'),
            onPressed: () => Navigator.of(context).pop(extra.text),
            child: Text(l.t('عيد التوليد', 'Generate again')),
          ),
        ],
      ),
    );
    extra.dispose();
    if (text == null || text.trim().isEmpty) return;
    await _generate(extra: text);
  }

  /// حفظ فعلي في تخزين التطبيق على الموبايل، مش مشاركة بس.
  Future<void> _saveToPhone() async {
    final Uint8List? bytes = _image;
    if (bytes == null) return;
    try {
      final String path = await saveImageToPhone(
        bytes,
        'jostarika-${DateTime.now().millisecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      setState(() => _info = l.t('اتحفظت في: $path', 'Saved to: $path'));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.t('الصورة اتحفظت على الموبايل.', 'The image is saved on the phone.'))),
      );
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _problem = problemFor(error);
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = l.t('مقدرتش أحفظ الصورة.', 'Could not save the image.');
        _problem = const KeyRejection(KeyRejectReason.unknown);
      });
    }
  }

  void _openFullSize() {
    final Uint8List? bytes = _image;
    if (bytes == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => FullImageViewer(bytes: bytes),
      ),
    );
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
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = l.t(
            'مقدرتش أحفظ الصورة. جرّب تاني.',
            'Could not save the image. Try again.',
          ));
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
              color: Ink.ink.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Ink.hairline),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  _can ? Icons.check_circle_outline : Icons.block,
                  size: 18,
                  color: _can ? scheme.onSurface : scheme.onSurface,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _can
                        ? (_free
                            ? l.t(
                                'بيولّد من غير مفتاح على «المجاني» (Pollinations)',
                                'Generates with no key on Free (Pollinations)',
                              )
                            : l.t(
                                'بيولّد بمفتاح $_label · ${_active?.model ?? ''}',
                                'Generates with the $_label key · ${_active?.model ?? ''}',
                              ))
                        : kNoImageGenMessage(_label),
                    key: const Key('imageCapability'),
                    style: TextStyle(
                      fontSize: 12,
                      color: _can ? Ink.ink70 : scheme.error,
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
            style: const TextStyle(fontSize: 12, color: Ink.ink60),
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
            enabled: _can && !_free,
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
                style: const TextStyle(fontSize: 12, color: Ink.ink54),
              ),
            ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: KeyRejectCard(
                rejection: _problem!,
                onOpenModels: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (BuildContext context) =>
                        AddModelScreen(state: widget.state),
                  ),
                ),
                modelsLabel: l.t('افتح النماذج', 'Open Models'),
              ),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('imageError'), style: const TextStyle(fontSize: 12)),
            ),
          if (_image != null) ...<Widget>[
            const SizedBox(height: 16),
            Stack(
              children: <Widget>[
                GestureDetector(
                  key: const Key('openFullImage'),
                  onTap: _openFullSize,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(
                      _image!,
                      key: const Key('generatedImage'),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                // كبسولتين فوق الصورة: تعديل وحفظ.
                PositionedDirectional(
                  top: 8,
                  start: 8,
                  child: Row(
                    children: <Widget>[
                      _GlassCapsule(
                        key: const Key('editImage'),
                        icon: Icons.tune,
                        label: l.t('تعديل', 'Edit'),
                        onTap: _busy ? null : _edit,
                      ),
                      const SizedBox(width: 6),
                      _GlassCapsule(
                        key: const Key('saveImage'),
                        icon: Icons.save_alt,
                        label: l.t('حفظ', 'Save'),
                        onTap: _busy ? null : _saveToPhone,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('downloadImage'),
              onPressed: _download,
              icon: const Icon(Icons.ios_share),
              label: Text(l.t('شارك', 'Share')),
            ),
            if (_info != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_info!, style: const TextStyle(fontSize: 12, color: Ink.ink60)),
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
    if (_saving) return;
    setState(() => _saving = true);
    final String value = _text.text.trim();
    try {
      if (value == kDefaultInstruction) {
        await widget.state.resetInstruction();
      } else {
        await widget.state.setInstruction(value);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l.t(
              'التعليمات ماتحفظتش على الجهاز. جرّب تاني.',
              'The instructions were not saved on the device. Try again.',
            ),
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l.t('التعليمات اتحفظت.', 'Instructions saved.'))),
    );
    Navigator.of(context).pop();
  }

  Future<void> _reset() async {
    try {
      await widget.state.resetInstruction();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l.t(
              'التعليمات ماترجعتش للافتراضي. جرّب تاني.',
              'The instructions were not reset. Try again.',
            ),
          ),
        ),
      );
      return;
    }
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
            style: TextStyle(color: Ink.ink54, fontSize: 13),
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

/// النبرات والصوت: عشر نبرات، وسماع تجربة لكل واحدة، واختيار صوت الجهاز.
class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key, required this.state, this.voice});

  final AppState state;
  final Voice? voice;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  late final Voice _voice = widget.voice ?? DeviceVoice();

  @override
  void dispose() {
    if (widget.voice == null) unawaited(_voice.dispose());
    super.dispose();
  }

  late String _toneId = widget.state.settings.toneId;
  late double _rate = widget.state.settings.rate;
  late double _pitch = widget.state.settings.pitch;
  late String _name = widget.state.settings.voiceName;
  List<VoiceInfo> _voices = <VoiceInfo>[];
  bool _loading = true;
  String? _playing;

  static const String _sample = 'أهلاً يا يوسف، أنا Jostarika. الصوت ده مناسب؟';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final List<VoiceInfo> list = await _voice.voices();
    if (!mounted) return;
    setState(() {
      _voices = list;
      _loading = false;
    });
  }

  Future<void> _preview(Tone tone) async {
    setState(() => _playing = tone.id);
    await _voice.configure(
      rate: tone.rate,
      pitch: tone.pitch,
      voiceName: _name,
    );
    await _voice.speak(_sample);
    if (!mounted) return;
    setState(() => _playing = null);
  }

  Future<void> _previewCurrent() async {
    setState(() => _playing = 'current');
    await _voice.configure(rate: _rate, pitch: _pitch, voiceName: _name);
    await _voice.speak(_sample);
    if (!mounted) return;
    setState(() => _playing = null);
  }

  void _pickTone(Tone tone) {
    setState(() {
      _toneId = tone.id;
      // النبرة بتحط السرعة والحدّة بتاعتها، وبعد كده تقدر تعدّلهم بإيدك.
      _rate = tone.rate;
      _pitch = tone.pitch;
    });
  }

  Future<void> _save() async {
    await widget.state.setVoice(
      rate: _rate,
      pitch: _pitch,
      voiceName: _name,
      toneId: _toneId,
    );
    await _voice.configure(rate: _rate, pitch: _pitch, voiceName: _name);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l.t('النبرة اتحفظت.', 'The tone is saved.'))),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final List<Tone> male = kTones.where((Tone t) => t.male).toList();
    final List<Tone> female = kTones.where((Tone t) => !t.male).toList();
    return Scaffold(
      appBar: AppBar(title: Text(l.t('الصوت والنبرة', 'Voice and tone'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: <Widget>[
          Text(
            l.t(
              'اختار نبرة، واسمعلها تجربة قبل ما تحفظ. النبرة بتتطبق على كل الكلام.',
              'Pick a tone and hear a sample before you save. It applies to everything the app says.',
            ),
            style: const TextStyle(color: Ink.ink54, fontSize: 12, height: 1.6),
          ),
          const SizedBox(height: 12),

          // لو مفيش صوت عربي على الجهاز، لازم المستخدم يعرف بدل ما يسمع كلام غلط.
          if (!_loading && _voices.isEmpty)
            Container(
              key: const Key('noArabicVoice'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Ink.ink.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Ink.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.record_voice_over_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l.t(
                            'مفيش صوت عربي متسطّب على الجهاز',
                            'No Arabic voice is installed',
                          ),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l.t(
                      'عشان الجمل تتقرا صح، نزّل صوت عربي: إعدادات الجهاز ← النظام ← '
                          'اللغات والإدخال ← تحويل النص لكلام ← تثبيت بيانات الصوت ← عربي. '
                          'وبعدها ارجع هنا تاني.',
                      'For sentences to read correctly, install an Arabic voice: '
                          'device Settings > System > Languages & input > Text-to-speech '
                          'output > Install voice data > Arabic. Then come back here.',
                    ),
                    style: const TextStyle(color: Ink.ink54, fontSize: 12, height: 1.6),
                  ),
                ],
              ),
            ),

          _toneGroup(l.t('نبرات رجالي', 'Male tones'), male),
          const SizedBox(height: 10),
          _toneGroup(l.t('نبرات نسائي', 'Female tones'), female),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const Key('previewTone'),
            onPressed: _playing == null ? _previewCurrent : null,
            icon: Icon(_playing == 'current' ? Icons.graphic_eq : Icons.play_arrow),
            label: Text(l.t('سمّع النبرة المختارة', 'Hear the selected tone')),
          ),
          const Divider(height: 32),
          Text(
            l.t('صوت الجهاز', 'Device voice'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else ...<Widget>[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _name.isEmpty
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
              ),
              title: Text(
                l.t('أفضل صوت عربي على الجهاز', 'Best Arabic voice on this device'),
                style: const TextStyle(fontSize: 13),
              ),
              onTap: () => setState(() => _name = ''),
            ),
            for (final VoiceInfo voice in _voices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _name == voice.name
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                ),
                title: Text(
                  voice.name,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 13),
                ),
                subtitle: Text(
                  voice.locale,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 11, color: Ink.ink38),
                ),
                onTap: () => setState(() => _name = voice.name),
              ),
          ],
          const Divider(height: 32),
          Text(
            l.t('تعديل يدوي', 'Fine tuning'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            l.t('السرعة ${_rate.toStringAsFixed(2)}', 'Speed ${_rate.toStringAsFixed(2)}'),
            style: const TextStyle(fontSize: 12),
          ),
          Slider(
            value: _rate,
            min: 0.25,
            max: 0.9,
            divisions: 26,
            label: _rate.toStringAsFixed(2),
            onChanged: (double value) => setState(() => _rate = value),
          ),
          Text(
            l.t('الحدّة ${_pitch.toStringAsFixed(2)}', 'Pitch ${_pitch.toStringAsFixed(2)}'),
            style: const TextStyle(fontSize: 12),
          ),
          Slider(
            value: _pitch,
            min: 0.6,
            max: 1.4,
            divisions: 16,
            label: _pitch.toStringAsFixed(2),
            onChanged: (double value) => setState(() => _pitch = value),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('saveVoice'),
            onPressed: _save,
            child: Text(l.t('احفظ', 'Save')),
          ),
        ],
      ),
    );
  }

  Widget _toneGroup(String title, List<Tone> tones) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        for (final Tone tone in tones)
          Container(
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              color: _toneId == tone.id
                  ? Ink.ink.withValues(alpha: 0.05)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _toneId == tone.id ? Ink.ink : Ink.hairline,
              ),
            ),
            child: ListTile(
              key: Key('tone_${tone.id}'),
              dense: true,
              onTap: () => _pickTone(tone),
              leading: Icon(
                _toneId == tone.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
              ),
              title: Text(tone.label, style: const TextStyle(fontSize: 13)),
              subtitle: Text(
                l.t(
                  'سرعة ${tone.rate.toStringAsFixed(2)} · حدّة ${tone.pitch.toStringAsFixed(2)}',
                  'Speed ${tone.rate.toStringAsFixed(2)} · Pitch ${tone.pitch.toStringAsFixed(2)}',
                ),
                style: const TextStyle(fontSize: 11, color: Ink.ink38),
              ),
              trailing: IconButton(
                key: Key('preview_${tone.id}'),
                tooltip: l.t('جرّب', 'Hear it'),
                onPressed: _playing == null ? () => _preview(tone) : null,
                icon: Icon(
                  _playing == tone.id ? Icons.graphic_eq : Icons.play_arrow,
                  size: 20,
                ),
              ),
            ),
          ),
      ],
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
                      style: TextStyle(color: Ink.ink38),
                    ),
                  )
                : _hits.isEmpty
                    ? Center(
                        child: Text(
                          l.t('مفيش نتايج', 'No results'),
                          style: TextStyle(color: Ink.ink38),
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

// ---------------------------------------------------------------------------
// رفض المفتاح أو الموديل: سبب واضح، تفاصيل، وطريق للتصليح
// ---------------------------------------------------------------------------

/// سبب رفض المفتاح أو الموديل. كل سبب ليه جملة قصيرة في وش الشاشة، وشرح
/// كامل جوه «معرفة التفاصيل».
enum KeyRejectReason {
  invalidKey,
  noAccess,
  noCredit,
  modelUnavailable,
  quota,
  wrongUrl,
  blockedRegion,
  verificationNeeded,
  network,
  server,
  unknown,
}

/// رفض واحد: السبب، ورسالة المزوّد نفسه بعد ما اتشالت منها أي مفاتيح.
/// الواجهة بتبني منها البلوك اللي بيقف في الشات وفي شاشة إضافة النموذج،
/// فالشرح واحد في المكانين.
class KeyRejection {
  const KeyRejection(
    this.reason, {
    this.status,
    this.providerMessage = '',
  });

  final KeyRejectReason reason;
  final int? status;

  /// رسالة المزوّد زي ما جت، بعد [redactSecrets]، ومحدودة الطول.
  final String providerMessage;

  /// جملة واحدة قصيرة: إيه اللي حصل.
  String get short {
    switch (reason) {
      case KeyRejectReason.invalidKey:
        return l.t(
          'المفتاح اترفض: المزوّد مش عارفه أو إنه اتقفل.',
          'The key was rejected: the provider does not know it, or it was revoked.',
        );
      case KeyRejectReason.noAccess:
        return l.t(
          'المفتاح اترفض: مش مسموح له يستخدم الحاجة دي.',
          'The key was rejected: it is not allowed to use this.',
        );
      case KeyRejectReason.noCredit:
        return l.t(
          'المفتاح اترفض: الحساب اللي وراه مفيش فيه رصيد.',
          'The key was rejected: the account behind it has no credit.',
        );
      case KeyRejectReason.modelUnavailable:
        return l.t(
          'الموديل ده مش متاح: الاسم اللي في خانة الموديل مش عند المزوّد.',
          'That model is not available: the id in the model field is not known to the provider.',
        );
      case KeyRejectReason.quota:
        return l.t(
          'الحصة خلصت دلوقتي: المزوّد رافض الطلبات مؤقتاً.',
          'The allowance is used up right now: the provider is refusing requests for now.',
        );
      case KeyRejectReason.wrongUrl:
        return l.t(
          'الرابط مش مظبوط: مش رابط API سليم، فالمفتاح مش هينفع.',
          'The URL is wrong: it is not a valid API URL, so the key cannot work.',
        );
      case KeyRejectReason.blockedRegion:
        return l.t(
          'المفتاح اترفض: المزوّد مش بيسمح بالبلد اللي إنت فيه.',
          'The key was rejected: the provider does not allow your country.',
        );
      case KeyRejectReason.verificationNeeded:
        return l.t(
          'المفتاح اترفض: الحساب محتاج توثيق قبل ما يشتغل.',
          'The key was rejected: the account needs verification before it works.',
        );
      case KeyRejectReason.network:
        return l.t(
          'مفيش اتصال بالإنترنت، أو الشبكة قطعت قبل ما الطلب يوصل.',
          'No internet connection, or the network dropped before the request went out.',
        );
      case KeyRejectReason.server:
        return l.t(
          'سيرفر المزوّد واقع أو بيرجع أخطاء دلوقتي. المشكلة عنده مش عندك.',
          'The provider server is down or failing right now. The problem is on their side.',
        );
      case KeyRejectReason.unknown:
        return l.t(
          'المزوّد رفض الطلب لسبب مش واضح من الرسالة.',
          'The provider refused the request for a reason the message does not make clear.',
        );
    }
  }

  /// اسم السبب بالظبط، زي ما بيتعرض جوه التفاصيل.
  String get reasonLabel {
    switch (reason) {
      case KeyRejectReason.invalidKey:
        return l.t('مفتاح غلط أو منتهي', 'Invalid key');
      case KeyRejectReason.noAccess:
        return l.t('مفيش صلاحية', 'No access');
      case KeyRejectReason.noCredit:
        return l.t('مفيش رصيد', 'No credit');
      case KeyRejectReason.modelUnavailable:
        return l.t('الموديل مش متاح', 'Model not available');
      case KeyRejectReason.quota:
        return l.t('حصة الاستخدام', 'Quota');
      case KeyRejectReason.wrongUrl:
        return l.t('رابط غلط', 'Wrong URL');
      case KeyRejectReason.blockedRegion:
        return l.t('البلد مش مدعوم', 'Blocked region');
      case KeyRejectReason.verificationNeeded:
        return l.t('محتاج توثيق', 'Verification needed');
      case KeyRejectReason.network:
        return l.t('الشبكة', 'Network');
      case KeyRejectReason.server:
        return l.t('سيرفر المزوّد', 'Provider server');
      case KeyRejectReason.unknown:
        return l.t('سبب غير واضح', 'Unclear reason');
    }
  }

  /// معنى السبب بكلام عادي: ليه حصل، وإيه اللي مش هيحصل.
  String get meaning {
    switch (reason) {
      case KeyRejectReason.invalidKey:
        return l.t(
          'المفتاح اتكتب غلط، أو اتلغى من لوحة المزوّد، أو اتقفل. الطلب مبيتمش، ورسالتك مش بتوصل للموديل.',
          'The key was typed wrong, was revoked from the provider console, or was disabled. The request does not go through, and your message never reaches the model.',
        );
      case KeyRejectReason.noAccess:
        return l.t(
          'المفتاح صح، بس الحساب مش مسموح له بالموديل ده أو بالخدمة دي. ساعات بيبقى الموديل محتاج تفعيل من لوحة المزوّد.',
          'The key is valid, but this account is not allowed to use this model or this service. Sometimes the model has to be enabled in the provider console.',
        );
      case KeyRejectReason.noCredit:
        return l.t(
          'رصيد الحساب خلص أو البطاقة مرفوضة. الاستنى مش هيحل المشكلة، لأن الطلب هيفضل مرفوض لحد ما يبقى في رصيد.',
          'The account balance is used up or the card was declined. Waiting will not fix it: requests stay refused until there is credit.',
        );
      case KeyRejectReason.modelUnavailable:
        return l.t(
          'اسم الموديل اللي في خانة «اسم الموديل» مش موجود عند المزوّد ده. ممكن يكون مكتوب غلط، أو اتشال، أو محتاج اسم تاني.',
          'The id in the model field does not exist at this provider. It may be misspelled, retired, or named differently.',
        );
      case KeyRejectReason.quota:
        return l.t(
          'المزوّد حاطط حد لعدد الطلبات. الحصة اليومية بترجع لوحدها، والحد السريع بيتحل بالاستنى شوية.',
          'The provider caps how many requests you can make. A daily allowance comes back on its own; a short burst limit clears after a short wait.',
        );
      case KeyRejectReason.wrongUrl:
        return l.t(
          'الرابط لازم يبقى رابط الـAPI الكامل وبيبدأ بـhttps:// . التطبيق بيمنع إرسال المفتاح على أي رابط مش سليم.',
          'The URL has to be the full API URL and start with https://. The app never sends the key to a URL that is not valid.',
        );
      case KeyRejectReason.blockedRegion:
        return l.t(
          'المزوّد مش بيقبل طلبات من البلد اللي إنت فيه. المفتاح نفسه سليم، بس الخدمة مش متاحة هنا.',
          'The provider does not accept requests from your country. The key itself is fine; the service is just not available here.',
        );
      case KeyRejectReason.verificationNeeded:
        return l.t(
          'المزوّد عايز يتأكد من صاحب الحساب (تليفون أو هوية أو بطاقة) قبل ما يسمح بالطلبات.',
          'The provider wants to confirm the account owner (phone, ID or card) before allowing requests.',
        );
      case KeyRejectReason.network:
        return l.t(
          'الطلب مخرجش من الموبايل أصلاً: إما مفيش نت، أو الشبكة قطعت في نص الطلب، أو المزوّد ماردش في الوقت المسموح. رسالتك لسه في المحادثة ومحفوظة، ومفيش حاجة اتبعتت ناقصة.',
          'The request never left the phone: either there is no connection, the network dropped mid-request, or the provider did not answer in time. Your message is still in the chat and nothing was sent half-way.',
        );
      case KeyRejectReason.server:
        return l.t(
          'المزوّد نفسه بيرجع خطأ سيرفر (500 أو 502 أو 503). ده مش بسبب مفتاحك ولا رسالتك، وبيتحل عادة في دقايق.',
          'The provider itself is returning a server error (500, 502 or 503). This is not your key or your message, and it usually clears in minutes.',
        );
      case KeyRejectReason.unknown:
        return l.t(
          'المزوّد رفض الطلب، ورسالته مش بتقول السبب بشكل واضح. التفاصيل تحت فيها كلام المزوّد زي ما جه.',
          'The provider refused the request and its message does not say why clearly. The details below show what the provider sent.',
        );
    }
  }

  /// الخطوات اللي المستخدم يعملها. أول خطوة دايماً هي الأقرب.
  List<String> get steps {
    switch (reason) {
      case KeyRejectReason.invalidKey:
        return <String>[
          l.t(
            'افتح «النماذج»، وحدّث المفتاح أو الصقه من جديد من غير مسافات.',
            'Open Models, then update the key or paste it again with no spaces.',
          ),
          l.t(
            'لو المفتاح اتقفل، اعمل مفتاح جديد من لوحة المزوّد.',
            'If the key was revoked, make a new one in the provider console.',
          ),
          l.t(
            'أو اختار موديل تاني، أو جرّب مفتاح Gemini المجاني.',
            'Or pick another model, or use a free Gemini key.',
          ),
        ];
      case KeyRejectReason.noAccess:
        return <String>[
          l.t(
            'راجع لوحة المزوّد: الموديل ده متاح لحسابك ولا محتاج تفعيل؟',
            'Check the provider console: is this model available to your account, or does it need enabling?',
          ),
          l.t(
            'اختار موديل تاني من «النماذج» (الموديلات المجانية بتشتغل من غير تفعيل).',
            'Pick another model in Models (free models work with no enabling).',
          ),
          l.t(
            'أو بدّل المزوّد لو الحساب ده مش بيسمح بالخدمة.',
            'Or switch provider if this account is not allowed the service.',
          ),
        ];
      case KeyRejectReason.noCredit:
        return <String>[
          l.t(
            'زوّد رصيد في حساب المزوّد، وبعدين جرّب تاني.',
            'Add credit in the provider account, then try again.',
          ),
          l.t(
            'أو اختار موديل مجاني من «النماذج» لحد ما تشحن.',
            'Or pick a free model in Models until you top up.',
          ),
          l.t(
            'أو بدّل لمزوّد عنده حصة مجانية (Gemini).',
            'Or switch to a provider with a free tier (Gemini).',
          ),
        ];
      case KeyRejectReason.modelUnavailable:
        return <String>[
          l.t(
            'افتح «النماذج» واختار اسم الموديل من المقترحات، أو اكتبه زي ما هو في لوحة المزوّد.',
            'Open Models and pick the model id from the suggestions, or type it exactly as the provider lists it.',
          ),
          l.t(
            'لو المزوّد شال الموديل، اختار موديل تاني.',
            'If the provider retired it, pick another model.',
          ),
          l.t(
            'اتأكد إن المزوّد اللي مختار هو صاحب المفتاح ده.',
            'Make sure the chosen provider is the one that issued this key.',
          ),
        ];
      case KeyRejectReason.quota:
        return <String>[
          l.t(
            'استنى شوية وجرّب تاني، أو استنى لبكرة لو الحصة يومية.',
            'Wait a bit and try again, or wait until tomorrow if the allowance is daily.',
          ),
          l.t(
            'اختار موديل تاني من «النماذج» دلوقتي.',
            'Pick another model in Models right now.',
          ),
          l.t(
            'أو بدّل لمزوّد تاني بحد أعلى.',
            'Or switch to another provider with a higher limit.',
          ),
        ];
      case KeyRejectReason.wrongUrl:
        return <String>[
          l.t(
            'افتح «النماذج» واكتب الرابط كامل، زي https://api.openai.com/v1/chat/completions',
            'Open Models and type the full URL, like https://api.openai.com/v1/chat/completions',
          ),
          l.t(
            'الرابط لازم يبدأ بـhttps:// ومينفعش يبقى فيه اسم مستخدم أو كلمة سر.',
            'The URL must start with https:// and must not contain a username or password.',
          ),
          l.t(
            'لو مش متأكد من الرابط، اختار المزوّد من القايمة وهو بيملاه لوحده.',
            'If you are not sure of the URL, pick the provider from the list and it fills itself.',
          ),
        ];
      case KeyRejectReason.blockedRegion:
        return <String>[
          l.t(
            'استخدم مزوّد تاني متاح في بلدك (المزوّدين المجانيين بيشتغلوا هنا).',
            'Use another provider that is available in your country (the free providers work here).',
          ),
          l.t(
            'أو شغّل الطلبات من خلال اتصال بلد تاني لو عندك واحد.',
            'Or route requests through another country if you have one.',
          ),
          l.t(
            'أو جرّب مفتاح Gemini المجاني.',
            'Or use a free Gemini key.',
          ),
        ];
      case KeyRejectReason.network:
        return <String>[
          l.t(
            'اتأكد إن النت شغال، وبعدين ابعت الرسالة تاني (هي لسه في الشات).',
            'Check that the internet works, then send the message again (it is still in the chat).',
          ),
          l.t(
            'لو النت واصل، جرّب تقفل الواي فاي وتستخدم بيانات الموبايل، أو العكس.',
            'If the connection is fine, try switching between Wi-Fi and mobile data.',
          ),
          l.t(
            'لو كل حاجة واقعة، المزوّدين المجانيين بيشتغلوا من غير مفتاح: اختار «المجاني» من قايمة النماذج.',
            'If everything is down, the free providers work without a key: pick Free from the models list.',
          ),
        ];
      case KeyRejectReason.server:
        return <String>[
          l.t(
            'استنى دقيقة وجرّب تاني: التطبيق بيعيد المحاولة لوحده مرتين قبل ما يقولك.',
            'Wait a minute and try again: the app retries twice on its own before telling you.',
          ),
          l.t(
            'لو السيرفر فضل واقع، بدّل لمزوّد تاني من «النماذج».',
            'If the server stays down, switch to another provider in Models.',
          ),
          l.t(
            'أو اختار «المجاني» لحد ما يرجع.',
            'Or pick Free until it comes back.',
          ),
        ];
      case KeyRejectReason.unknown:
        return <String>[
          l.t(
            'اقرا رسالة المزوّد تحت، غالباً فيها السبب.',
            'Read the provider message below; it usually has the reason.',
          ),
          l.t(
            'جرّب موديل تاني من «النماذج» بنفس المفتاح.',
            'Try another model in Models with the same key.',
          ),
          l.t(
            'لو كل الموديلات بتعمل نفس الحاجة، جرّب مفتاح جديد أو «المجاني».',
            'If every model does the same, try a new key or Free.',
          ),
        ];
      case KeyRejectReason.verificationNeeded:
        return <String>[
          l.t(
            'افتح لوحة المزوّد وكمّل التوثيق (تليفون، هوية، أو بطاقة).',
            'Open the provider console and finish verification (phone, ID, or card).',
          ),
          l.t(
            'بعد ما يتم التوثيق، جرّب نفس المفتاح تاني.',
            'Once verified, try the same key again.',
          ),
          l.t(
            'أو استخدم موديل مجاني من غير توثيق لحد ما تخلص.',
            'Or use a free model with no verification until you are done.',
          ),
        ];
    }
  }

  /// هل مفتاح Gemini المجاني ممكن يحل المشكلة دي؟
  bool get freeKeyHelps =>
      reason == KeyRejectReason.noCredit ||
      reason == KeyRejectReason.noAccess ||
      reason == KeyRejectReason.blockedRegion ||
      reason == KeyRejectReason.invalidKey;

  IconData get icon {
    switch (reason) {
      case KeyRejectReason.quota:
        return Icons.hourglass_bottom;
      case KeyRejectReason.noCredit:
        return Icons.account_balance_wallet_outlined;
      case KeyRejectReason.modelUnavailable:
        return Icons.search_off;
      case KeyRejectReason.wrongUrl:
        return Icons.link_off;
      case KeyRejectReason.blockedRegion:
        return Icons.public_off;
      case KeyRejectReason.verificationNeeded:
        return Icons.verified_user_outlined;
      case KeyRejectReason.noAccess:
        return Icons.lock_outline;
      case KeyRejectReason.invalidKey:
        return Icons.key_off;
      case KeyRejectReason.network:
        return Icons.wifi_off;
      case KeyRejectReason.server:
        return Icons.cloud_off;
      case KeyRejectReason.unknown:
        return Icons.help_outline;
    }
  }
}

/// صفحة مفتاح Gemini المجاني، بتتنسخ للمستخدم بدل ما يفتحها بنفسه.
const String kFreeKeyUrl = 'https://aistudio.google.com/apikey';

/// بيصنّف رد المزوّد: السبب، وهل هو رفض مفتاح/موديل ولا حاجة تانية.
/// بيرجّع null لو المشكلة مش في المفتاح ولا في اسم الموديل (شبكة، سيرفر،
/// محتوى مرفوض...)، وساعتها الشات بيعرض الخطأ العادي.
KeyRejection? keyRejectionFor({
  int? status,
  String body = '',
  String? urlProblem,
}) {
  if (urlProblem != null && urlProblem.trim().isNotEmpty) {
    return const KeyRejection(KeyRejectReason.wrongUrl);
  }
  final ProviderError? failure = parseProviderError(body);
  final String rawMessage = failure?.message ?? '';
  final String text =
      '${body.toLowerCase()} ${rawMessage.toLowerCase()} '
      '${failure?.code ?? ''} ${failure?.type ?? ''}'.toLowerCase();
  bool has(List<String> words) => words.any((String w) => text.contains(w));

  final String providerMessage = clipText(
    redactSecrets(rawMessage.replaceAll(RegExp(r'\s+'), ' ').trim()),
    400,
  );

  KeyRejection make(KeyRejectReason reason) => KeyRejection(
        reason,
        status: status,
        providerMessage: providerMessage,
      );

  const List<String> regionWords = <String>[
    'location is not supported',
    'country, region, or territory',
    'country not supported',
    'unsupported country',
    'not available in your country',
    'not available in your region',
    'region is not supported',
    'user_location',
  ];
  const List<String> verifyWords = <String>[
    'verif',
    'identity',
    'phone number',
    'billing account',
    'activate your account',
    'account is not active',
  ];
  const List<String> creditWords = <String>[
    'insufficient_quota',
    'insufficient quota',
    'insufficient credit',
    'credit balance',
    'exceeded your current quota',
    'billing',
    'payment required',
    'payment_required',
    'no credit',
    'out of credit',
    'add credit',
  ];
  const List<String> modelWords = <String>[
    'model_not_found',
    'model not found',
    'does not exist',
    'no such model',
    'unknown model',
    'invalid model',
    'unsupported model',
    'model is not supported',
    'not a valid model',
  ];
  const List<String> keyWords = <String>[
    'invalid api key',
    'incorrect api key',
    'invalid_api_key',
    'api key not valid',
    'api_key_invalid',
    'invalid key',
    'wrong api key',
    'missing api key',
    'authentication',
    'unauthorized',
  ];

  if (status == 401 || (status != 429 && has(keyWords))) {
    return make(KeyRejectReason.invalidKey);
  }
  if (status == 402) return make(KeyRejectReason.noCredit);
  if (has(regionWords)) return make(KeyRejectReason.blockedRegion);
  if (status == 403) {
    if (has(verifyWords)) return make(KeyRejectReason.verificationNeeded);
    return make(KeyRejectReason.noAccess);
  }
  if (status == 404 || has(modelWords)) {
    return make(KeyRejectReason.modelUnavailable);
  }
  if (has(verifyWords) && (status == 400 || status == 403)) {
    return make(KeyRejectReason.verificationNeeded);
  }
  if (status == 429 || status == 402 || has(creditWords)) {
    if (has(creditWords)) return make(KeyRejectReason.noCredit);
    return make(KeyRejectReason.quota);
  }
  if (status == 400) {
    if (has(<String>['quota', 'rate limit', 'too many requests'])) {
      return make(KeyRejectReason.quota);
    }
  }
  return null;
}

/// أي مشكلة، مشاكل المفتاح بس: الشبكة والسيرفر وأي سبب تاني. الشات بيستخدمها
/// عشان كل خطأ يطلع بنفس الشكل: جملة قصيرة + «التفاصيل» + اللي يتعمل.
KeyRejection problemFor(AppError error) {
  final KeyRejection? existing = error.rejection;
  if (existing != null) return existing;
  final int? code = error.status;
  if (code == null) return const KeyRejection(KeyRejectReason.network);
  if (code >= 500) {
    return KeyRejection(KeyRejectReason.server, status: code);
  }
  return KeyRejection(KeyRejectReason.unknown, status: code);
}

/// البلوك اللي بيقف في الشات وفي شاشة إضافة النموذج. واحد في المكانين:
/// جملة قصيرة، «معرفة التفاصيل»، وجوّاها السبب والشرح والخطوات ورسالة
/// المزوّد، وزرار يودّي على النماذج.
class KeyRejectCard extends StatefulWidget {
  const KeyRejectCard({
    super.key,
    required this.rejection,
    required this.onOpenModels,
    this.modelsLabel,
  });

  final KeyRejection rejection;
  final VoidCallback onOpenModels;
  final String? modelsLabel;

  @override
  State<KeyRejectCard> createState() => _KeyRejectCardState();
}

class _KeyRejectCardState extends State<KeyRejectCard> {
  void _openDetails() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => ProblemScreen(
          rejection: widget.rejection,
          onOpenModels: widget.onOpenModels,
          modelsLabel: widget.modelsLabel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final KeyRejection rejection = widget.rejection;
    return Container(
      key: const Key('keyRejectBlock'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      decoration: BoxDecoration(
        color: Ink.ink.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Ink.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(rejection.icon, size: 18, color: scheme.onSurface),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rejection.short,
                  key: const Key('keyRejectShort'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('keyRejectDetails'),
              onPressed: _openDetails,
              icon: const Icon(Icons.info_outline, size: 16),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              label: Text(
                l.t('التفاصيل', 'Details'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// صفحة التفاصيل: إيه المشكلة بالظبط، وليه حصلت، وإيه اللي تعمله.
/// نفس الصفحة لكل مشكلة، سواء كانت مفتاح أو رصيد أو موديل أو شبكة.
class ProblemScreen extends StatelessWidget {
  const ProblemScreen({
    super.key,
    required this.rejection,
    this.onOpenModels,
    this.modelsLabel,
  });

  final KeyRejection rejection;
  final VoidCallback? onOpenModels;
  final String? modelsLabel;

  Future<void> _copyKeyLink(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: kFreeKeyUrl));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          l.t('الرابط اتنسخ: $kFreeKeyUrl', 'Link copied: $kFreeKeyUrl'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(l.t('تفاصيل المشكلة', 'What went wrong'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(rejection.icon, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rejection.short,
                  style: const TextStyle(fontSize: 14, height: 1.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Ink.ink.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Ink.hairline),
            ),
            child: Text(
              l.t('السبب: ${rejection.reasonLabel}', 'Reason: ${rejection.reasonLabel}'),
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            rejection.meaning,
            style: const TextStyle(fontSize: 13, height: 1.7, color: Ink.ink70),
          ),
          const SizedBox(height: 18),
          Text(
            l.t('تعمل إيه', 'What to do'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          for (int i = 0; i < rejection.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${i + 1}.',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      rejection.steps[i],
                      style: const TextStyle(fontSize: 13, height: 1.6, color: Ink.ink70),
                    ),
                  ),
                ],
              ),
            ),
          if (rejection.providerMessage.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            Text(
              l.t('رسالة المزوّد', 'Provider message'),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Ink.ink.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Ink.hairlineSoft),
              ),
              child: SelectableText(
                rejection.providerMessage,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 11.5, height: 1.5, color: Ink.ink60),
              ),
            ),
          ],
          const SizedBox(height: 20),
          if (rejection.freeKeyHelps)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton.icon(
                onPressed: () => _copyKeyLink(context),
                icon: const Icon(Icons.key, size: 16),
                label: Text(
                  l.t('انسخ رابط مفتاح Gemini المجاني', 'Copy the free Gemini key link'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          if (onOpenModels != null &&
              rejection.reason != KeyRejectReason.network &&
              rejection.reason != KeyRejectReason.server)
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                onOpenModels!();
              },
              icon: const Icon(Icons.tune, size: 16),
              label: Text(
                modelsLabel ?? l.t('افتح النماذج وصلّح', 'Open Models and fix it'),
                style: const TextStyle(fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
