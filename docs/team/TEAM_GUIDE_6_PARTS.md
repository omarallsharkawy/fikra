# دليل شرح وتقسيم مشروع فِكرة (FIKRAH) للتيم — 6 أجزاء

> **هدف الدليل:** تقسيم كود تطبيق الموبايل (**Flutter**) بشكل عادل ومتكامل على **6 أجزاء** بحيث كل عضو في التيم يفهم الجزء بتاعه 100%، ويعرف يشرح كل سطر فيه ويعدّله لايف وقت المناقشة العملية.
>
> **ملاحظة مهمة:**
> - **الـ Backend (FastAPI + PostgreSQL + Redis + Qdrant + AI)** في ريبو منفصل تمامًا وتبع **علاء**.
> - إجمالي كود التطبيق الفعلي الشغال (`connected mode`) اللي بنشرحه هنا حوالي **12,000 – 14,000 سطر** موزّعين على الـ 6 أجزاء دي (باقي السطور في الريبو عبارة عن كود الديمو المحلي القديم `demo mode` وجداول خطوط/Unicode وملفات مولّدة `.g.dart` ومش مطلوب مذاكرتها).

---

## الخريطة العامة للتطبيق (Big Picture)

```mermaid
flowchart TB
    Main["main.dart (ProviderScope)"] --> App["app.dart (MaterialApp.router + Theme + Locale)"]
    App --> Router["Part 1: product_router.dart (GoRouter + redirect Guard)"]
    Router -->|غير مسجل| Auth["Part 2: account_screen.dart (Form + Validation + OTP + Google)"]
    Router -->|مسجل| Shell["Part 1: shell.dart (Bottom Nav + 5 Tabs)"]
    Shell --> Notes["Part 5: notes_screen.dart + composer + note_screen + graph"]
    Shell --> Ask["Part 6: conversation_screen.dart (AI Streaming Chat)"]
    Shell --> Me["Part 6: redesign_me_screen.dart (GridView + Theme + Language)"]
    Auth & Notes & Ask & Me --> State["Part 4: Riverpod Providers + SharedPreferences"]
    State --> Net["Part 3: DioApiTransport + ApiClient + Model.fromJson"]
    Net <-->|HTTPS REST + SSE| Backend["Alaa: FastAPI + AI Backend (Separate Repo)"]
```

---

## جدول التوزيع السريع على الـ 6 أجزاء

| الجزء | العنوان | متطلبات الـ PDF اللي بيغطيها | الملفات الأساسية |
| :-: | :--- | :--- | :--- |
| **الجزء 1** | نقطة البداية، `go_router`، حماية المسارات (`redirect`)، والـ Bottom Shell | **Core #1:** 3+ screens, `go_router`, data passing `/note/:id`, Route Guard | `main.dart`, `app/app.dart`, `app/product_router.dart`, `app/shell.dart`, `app/tab_bar/product_navigation.dart` |
| **الجزء 2** | شاشات الحسابات، الـ `Form` & Validation، الـ OTP، و Google Sign-In | **Core #4:** `Form`, `TextFormField`, `GlobalKey<FormState>`, Validation + Security | `features/account/account_screen.dart`, `redesign_auth_field.dart`, `product_welcome.dart`, `session_controller.dart`, `native_google_identity.dart`, `core/widgets/smart_input.dart` |
| **الجزء 3** | طبقة الشبكة `dio`، معالجة `DioException`، الـ Models (`fromJson`)، والـ Repositories | **Core #5:** `dio` (إلزامي), `fromJson`, HTTP methods, `DioException`, Retry, SSE | `data/product/api/api_client.dart`, `api_auth.dart`, `api_knowledge.dart`, `api_models.dart`, `data/product/models.dart`, `repositories.dart` |
| **الجزء 4** | إدارة الحالة (`flutter_riverpod`) والتخزين المحلي (`shared_preferences`) | **Core #3:** Riverpod (`Provider`, `NotifierProvider`, `FutureProvider`, `StreamProvider`) + **Core #6:** `shared_preferences` | `app/providers.dart`, `app/product_runtime.dart`, `app/product_state_providers.dart`, `data/product/product_preferences.dart`, `features/workspace/workspace_controller.dart` |
| **الجزء 5** | شاشة النوتس، البحث، الـ Pagination، الكاتب (Composer)، تفاصيل النوت، والخريطة، والمشاريع | **Core #2:** Layouts (`Row`, `Column`, `Stack`, `ListView.builder`), Loading/Error/Empty + Retry, Pull-to-refresh, Scroll Pagination | `features/workspace/notes_screen.dart`, `idea_card.dart`, `note_screen.dart`, `graph_screen.dart`, `note_graph.dart`, `project_controls.dart`, `features/capture/composer_screen.dart` |
| **الجزء 6** | شات الذكاء الاصطناعي (`Ask`)، شاشة `Me` (`GridView`)، الـ `ThemeData`، الـ `Image.asset`، الترجمة، وجودة الكود | **Core #2 (`GridView`)**, **Core #7 (`ThemeData`)**, **Core #8 (`Image.asset`)**, **Code Quality**, **Bonus (AI, Dark Mode, AR/EN, Fonts)** | `features/conversation/conversation_screen.dart`, `features/account/redesign_me_screen.dart`, `core/theme/product_theme.dart`, `redesign_tokens.dart`, `core/widgets/redesign_widgets.dart`, `l10n/app_*.arb` |

