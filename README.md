# فِكرة — FIKRAH

**Write it. Link it. Ask it.**  
*اكتب. اربط. اسأل.*

FIKRAH is an AI-powered personal knowledge and note-taking mobile application built with **Flutter**. Capture notes by typing or voice, automatically extract key concepts and semantic links into an interactive Knowledge Map, refine drafts with AI suggestions, and ask questions across your notes with cited sources.

> **Architecture Note:** This repository contains the **Flutter mobile application** (`Android` & `iOS`). The FastAPI + AI backend (PostgreSQL, Redis, Qdrant, LLM workers) lives in a separate backend repository owned by the backend team.

---

## Screenshots

### Light Mode (English)
| Welcome | Home Notes | Composer | Knowledge Map | AI Ask | Profile & Me |
| :---: | :---: | :---: | :---: | :---: | :---: |
| ![Welcome](docs/features/html-ui-redesign/visual-evidence/after/landing-en-light.png) | ![Home](docs/features/html-ui-redesign/visual-evidence/after/home-en-light.png) | ![Capture](docs/features/html-ui-redesign/visual-evidence/after/capture-filled-en-light.png) | ![Map](docs/features/html-ui-redesign/visual-evidence/after/map-en-light.png) | ![Ask](docs/features/html-ui-redesign/visual-evidence/after/ask-answered-en-light.png) | ![Me](docs/features/html-ui-redesign/visual-evidence/after/me-en-light.png) |

### Dark Mode (Arabic RTL)
| الرئيسية | تفاصيل النوت | الخريطة | اسأل الذكاء الاصطناعي | أنا والإعدادات |
| :---: | :---: | :---: | :---: | :---: |
| ![Home AR Dark](docs/features/html-ui-redesign/visual-evidence/after/home-ar-dark.png) | ![Detail AR Dark](docs/features/html-ui-redesign/visual-evidence/after/note-detail-ar-dark.png) | ![Map AR Dark](docs/features/html-ui-redesign/visual-evidence/after/map-ar-dark.png) | ![Ask AR Dark](docs/features/html-ui-redesign/visual-evidence/after/ask-answered-ar-dark.png) | ![Me AR Dark](docs/features/html-ui-redesign/visual-evidence/after/me-ar-dark.png) |

---

## Release APK

