# بنك أسئلة المناقشة العملية وإجاباتها — FIKRAH Practical Q&A Cheatsheet

> **قاعدة الـ PDF:** *"All practical questions will be limited to the topics listed above. You will not be asked about anything outside this scope."*  
> الملف ده بيربط **كل سؤال عملي متوقع** بمكانه الدقيق في كودنا وإجابته الجاهزة.

---

## 1. Navigation & `go_router` (الجزء 1)

- **س: فين تعريف الـ Routes و `go_router`؟**
  - **ج:** في `lib/app/product_router.dart` داخل `productRouterProvider` (`Provider<GoRouter>`). عندنا 9+ مسارات منهم 5 تابات داخل `StatefulShellRoute` (`/add`, `/notes`, `/links`, `/ask`, `/me`) ومسارات إضافية (`/sign-in`, `/settings`, `/settings/projects`, `/conversations`, `/note/:id`).
- **س: إزاي بتمنع المستخدم يفتح الهوم قبل تسجيل الدخول (Route Guard)؟**
  - **ج:** باستخدام `redirect` في `lib/app/product_router.dart` (السطور 23–30) مع `refreshListenable: runtime.session.stageListenable`: لو `stage != SessionStage.authenticated` بنرجع `'/sign-in'` تلقائيًا.
- **س: إزاي بتمرر بيانات من شاشة لشاشة؟**
  - **ج:** بنمرر `id` النوت عبر path parameter في `/note/:id` (`context.push('/note/$id')` من `notes_screen.dart`) وبنستقبله في `product_router.dart` عبر `state.pathParameters['id']!` ونبعته لـ `ProductNoteScreen(id: ...)`.
- **س: إيه الفرق بين `context.go()` و `context.push()`؟**
  - **ج:** `go` بيبدل المسار/التاب في الـ stack (زي فتح `/add` من التابات عشان الـ shell يخفي الـ Bottom Nav)، أما `push` بيحط شاشة جديدة فوق الحالية عشان نقدر نرجع بـ `pop()` (زي `/note/:id` أو `/settings`).

---

## 2. Layouts & Responsive UI (الجزء 5 & الجزء 6)

- **س: فين استخدمت `Row`, `Column`, `Stack`, `ListView.builder`, `GridView`؟**
  - **`Row` & `Column`:** في كل الشاشات (`notes_screen.dart`, `composer_screen.dart`, `account_screen.dart`).
  - **`Stack`:** في `_MeHeader` (`redesign_me_screen.dart`) و `AppShell` (`shell.dart`) و `ProductNoteGraph` (`note_graph.dart`).
  - **`ListView.builder` / `SliverList.builder`:** `ListView.builder` في `lib/features/workspace/project_controls.dart` (قائمة المشاريع) و `SliverList.builder` في `notes_screen.dart` (قائمة النوتس) و `conversation_screen.dart` (سجل المحادثات).
  - **`GridView.builder`:** في `_MeStatsGrid` (`lib/features/account/redesign_me_screen.dart`) لعرض إحصائيات النوتس والروابط.
- **س: إزاي بتضمن مفيش Overflow على شاشات صغيرة أو خط كبير؟**
  - **ج:** بنستخدم `Expanded` / `Flexible` داخل `Row`، و `LayoutBuilder` + `Wrap` في شريط أدوات `composer_screen.dart`، وحساب ارتفاع الـ `GridView` ديناميكيًا باستخدام `MediaQuery.textScalerOf(context)` في `_MeStatsGrid`، ومغطيين ده بـ Widget Tests على مقاس `360x640` و `2.0x` text scale.

---

## 3. State Management — `flutter_riverpod` (الجزء 4)