---

## تفاصيل كل جزء (ماذا يذاكر وكيف يشرحه؟)

### الجزء 1 — نقطة البداية والتنقل وحماية المسارات (`go_router` & Shell)
**الملفات:**
- `lib/main.dart`
- `lib/app/app.dart`
- `lib/app/product_router.dart`
- `lib/app/shell.dart`
- `lib/app/tab_bar/product_navigation.dart`

**النقاط الأساسية للشرح:**
1. **تشغيل التطبيق:** `main.dart` يلف التطبيق بـ `ProviderScope` (أساس Riverpod) ثم يشغّل `FikraApp` في `app.dart`.
2. **`MaterialApp.router`:** في `app.dart` يربط `routerConfig: ref.watch(productRouterProvider)` مع `theme`, `darkTheme`, `themeMode`, و `locale`.
3. **حماية المسارات (Route Guard):** في `lib/app/product_router.dart` دالة `redirect`:
   - لو `stage == SessionStage.restoring` ← يروح `/session-loading`.
   - لو المستخدم **مش مسجل دخول** (`stage != SessionStage.authenticated`) ← يتمنع من دخول `/notes` أو أي شاشة داخلية ويتحوّل إجباري إلى `/sign-in`.
   - لو مسجل دخول وحاول يرجع لـ `/sign-in` ← يتحوّل تلقائي إلى `/notes`.
   - `refreshListenable: runtime.session.stageListenable` بيخلي `GoRouter` يعيد تقييم الـ `redirect` تلقائيًا فور تسجيل الدخول أو الخروج.
4. **تمرير البيانات بين الشاشات (Data Passing):**
   - المسار `/note/:id` بيستقبل `state.pathParameters['id']!` ويبعته لـ `ProductNoteScreen(id: ...)`.
   - عند الضغط على أي كارت في النوتس بننادي `context.push('/note/$id')`.
5. **الفرق بين `context.go()` و `context.push()` (قصة حقيقية من مشروعنا!):**
   - `StatefulShellRoute` عنده 5 فروع (`/add`, `/notes`, `/links`, `/ask`, `/me`).
   - للتبديل بين الفروع نستخدم `context.go('/add')` عشان `shell.currentIndex` يتغير إلى `0` فيخفي شريط التنقل السفلي (`hidden = viewInsets > 0 || shell.currentIndex == 0`).
   - لفتح شاشة تفاصيل فوق التاب نستخدم `context.push('/note/$id')` عشان زر الرجوع يرجع لنفس المكان.

**لو المقيّم طلب تعديل لايف:** *"ضيف شاشة About جديدة بمسار `/about` وماتسمحش بدخولها غير بعد تسجيل الدخول"* ← تضيف `GoRoute(path: '/about', builder: (_, _) => const AboutScreen())` في `product_router.dart`، والـ `redirect` بيحميها تلقائيًا!

---

