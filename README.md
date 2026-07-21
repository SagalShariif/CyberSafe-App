# cybersafe

A Flutter project for CyberSafe.

## Firebase Storage setup (required for image/video uploads)

Upload failures with `object-not-found` / HTTP 404 at **upload start** (`beginResumableUpload`) mean the Storage bucket is missing or misconfigured — not a permissions or download-URL issue.

### 1. Enable Storage in Firebase Console

1. Open [Firebase Console](https://console.firebase.google.com/) → project **detecting-32942**
2. Go to **Build → Storage**
3. Click **Get started** if Storage is not enabled yet
4. Note the bucket name shown (e.g. `detecting-32942.firebasestorage.app` or `detecting-32942.appspot.com`)

### 2. Deploy storage rules

From the project root:

```bash
firebase deploy --only storage
```

Rules are defined in `storage.rules` (authenticated users can write to `posts/{userId}/...`).

### 3. Verify bucket name matches config

These files must use the **same** bucket name as shown in Firebase Console:

| File | Field |
|------|-------|
| `lib/firebase_options.dart` | `storageBucket` |
| `android/app/google-services.json` | `project_info.storage_bucket` |

Current configured bucket: **`detecting-32942.firebasestorage.app`**

The app automatically retries with the legacy bucket **`detecting-32942.appspot.com`** if the configured bucket returns 404 at upload start.

### 4. App Check (development)

If you see `No AppCheckProvider installed` in logs, that warning alone does not cause 404. However, if **App Check enforcement** is enabled for Storage in the Console, uploads may fail with `permission-denied` (not 404). For development, either:

- Disable enforcement for Storage under **App Check → APIs → Cloud Storage**, or
- Add the `firebase_app_check` package and register a debug provider

### 5. Verify Storage API in Google Cloud

In [Google Cloud Console](https://console.cloud.google.com/) → **APIs & Services → Enabled APIs**, confirm **Cloud Storage for Firebase API** (or **Firebase Storage API**) is enabled for project `detecting-32942`.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