Pre-built split-ABI Android release APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) with SHA-256 checksums are published automatically via GitHub Actions on the **[GitHub Releases](https://github.com/omarallsharkawy/fikra/releases)** page.

- Most modern Android phones: `fikrah-<tag>-arm64-v8a.apk`
- Older 32-bit Android phones: `fikrah-<tag>-armeabi-v7a.apk`

---

## State Management Architecture (`flutter_riverpod`)

FIKRAH uses **`flutter_riverpod`** (`ProviderScope` at the app root in `lib/main.dart`) because it provides compile-time safe dependency injection, clean lifecycle disposal (`ref.onDispose`), granular rebuilds, and effortless test overrides without `BuildContext` coupling.

### How State Flows in FIKRAH
```
UI (ConsumerWidget / ConsumerStatefulWidget)
   │  ref.watch(...) / ref.read(...)
   ▼
Riverpod Providers (lib/app/providers.dart, product_runtime.dart, product_state_providers.dart)
   ├── Provider          → ApiClient (Dio), AuthRepository, KnowledgeRepository, GoRouter, ProductRuntime
   ├── NotifierProvider  → notesTagFilterProvider (active tag filter), notesPageLimitProvider (scroll pagination)
   ├── FutureProvider    → productStartupMaintenanceProvider (async temp-file sweep)
   └── StreamProvider    → appThemeProvider, appLanguageProvider, lastSearchQueryProvider (SharedPreferences)
   │
   ▼
Data & Service Layer (lib/data/product/)
   ├── DioApiTransport + ApiClient (package:dio + CancelToken + DioException mapping)
   ├── ApiAuthRepository / ApiKnowledgeRepository (JSON models with factory Model.fromJson)
   ├── ProductPreferencesStore (package:shared_preferences — theme, language, last search)
   └── SecureSessionVault (flutter_secure_storage — encrypted access/refresh token pair)
```

- **Business logic stays completely out of widgets:** Screens never invoke `Dio` directly; they read repositories and controllers exposed through Riverpod providers.
- **When `StatelessWidget` vs `StatefulWidget` vs `ConsumerWidget` is used:**
  - `StatelessWidget`: pure presentational components (`RdButton`, `RdCard`, `RdLogo`, `ProductIdeaCard`, `_MeStatsGrid`).
  - `StatefulWidget`: local UI-only ephemeral state or controllers that require `dispose()` (`_ProjectNameSheet` with `GlobalKey<FormState>`, `RedesignAuthField` with `TextEditingController`).
  - `ConsumerWidget` / `ConsumerStatefulWidget`: screens and shells observing Riverpod state (`FikraApp`, `AppShell`, `ProductNotesScreen`, `ProductMeScreen`).

---

## Packages Used

| Package | Purpose |
| :--- | :--- |
| `flutter_riverpod` | State management & dependency injection (`Provider`, `NotifierProvider`, `FutureProvider`, `StreamProvider`) |
| `go_router` | Declarative navigation, parameterized routes (`/note/:id`), shell tabs, and `redirect` auth route guard |
| `dio` | HTTP networking (`DioApiTransport`), request cancellation (`CancelToken`), SSE streaming, and typed `DioException` handling |
| `shared_preferences` | Persistent local storage for theme, app language, and last search query across app restarts |
| `flutter_secure_storage` | Encrypted storage for auth access/refresh tokens (with device-only iOS Keychain accessibility) |
| `google_sign_in` | Native Android Google Sign-In ID-token exchange with `POST /v1/auth/google` |
| `flutter_localizations` & `intl` | Full Arabic (RTL) and English (LTR) localization via `.arb` files |
| `record` & `just_audio` | Voice note recording and playback |
| `file_picker`, `pdfrx`, `open_filex` | Local PDF attachment picking and viewing |
| `permission_handler` | Runtime microphone permission handling |
| `drift` & `drift_flutter` | Local SQLite database (preserved for offline `FIKRA_MODE=demo` mode) |
| `whisper_ggml` & `crypto` | Optional on-device Whisper transcription with SHA-256 verified model downloads |

---

## Core Requirements & Code Quality Mapping

| Requirement | Implementation in FIKRAH |
| :--- | :--- |
| **Navigation & Route Guard (`go_router`)** | `lib/app/product_router.dart` — 9+ screens, path parameter passing (`/note/:id`), `StatefulShellRoute`, and `redirect` guard blocking `/notes` until authenticated |
| **Responsive Layouts** | `Row`, `Column`, `Stack`, `ListView.builder` (`project_controls.dart`), `SliverList.builder` (`notes_screen.dart`, `conversation_screen.dart`), `GridView.builder` (`redesign_me_screen.dart`), tested across 360dp narrow screens and 2x–3x text scale |
| **State Management (`flutter_riverpod`)** | `lib/app/providers.dart`, `lib/app/product_runtime.dart`, `lib/app/product_state_providers.dart` |
| **Forms & Validation** | `Form`, `TextFormField`, `GlobalKey<FormState>` with localized validators in `lib/features/account/account_screen.dart`, `redesign_auth_field.dart`, `smart_input.dart`, and `project_controls.dart` |
| **Networking (`dio`)** | `DioApiTransport` + `ApiClient.fromDioException` in `lib/data/product/api/api_client.dart`, `factory Model.fromJson` in `lib/data/product/models.dart`, loading/error/empty states + Retry buttons + scroll pagination |
| **Local Storage (`shared_preferences`)** | `ProductPreferencesStore` in `lib/data/product/product_preferences.dart` persisting theme, language, and last search |
| **Theming (`ThemeData`)** | `buildProductTheme` (`lib/core/theme/product_theme.dart`) + `RdColors` `ThemeExtension` (`lib/core/theme/redesign_tokens.dart`) — zero hardcoded hex colors outside `lib/core/theme/` |
| **Local Assets (`Image.asset`)** | Registered in `pubspec.yaml` (`assets/icons/fikrah-icon-*.png`) and rendered in `RdLogo` (`lib/core/widgets/redesign_widgets.dart`) |
| **Bonus Features** | AI Streaming Chat with citations, Dark/Light/System theme switching, Arabic/English RTL+LTR localization, Pull-to-refresh (`RefreshIndicator`), Custom fonts (`Inter` + `IBMPlexSansArabic`), 330+ unit/widget tests, Clean Architecture |

---

## Folder Structure

```text
lib/
├── main.dart                         # App entry point + ProviderScope
├── app/
│   ├── app.dart                      # MaterialApp.router, ThemeMode, Locale
│   ├── product_router.dart           # GoRouter routes, /note/:id, redirect guard
│   ├── product_runtime.dart          # Product repositories & controllers wiring
│   ├── product_state_providers.dart  # Riverpod NotifierProviders & StreamProviders
│   ├── providers.dart                # Root Riverpod providers (theme, language, settings)
│   └── shell.dart                    # StatefulShellRoute container & bottom nav visibility
├── core/
│   ├── theme/                        # ThemeData, RdColors ThemeExtension, typography
│   ├── widgets/                      # Reusable UI primitives (RdButton, RdCard, RdLogo, SmartInput)
│   └── motion/                       # Lightweight animation helpers
├── data/
│   └── product/
│       ├── api/                      # DioApiTransport, ApiClient, ApiAuthRepository, ApiKnowledgeRepository
│       ├── models.dart               # Domain models with factory Model.fromJson(...)
│       ├── product_preferences.dart  # SharedPreferences store (theme, language, last search)
│       └── secure_session_vault.dart # Encrypted token vault
├── features/
│   ├── account/                      # Welcome, Sign Up/Log In Form, OTP, Google Sign-In, Me/Settings
│   ├── workspace/                    # Notes list + pagination, Note detail, Knowledge Graph, Projects
│   ├── capture/                      # Note & voice composer
│   └── conversation/                 # AI Ask streaming chat + conversation history
└── l10n/                             # Arabic (app_ar.arb) & English (app_en.arb) localizations
```

---

## Getting Started

### Prerequisites
- Flutter 3.47.5 (stable) / Dart 3.13+
- Android SDK with `compileSdk = 37` and Java 17/21

### Run & Test
```bash
flutter pub get
flutter run                                    # Connected product app (default HTTPS API)
flutter run --dart-define=FIKRA_MODE=development  # Local fixture preview (no network needed)
flutter analyze --no-pub                       # Must report: No issues found!
flutter test --no-pub test/product/ test/rtl/  # Full product + RTL test suites
```

### Build Release APKs
```bash
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/debug-info
```

### Team Documentation
- [6-Part Team Architecture & Study Guide (Arabic)](docs/team/TEAM_GUIDE_6_PARTS.md)
- [Practical Evaluation Q&A Cheatsheet](docs/team/PRACTICAL_QA_CHEATSHEET.md)