### الجزء 2 — الحسابات والنماذج والتحقق (`Form`, `TextFormField`, `GlobalKey<FormState>`)
**الملفات:**
- `lib/features/account/account_screen.dart`
- `lib/features/account/redesign_auth_field.dart`
- `lib/core/widgets/smart_input.dart`
- `lib/features/account/product_welcome.dart`
- `lib/features/account/session_controller.dart`
- `lib/features/account/native_google_identity.dart`
- `lib/data/product/secure_session_vault.dart`

**النقاط الأساسية للشرح:**
1. **`Form` + `GlobalKey<FormState>` + `TextFormField`:**
   - في `account_screen.dart` أنشأنا `final _formKey = GlobalKey<FormState>();` ومررناه لـ `_AuthFormStep` اللي بيلف كل الحقول جوا `Form(key: _formKey, ...)`.
   - كل حقل (`RedesignAuthField`) مبني فوق `SmartInput` اللي بيستخدم `TextFormField` مع `validator:`:
     - الاسم: لازم يطابق `ProfileController.validName`.
     - الإيميل: regex للتحقق من صيغة الإيميل + رسالة خطأ واضحة `l.rdEmerr`.
     - كود التفعيل (OTP): 6 أرقام فقط (`FilteringTextInputFormatter.digitsOnly` + `LengthLimitingTextInputFormatter(6)`).
     - كلمة المرور: طول مناسب (5–128 حرف) مع مؤشر قوة كلمة المرور `_PasswordStrength`.
   - عند الضغط على زر الإرسال (`_submit`) بننادي `_formKey.currentState!.validate()` قبل ما نبعت أي Request للسيرفر.
2. **التقسيم النظيف للـ Widgets:**
   - شاشة الحساب مقسّمة لـ `_GoogleNameStep`, `_AuthWelcomeStep`, `_AuthFormStep`, `_AuthValidationBanner` (كل واحد صغير وواضح بدل `build()` واحد عملاق).
3. **إدارة الجلسة والأمان (`SessionController` + `SecureSessionVault`):**
   - التوكنز (`access_token`, `refresh_token`) بتتحفظ مشفّرة في `flutter_secure_storage` مش في `SharedPreferences`.
   - لما الـ `access_token` ينتهي ويرجع `401`، التطبيق بيعمل Single-flight Refresh تلقائي مرة واحدة، ولو فشل بيخرج المستخدم بأمان.
4. **Google Sign-In:** `NativeGoogleIdentity` بياخد الـ `idToken` من Android ويرسله لـ `POST /v1/auth/google` عند علاء.

**لو المقيّم طلب تعديل لايف:** *"خلي الحد الأدنى للباسورد 8 حروف واظهر رسالة خطأ واضحة"* ← تعدّل `minLen` والـ `validator` في `_AuthFormStep` بـ `account_screen.dart`.

---

### الجزء 3 — الشبكة `dio`، معالجة `DioException`، والـ Models (`fromJson`)
**الملفات:**
- `lib/data/product/api/api_client.dart`
- `lib/data/product/api/api_auth.dart`
- `lib/data/product/api/api_knowledge.dart`
- `lib/data/product/api/api_models.dart`
- `lib/data/product/models.dart`
- `lib/data/product/repositories.dart`

**النقاط الأساسية للشرح:**
1. **`DioApiTransport` (`api_client.dart`):**
   - بنستخدم حزمة **`dio`** (`Dio` + `BaseOptions` + `CancelToken` + `ResponseType.stream`).
   - ليه `ResponseType.stream`؟ عشان نفس الـ Transport يقدر يشتغل مع JSON العادي **وكمان** يدعم **SSE Streaming** لشات الذكاء الاصطناعي ورفع الصوت Multipart بدون ما نكتب كودين مختلفين!
   - `followRedirects: false` عشان الـ Bearer Token ما يتسربش أبدًا لو حصل redirect.
2. **التقاط وتصنيف `DioException` (`ApiClient.fromDioException`):**
   - بنلتقط `on DioException catch (error)` ونفرّق بين أنواع الأخطاء للمستخدم:
     - `connectionError` ← مشكلة إنترنت / السيرفر غير متصل (`FailureCause.connection`).
     - `connectionTimeout` / `sendTimeout` / `receiveTimeout` / `transformTimeout` ← انتهى وقت الاتصال (`FailureCause.timeout`).
     - `badCertificate` ← خطأ شهادة أمان TLS (`FailureCause.secureConnection`).
     - `badResponse` ← خطأ من السيرفر حسب الـ Status Code (`400/422` validation، `401` unauthorized، `404` notFound، `429` rate limit + `Retry-After`، `500+` server unavailable).
     - `cancel` ← تم إلغاء الطلب بواسطة `CancelToken`.