- **س: إيه أنواع الـ Providers اللي استخدمتوها وامتى بتختار كل نوع؟**
  - **`Provider`:** للـ dependencies الثابتة (`productApiClientProvider`, `productAuthProvider`, `productKnowledgeProvider`, `productRouterProvider`).
  - **`NotifierProvider`:** لحالة قابلة للتغيير بمنطق منظم (`notesTagFilterProvider` و `notesPageLimitProvider` في `lib/app/product_state_providers.dart`).
  - **`FutureProvider`:** لعملية Async بتشتغل مرة واحدة (`productStartupMaintenanceProvider` في `product_runtime.dart`).
  - **`StreamProvider`:** لتدفق بيانات مستمر (`appThemeProvider`, `appLanguageProvider`, `lastSearchQueryProvider`).
- **س: إيه الفرق بين `ref.watch` و `ref.read`؟**
  - **ج:** `ref.watch` داخل `build()` للاشتراك وإعادة البناء لما الحالة تتغير؛ `ref.read` داخل `onPressed` أو الـ callbacks لتنفيذ action بدون إعادة بناء الويدجت.
- **س: امتى لسه بتستخدم `StatelessWidget` أو `StatefulWidget` بدل `ConsumerWidget`؟**
  - **ج:** `StatelessWidget` للويدجتس العرضية البحتة اللي بتاخد بياناتها من الـ constructor (`RdButton`, `RdCard`, `_MeStatsGrid`)، و `StatefulWidget` لما أحتاج حالة محلية خاصة بالويدجت بس أو Controller محتاج `dispose()` (زي `_ProjectNameSheet` و `RedesignAuthField`).

---

## 4. Forms & Validation (الجزء 2 & الجزء 5)

- **س: فين استخدمت `Form`, `TextFormField`, `GlobalKey<FormState>`؟**
  - **ج:**
    1. في شاشة تسجيل الدخول وإنشاء الحساب والاستعادة: `lib/features/account/account_screen.dart` (`_formKey = GlobalKey<FormState>()` داخل `_AuthFormStep` مع `RedesignAuthField` ← `SmartInput` ← `TextFormField` و `validator:`).
    2. في شيت إنشاء/تعديل اسم المشروع: `_ProjectNameSheet` في `lib/features/workspace/project_controls.dart` (`_formKey = GlobalKey<FormState>()` + `Form` + `SmartInput` مع `validator:`).
- **س: إيه اللي بيحصل لما المستخدم يضغط Submit والبيانات غلط؟**
  - **ج:** بننادي `_formKey.currentState!.validate()` — لو رجّعت `false` بيتوقف الإرسال ومش بيتبعت أي Request للسيرفر، وبتظهر رسالة الخطأ الواضحة للمستخدم.

---

## 5. Networking — `dio`, `DioException`, `fromJson`, Pagination & Retry (الجزء 3 & الجزء 5)

- **س: فين كود `dio`؟ وليه مش بتنادوه جوا الويدجت مباشرة؟**
  - **ج:** في `lib/data/product/api/api_client.dart` (`DioApiTransport` و `ApiClient`)، موفّر عبر `productApiClientProvider` في Riverpod ومحقون داخل `ApiAuthRepository` و `ApiKnowledgeRepository`. الـ UI عمره ما بيكلم `Dio` مباشرة عشان نفصل الـ Business Logic ونسهّل الاختبار.
- **س: إزاي بتتعاملوا مع `DioException` وتفرّقوا بين قطع الإنترنت وخطأ السيرفر؟**
  - **ج:** في `ApiClient.fromDioException(DioException error)` (`lib/data/product/api/api_client.dart`):
    - `DioExceptionType.connectionError` ← رسالة انقطاع اتصال (`FailureCause.connection`).
    - `connectionTimeout / sendTimeout / receiveTimeout / transformTimeout` ← انتهاء المهلة (`FailureCause.timeout`).
    - `badCertificate` ← خطأ أمان (`FailureCause.secureConnection`).
    - `badResponse` ← خطأ سيرفر حسب الـ HTTP status (`401`, `422`, `429`, `500+`).
