## url_launcher_v6.3.0-ohos-1.0.3-2026.12

- Fixed the issue that `launchUrl` failed with `PlatformException(channel-error)` in a sub engine not attached to a `FlutterAbility`. The fix registers the Pigeon channels in `onAttachedToEngine` and resolves the `UIAbilityContext` needed by `startAbility()` at launch time (the engine's own Ability first, otherwise the most recently attached one; `NO_ACTIVITY` if none is available) ([#1908](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1908)).
