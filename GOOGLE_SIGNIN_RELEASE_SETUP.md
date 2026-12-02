# Google Sign-In Release Configuration Handoff (`com.fikra.app`)

> **Audience:** Backend / Google Cloud owner and their coding agent.
> **Scope:** Public OAuth identifiers and Android signing fingerprints only. No secrets, passwords, or keystore binaries are included here.

## Goal

Enable native Android Google Sign-In (`google_sign_in` v7 + `POST /v1/auth/google`) on **production GitHub Release APKs** (`com.fikra.app`).

Previously, Google Cloud only had an Android OAuth client registered for the local profile build (`com.fikra.app.stress` + local debug SHA-1). GitHub Actions now signs `main` and `v*` release APKs with a persistent production release keystore configured via repository secrets (`ANDROID_KEYSTORE_*`).

## Production Android Signing Identity

| Field | Value |
| --- | --- |
| Application Type | `Android` |
| Package Name (`applicationId`) | `com.fikra.app` |
| Signing Key Alias | `fikrah-release` (valid until 2054-04-19) |
| **SHA-1 Certificate Fingerprint** | `C0:D3:89:BD:81:35:02:26:5F:2D:C6:1F:60:83:49:12:CB:6C:27:F2` |
| **SHA-256 Certificate Fingerprint** | `23:AE:25:D3:67:B6:51:3B:07:21:9D:23:2E:42:4F:4C:6B:71:50:20:E6:3D:14:40:01:DD:40:84:C4:24:8B:49` |
| Existing Web Client ID (`serverClientId` & backend `aud`) | `109535867594-0gok833v4j10mtedhee5146g8r8dcgtn.apps.googleusercontent.com` |
| Deployed Backend Origin | `https://fikrah-api-23107c84.austriaeast.cloudapp.azure.com` |

## Required Actions

### 1. Register the Production Android OAuth Client in Google Cloud Console

Open the **same** Google Cloud project that owns Web Client ID `109535867594-0gok833v4j10mtedhee5146g8r8dcgtn.apps.googleusercontent.com` and verify/create an Android OAuth 2.0 Client ID:

1. Go to **APIs & Services → Credentials → Create Credentials → OAuth client ID**.
2. Select **Application type:** `Android`.
3. Set **Name:** e.g. `FIKRAH Android Release`.
4. Set **Package name:** `com.fikra.app`.
5. Set **SHA-1 certificate fingerprint:**
   ```text
   C0:D3:89:BD:81:35:02:26:5F:2D:C6:1F:60:83:49:12:CB:6C:27:F2
   ```
6. Save the client.
7. **Keep the existing `com.fikra.app.stress` Android client intact** so local `flutter run --profile` testing keeps working.

> **Important:** Do **not** create a new Web Client ID and do **not** change `FIKRA_GOOGLE_SERVER_CLIENT_ID` in the Flutter client. With `google_sign_in` v7 (`serverClientId`), Google Play Services validates the installed APK against the **Android** OAuth client (`com.fikra.app` + SHA-1) in the same project, then mints an ID token whose `aud` claim is the existing **Web** Client ID.

### 2. Verify OAuth Consent Screen Publishing Status

1. Go to **Google Auth Platform → Audience** (or **APIs & Services → OAuth consent screen**).
2. Check **Publishing status**:
   - If it is still **`Testing`**, only manually listed Test Users can sign in.
   - Click **Publish App** (move to **In Production**) so any Google account can sign in. Basic `openid`, `email`, and `profile` scopes do not require restricted-scope Google verification.
   - If you intentionally keep it in `Testing` during beta, make sure every tester's Gmail address is added under **Test users**.

### 3. Verify Backend Configuration (No Code Change Expected)

On `https://fikrah-api-23107c84.austriaeast.cloudapp.azure.com`:

- Confirm `POST /v1/auth/google` accepts Google ID tokens with `aud == 109535867594-0gok833v4j10mtedhee5146g8r8dcgtn.apps.googleusercontent.com`.
- Confirm no environment change broke `/v1/auth/google` or `/v1/auth/me`.
- Confirm whether the backend needs any restart or config change (normally **none**, because the Web Client ID did not change).

## Mobile & CI Status (Already Done)

- Release keystore generated locally (`android/release-keystore.jks`, gitignored) and uploaded to GitHub Actions secrets on `omarallsharkawy/fikra`:
  - `ANDROID_KEYSTORE_BASE64`
  - `ANDROID_KEYSTORE_PASSWORD`
  - `ANDROID_KEY_PASSWORD`
  - `ANDROID_KEY_ALIAS`
- `.github/workflows/android-release.yml` automatically signs all split-ABI release APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) with this keystore.
- `lib/features/account/native_google_identity.dart` already uses `serverClientId = 109535867594-0gok833v4j10mtedhee5146g8r8dcgtn.apps.googleusercontent.com`.
- `android/app/proguard-rules.pro` already preserves `androidx.credentials.**` and `com.google.android.libraries.identity.googleid.**` under R8 release shrinking.

## Verification Checklist (After Google Cloud Update)

1. Wait ~5 minutes after saving the Android OAuth client in Google Cloud for propagation.
2. Uninstall any older debug-signed `v1.1.0` APK from the Android test device (one-time step due to debug → release signature change).
3. Install the release-signed `com.fikra.app` APK built from GitHub Actions (`v1.1.1` or latest `main` workflow artifact).
4. Tap **Continue with Google**:
   - Native Google account picker opens without falling back to the "Google sign-in is not configured / unavailable" error.
   - Selecting an account completes `POST /v1/auth/google` (`200 OK`) and `GET /v1/auth/me` (`200 OK`) and enters Home.
   - If the backend returns `422` for missing display name, the name completion prompt works and completes sign-in.
5. Reply with confirmation once steps 1–3 above are complete so `v1.1.1` can be tagged and published.