- **س: فين الـ `fromJson` Models؟**
  - **ج:** في `lib/data/product/models.dart` (`Account.fromJson`, `KnowledgeProject.fromJson`, `KnowledgeNote.fromJson`, `NoteSearchResult.fromJson`, `Conversation.fromJson`, `KnowledgeMessage.fromJson`, `KnowledgeGraph.fromJson`).
- **س: فين حالات Loading / Error / Empty وزر Retry؟**
  - **ج:** في `notes_screen.dart`, `graph_screen.dart`, `note_screen.dart`, `conversation_screen.dart` — كلها بتعرض `CircularProgressIndicator` للـ Loading، و `ProductFailureView(failure, onRetry: ...)` للـ Error مع زر Retry، ورسالة/ويدجت واضح للـ Empty state.
- **س: فين الـ Pagination؟**
  - **ج:** في `notes_screen.dart` باستخدام `_scrollController` مربوط بـ `notesPageLimitProvider` (`NotesPageLimitNotifier.loadMore()`) يزوّد المعروض كل ما المستخدم يسكرول لنهاية القائمة.

---

## 6. Local Storage — `shared_preferences` (الجزء 4)

- **س: إيه اللي بتحفظوه في `shared_preferences` وإزاي بتأكدوا إنه بيفضل بعد قفل التطبيق؟**
  - **ج:** في `ProductPreferencesStore` (`lib/data/product/product_preferences.dart`) بنحفظ الثيم (`fikrah_pref_theme`)، اللغة (`fikrah_pref_language`)، وآخر بحث (`fikrah_pref_last_search`) باستخدام `SharedPreferences.getInstance()`. ولما التطبيق يتقفل ويتفتح تاني `_load()` بيقرأهم ويرجع نفس الإعدادات (ومثبت باختبار في `test/product/final_project_requirements_test.dart`).
- **س: ليه التوكنز مش في `shared_preferences`؟**
  - **ج:** لأن التوكنز بيانات حساسة، فبنحفظها مشفّرة في `flutter_secure_storage` (`SecureSessionVault`)، أما التفضيلات غير الحساسة (الثيم واللغة وآخر بحث) ففي `shared_preferences`.

---

## 7. Theming & Assets (الجزء 6)

- **س: فين الـ `ThemeData` والألوان؟**
  - **ج:** `buildProductTheme` في `lib/core/theme/product_theme.dart` و `RdColors` (`ThemeExtension`) في `lib/core/theme/redesign_tokens.dart`. ومفيش أي لون Hardcoded في شاشات التطبيق.
- **س: فين `Image.asset` وتسجيلها في `pubspec.yaml`؟**
  - **ج:** مسجلة في `pubspec.yaml` تحت `flutter: assets:` (`assets/icons/fikrah-icon-dark-mode.png` و `assets/icons/fikrah-icon-light-mode.png`) ومستخدمة داخل `RdLogo` في `lib/core/widgets/redesign_widgets.dart`.

---

## 8. Code Quality (مطلوب من الجميع)

- **س: ليه بنستخدم `const` widgets؟**
  - **ج:** عشان Flutter يعيد استخدام نفس الـ instance في الذاكرة وما يعيدش بناءه في كل `rebuild`، وده بيحسّن الأداء جدًا خصوصًا على الموبايلات القديمة.
- **س: ليه بنعمل `dispose()` للـ Controllers؟**
  - **ج:** لتحرير الذاكرة وإيقاف الـ listeners (مثل `TextEditingController`, `ScrollController`, `Timer`) ومنع الـ Memory Leaks لما الشاشة تتقفل.
- **س: ليه الكلاسات المساعدة والـ State بتبدأ بـ `_`؟**
  - **ج:** في Dart الـ `_` بيخلي الكلاس أو المتغير Library-private (خاص بالملف فقط) فبيحمي الـ encapsulation ويمنع التداخل بين الملفات.