3. **الـ Models مع `factory Model.fromJson(Map<String, dynamic> json)` (`models.dart`):**
   - كل موديل عنده `factory` خاص بيه: `Account.fromJson`, `TokenPair.fromJson`, `KnowledgeProject.fromJson`, `KnowledgeNote.fromJson`, `NoteSearchResult.fromJson`, `Conversation.fromJson`, `KnowledgeMessage.fromJson`, `KnowledgeGraph.fromJson`.
4. **استخدام الـ HTTP Methods حسب حاجة التطبيق (`api_knowledge.dart` & `api_auth.dart`):**
   - `GET`: جلب المشاريع، النوتس، تفاصيل نوت، الخريطة، سجل المحادثات.
   - `POST`: تسجيل الدخول، OTP، إنشاء مشروع/نوت (مع `Idempotency-Key` لمنع التكرار)، البحث، وإرسال رسائل الشات.
   - `PATCH`: تعديل اسم المشروع أو محتوى النوت.
   - `PUT`: تعيين المفضلة (`is_favorite`).
   - `DELETE`: حذف مشروع/نوت/محادثة.
5. **نقطة الربط مع علاء (Backend):** كل الـ endpoints دي بتكلّم سيرفر علاء `https://fikrah-api-23107c84.austriaeast.cloudapp.azure.com`.

**لو المقيّم طلب تعديل لايف:** *"أضف حقل جديد في `KnowledgeNote` ييجي من الـ API"* ← تضيفه في `KnowledgeNote` وتقرأه في `KnowledgeNote.fromJson(json)` في `models.dart`.

---

### الجزء 4 — إدارة الحالة (`flutter_riverpod`) والتخزين المحلي (`shared_preferences`)
**الملفات:**
- `lib/app/providers.dart`
- `lib/app/product_runtime.dart`
- `lib/app/product_state_providers.dart`
- `lib/data/product/product_preferences.dart`
- `lib/features/workspace/workspace_controller.dart`

**النقاط الأساسية للشرح:**
1. **أنواع الـ Providers المستخدمة في Riverpod:**
   - **`Provider`:** لتوفير الـ Services والـ Repositories اللي مش بتتغير مثل `productApiClientProvider`, `productAuthProvider`, `productKnowledgeProvider`, `productRuntimeProvider`, `productRouterProvider`.
   - **`NotifierProvider`:** لحالة UI قابلة للتغيير بمنطق واضح في `product_state_providers.dart`:
     - `notesTagFilterProvider` (`NotesTagFilterNotifier`): الفلتر المختار في شاشة النوتس.
     - `notesPageLimitProvider` (`NotesPageLimitNotifier`): عدد العناصر المعروضة مع الـ Scroll Pagination (يزيد 20 كل ما ينزل لتحت).
   - **`FutureProvider`:** `productStartupMaintenanceProvider` لتنظيف الملفات المؤقتة عند تشغيل التطبيق async.
   - **`StreamProvider`:** `appThemeProvider`, `appLanguageProvider`, `lastSearchQueryProvider` لقراءة التفضيلات لحظيًا.
2. **الفرق بين `ref.watch` و `ref.read`:**
   - `ref.watch(...)` داخل `build()` عشان الويدجت يعيد البناء لما القيمة تتغير (زي الثيم أو الفلتر).
   - `ref.read(...)` داخل `onPressed` / callbacks عشان ننفّذ action زي `ref.read(notesTagFilterProvider.notifier).select(id)` بدون اشتراك في إعادة البناء.
3. **ليه فصلنا الـ Business Logic عن الـ UI؟**
   - `WorkspaceController` هو المسؤول عن تحميل المشاريع والنوتس، البحث، الحفظ، الـ Polling لمتابعة معالجة الـ AI، ومعالجة الأخطاء — والـ Widget مجرد طبقة عرض.
