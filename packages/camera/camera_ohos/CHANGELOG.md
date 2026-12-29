## camera-v0.12.0_1-ohos-1.0.1 - 2026.10

* **Added:**

  Unit tests covering the OHOS image stream format mapping for `1003` (`ImageFormatGroup.nv21`). ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  Unit tests covering the OHOS image stream format mapping for `2000` (`ImageFormatGroup.jpeg`). ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  Unit tests asserting legacy Android constants (`35`/`256`/`17`) fall through to `unknown`. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  

* **Changed:**

  Image stream format reporting now follows the actual `format` of the selected `previewProfile` instead of the `ImageReceiver` creation format. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  `_imageFormatGroupFromPlatformData` maps `1003` to `ImageFormatGroup.nv21`, matching the NV21 byte order confirmed on device. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  `_imageFormatGroupFromPlatformData` maps `2000` to `ImageFormatGroup.jpeg`. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  

* **Removed:**

  Legacy Android dead branch (`case 35` → `ImageFormatGroup.yuv420`) from the OHOS format mapping. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  Legacy Android dead branch (`case 256` → `ImageFormatGroup.jpeg`) from the OHOS format mapping. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  Legacy Android dead branch (`case 17` → `ImageFormatGroup.nv21`) from the OHOS format mapping. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  

* **Fixed:**

  `sensorExposureTime` no longer reports the sensor sensitivity value. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  Misleading fallback log message now reports the actual output format. ([#1765](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1765))  
  `stopImageStream` no longer unconditionally restarts the preview: a stop landing on an instance with no active image stream (e.g. a Dart-side subscription cancel reaching a freshly recreated instance after a background/foreground lifecycle recreate) is now a no-op, and during create/initialize/switch/dispose transitions the preview restart is skipped so it cannot race the in-flight `open()` (7400101 SERVICE_FATAL_ERROR) on the new instance. ([#1832](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1832))  
  `startImageStream` issued during a camera transition (create/initialize/switch/dispose) is no longer executed against the half-initialized instance, which corrupted the camera service state and surfaced as 'GetSupportedOutputCapability parse error' / 'Session not config' dialogs; the request is deferred and re-evaluated once the transition settles, and dropped silently when its cameraId has gone stale (the Dart side re-subscribes under the new cameraId). ([#1832](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1832))  
  Rapid camera rebuilds (e.g. toggling the example's audio button repeatedly) no longer race the previous instance's asynchronous release: `create` now records the in-flight release promise, waits for it to settle (2 s timeout guard) plus a 300 ms grace period before instantiating the new instance -- the camera service tears the old session/device down asynchronously, so returning IPC alone does not clear the way for the next `open()` -- eliminating the device-level `CameraError`/'Session not config' dialogs caused by a new `open()` landing mid-release; on top of that, the example no longer pops a dialog for transient device-level `CameraError` codes and logs them instead, so a race that still slips through degrades to a log line instead of blocking the user.  
  Dart-side `initializeCamera` no longer risks a double `completeError` (StateError) on the failure path: the native side sends the cameraError event before replying result.error, so the PlatformException handler now checks whether the completer was already completed.  
  Fixed locked-capture-orientation photos being rotated 90 degrees: `getPhotoRotation` expects a pure UI-relative degree (the system compensates the camera lens angle internally), so the locked path now maps the locked orientation directly (portraitUp=0/landscapeLeft=90/portraitDown=180/landscapeRight=270) instead of re-adding the sensor orientation.
  `setFrameRate` log clarified when the requested fps is clamped: a WARN reports the requested fps, the active frame rate range and the value actually set, while a request within the active range reports the set value at INFO. ([#1932](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1932))  

## 0.10.8+8

* Adds pub topics to package metadata.

## 0.10.8+7

* Fixes video record crash on Android versions lower than 12.
* Updates minimum supported SDK version to Flutter 3.7/Dart 2.19.

## 0.10.8+6

* Migrates `styleFrom` usage in examples off of deprecated `primary` and `onPrimary` parameters.

## 0.10.8+5

* Provides a default exposure point if null.

## 0.10.8+4

* Adjusts SDK checks for better testability.

## 0.10.8+3

* Fixes unawaited_futures violations.
* Removes duplicate line in `MediaRecorderBuilder.java`.
* Adds support for concurrently capturing images and image streaming/recording.

## 0.10.8+2

* Removes obsolete null checks on non-nullable values.

## 0.10.8+1

* Fixes lint errors.
* Updates minimum supported SDK version to Flutter 3.3/Dart 2.18.

## 0.10.8

* Updates gradle, AGP and fixes some lint errors.

## 0.10.7

* Adds support for NV21 as a new streaming format in Android which includes correct handling of
  image padding when present.

## 0.10.6+2

* Fixes compatibility with AGP versions older than 4.2.

## 0.10.6+1

* Adds a namespace for compatibility with AGP 8.0.

## 0.10.6

* Fixes Java warnings.

## 0.10.5

* Allows camera to be switched while video recording.

## 0.10.4+3

* Clarifies explanation of endorsement in README.

## 0.10.4+2

* Aligns Dart and Flutter SDK constraints.
* Updates compileSdkVersion to 33.
* Fixes false positive for CamcorderProfile deprecation warning
  that was already fixed.
* Changes the severity of `javac` warnings so that they are treated as errors and fixes the violations.

## 0.10.4+1

* Updates links for the merge of flutter/plugins into flutter/packages.

## 0.10.4

* Temporarily fixes issue with requested video profiles being null by falling back to deprecated behavior in that case.

## 0.10.3

* Adds back use of Optional type.
* Updates minimum Flutter version to 3.0.

## 0.10.2+3

* Updates code for stricter lint checks.

## 0.10.2+2

* Fixes zoom computation for virtual cameras hiding physical cameras in Android 11+.
* Removes the unused CameraZoom class from the codebase.

## 0.10.2+1

* Updates code for stricter lint checks.

## 0.10.2

* Remove usage of deprecated quiver Optional type.

## 0.10.1

* Implements an option to also stream when recording a video.

## 0.10.0+5

* Fixes `ArrayIndexOutOfBoundsException` when the permission request is interrupted.

## 0.10.0+4

* Upgrades `androidx.annotation` version to 1.5.0.

## 0.10.0+3

* Updates code for `no_leading_underscores_for_local_identifiers` lint.

## 0.10.0+2

* Removes call to `join` on the camera's background `HandlerThread`.
* Updates minimum Flutter version to 2.10.

## 0.10.0+1

* Fixes avoid_redundant_argument_values lint warnings and minor typos.

## 0.10.0

* **Breaking Change** Updates Android camera access permission error codes to be consistent with other platforms. If your app still handles the legacy `cameraPermission` exception, please update it to handle the new permission exception codes that are noted in the README.
* Ignores missing return warnings in preparation for [upcoming analysis changes](https://github.com/flutter/flutter/issues/105750).

## 0.9.8+3

* Skips duplicate calls to stop background thread and removes unnecessary closings of camera capture sessions on Android.

## 0.9.8+2

* Fixes exception in registerWith caused by the switch to an in-package method channel.

## 0.9.8+1

* Ignores deprecation warnings for upcoming styleFrom button API changes.

## 0.9.8

* Switches to internal method channel implementation.

## 0.9.7+1

* Splits from `camera` as a federated implementation.