4. **التخزين المحلي بـ `shared_preferences` (`product_preferences.dart`):**
   - `ProductPreferencesStore` بيستخدم `SharedPreferences.getInstance()` لحفظ:
     - الثيم (`fikrah_pref_theme`: Light / Dark / System)
     - اللغة (`fikrah_pref_language`: AR / EN / System)
     - آخر بحث (`fikrah_pref_last_search`)
   - البيانات بتفضل محفوظة حتى بعد قفل التطبيق وفتحه من جديد (مُختبرة في `final_project_requirements_test.dart`).

**لو المقيّم طلب تعديل لايف:** *"احفظ آخر مشروع أو خيار جديد في `SharedPreferences`"* ← تضيف مفتاح `static const _myKey = ...` في `ProductPreferencesStore` وتقرأه بـ `prefs.getString` وتحفظه بـ `prefs.setString`.

---

### الجزء 5 — النوتس، البحث، الـ Pagination، الكاتب (Composer)، تفاصيل النوت، والخريطة
**الملفات:**
- `lib/features/workspace/notes_screen.dart`
- `lib/features/workspace/idea_card.dart`
- `lib/features/workspace/note_screen.dart`
- `lib/features/workspace/graph_screen.dart` & `note_graph.dart`
- `lib/features/workspace/project_controls.dart`
- `lib/features/capture/composer_screen.dart`

**النقاط الأساسية للشرح:**
1. **الـ Layouts المتجاوبة (بدون Overflow):**
   - `CustomScrollView` + `SliverList.builder` في `notes_screen.dart` لعرض النوتس (اليوم / سابقًا) بكفاءة عالية (Lazy building).
   - `ListView.builder` صريح في `project_controls.dart` لعرض قائمة المشاريع + `Form`/`GlobalKey<FormState>` في `_ProjectNameSheet` لإنشاء/إعادة تسمية المشروع.
   - `Row`, `Column`, `Expanded`, `Wrap`, و `LayoutBuilder` (في `composer_screen.dart` عشان أزرار الأدوات تتكسر لسطرين لو الشاشة صغيرة أو الخط كبير 2x).
2. **الحالات الثلاثة + زر Retry + Pull-to-Refresh:**
   - **Loading:** `CircularProgressIndicator` أثناء التحميل.
   - **Error:** `ProductFailureView(failure, onRetry: w.retryWorkspace)` يظهر رسالة واضحة + زر إعادة المحاولة.
   - **Empty:** `_NotesEmptyState` برسالة ترحيبية وزر `ابدأ بكتابة أول فكرة`.
   - **Pull-to-refresh:** `RefreshIndicator` يلف `CustomScrollView` ويعيد تحميل النوتس.
3. **الـ Pagination والـ Controllers (`dispose`):**
   - `ProductNotesScreen` (`ConsumerStatefulWidget`) يملك `ScrollController _scrollController` بيعمل `dispose()` في `dispose()`.
   - لما المستخدم يسكرول لقرب آخر القائمة (`pixels >= maxScrollExtent - 200`) بينادي `notesPageLimitProvider.notifier.loadMore()`.
   - وفي نفس الشاشة في `Timer? _search` للـ Debounce (350ms) وبيتعمله `_search?.cancel()` في `dispose()`.
4. **تقسيم الـ Widgets الكبيرة:**
   - `composer_screen.dart` مقسّم إلى `_ComposerTopBar`, `_ComposerBody`, `_ComposerRecordingCard`, `_ComposerToolStrip`, `_ComposerSaveBar`.
   - `notes_screen.dart` مقسّم إلى `_NotesNamePrompt`, `_NotesEmptyState`, `_NotesSearchControls`.
5. **شاشة التفاصيل والخريطة:**
   - `note_screen.dart`: عرض النوت، اقتراح إعادة الصياغة من الـ AI (قبول/رفض/إعادة توليد)، والمفضلة، والروابط.
   - `graph_screen.dart` + `note_graph.dart`: رسم تفاعلي لروابط الأفكار مع Pan/Zoom وفتح النوت بالضغط.

**لو المقيّم طلب تعديل لايف:** *"غيّر حجم صفحة الـ Pagination من 20 إلى 10"* ← تغيّر `static const int pageSize = 10;` في `NotesPageLimitNotifier` بـ `product_state_providers.dart`.

---

### الجزء 6 — الذكاء الاصطناعي (`Ask`)، شاشة `Me` (`GridView`)، الـ `ThemeData`، الـ `Image.asset`، الترجمة، وجودة الكود
**الملفات:**
- `lib/features/conversation/conversation_screen.dart` & `conversation_controller.dart`
- `lib/features/account/redesign_me_screen.dart`
- `lib/core/theme/product_theme.dart` & `redesign_tokens.dart`
- `lib/core/widgets/redesign_widgets.dart`
- `lib/l10n/app_ar.arb` & `app_en.arb`
- `pubspec.yaml`

**النقاط الأساسية للشرح:**
1. **`GridView.builder` في شاشة `Me` (`redesign_me_screen.dart`):**
   - `_MeStatsGrid` بيعرض كروت الإحصائيات (عدد النوتس، عدد الروابط) داخل `GridView.builder` بعمودين (`crossAxisCount: 2`) وارتفاع ديناميكي محسوب من `MediaQuery.textScalerOf(context)` عشان ما يحصلش Overflow أبدًا حتى مع تكبير الخط!
   - شاشة `Me` مقسّمة لـ `_MeHeader`, `_MeProfileRow`, `_MeStatsGrid`, `_MePreferencesCard`.
2. **الـ Theming (`ThemeData` + `ThemeExtension`):**
   - `buildProductTheme(Brightness)` في `product_theme.dart` بيبني `ThemeData` كامل للـ Light Mode و الـ Dark Mode، ومعاه `RdColors extends ThemeExtension<RdColors>` في `redesign_tokens.dart`.
   - **صفر ألوان Hardcoded** في الشاشات — كل الويدجتس بتقرأ من `context.rd.*` أو `Theme.of(context)`.
3. **الـ Assets المحلية (`Image.asset`):**
   - مسجلة في `pubspec.yaml` (`assets/icons/fikrah-icon-light-mode.png` و `assets/icons/fikrah-icon-dark-mode.png`).
   - مستخدمة فعليًا في `RdLogo` (`redesign_widgets.dart`) اللي بيظهر في Welcome و Auth و Notes و Map و Ask و Me وبيبدّل الصورة تلقائيًا بين Light و Dark!
4. **ميزة البونص الأقوى — شات الذكاء الاصطناعي بالـ Streaming (`Ask`):**
   - `conversation_screen.dart` بيعرض شريط الكتابة دايمًا (`_ChatComposer`)، ولو مفيش محادثة مفتوحة بينشئ واحدة تلقائيًا عند أول رسالة، ويستقبل الرد كلمة بكلمة عبر SSE (`ChatDelta` ثم `ChatComplete`) ويعرض المصادر (Source Citations) اللي تقدر تضغط عليها وتفتح النوت الأصلية!
5. **الترجمة والخطوط (Bonus):**
   - دعم كامل للعربي (RTL) والإنجليزي (LTR) من `app_ar.arb` و `app_en.arb` + خطوط `Inter` و `IBMPlexSansArabic`.
6. **قواعد جودة الكود (Code Quality):**
   - `const` constructors و `super.key` في كل الويدجتس.
   - الكلاسات المساعدة الخاصة بتبدأ بـ `_`.
   - عمل `dispose()` لكل `TextEditingController` و `ScrollController` و `Timer`.
   - `flutter analyze` نظيف تمامًا (**0 issues**) + أكثر من **335 اختبار Unit & Widget Test**.

---

## نصيحة ذهبية ليوم المناقشة (ترتيب العرض للتيم)
1. **البداية (دقيقة):** عرض الفكرة + تجربة سريعة على الموبايل (تسجيل دخول ← إضافة نوت ← ظهورها في الخريطة ← سؤال الـ AI عنها).
2. **كل عضو يشرح الجزء بتاعه (2–3 دقايق):** يفتح الملفات بتاعته من VS Code / Android Studio ويشير للسطور المطلوبة من جدول الـ PDF مباشرة.
3. **راجعوا ملف الأسئلة المتوقعة:** [PRACTICAL_QA_CHEATSHEET.md](PRACTICAL_QA_CHEATSHEET.md) قبل المناقشة بنص ساعة — فيه إجابات مباشرة لكل سؤال ممكن يتسأل من الـ PDF.
