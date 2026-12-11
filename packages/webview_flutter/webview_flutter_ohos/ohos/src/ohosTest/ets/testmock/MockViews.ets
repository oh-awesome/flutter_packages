/*
 * Copyright (C) 2026 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 *
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// Test helper: view fakes. FakeWebViewPlatformView extends the real
// WebViewPlatformView so it can be registered in the InstanceManager; the
// super constructor creates an ArkWeb controller handle, so this fake only
// works in the ohosTest (device/emulator) environment.

import { BinaryMessenger } from '@ohos/flutter_ohos/src/main/ets/plugin/common/BinaryMessenger';
import { InstanceManager } from '../../../main/ets/io.flutter.plugins/webview_flutter/InstanceManager';
import {
  WebViewPlatformView
} from '../../../main/ets/io.flutter.plugins/webview_flutter/WebViewHostApiImpl';

export class FakeWebViewPlatformView extends WebViewPlatformView {
  constructor(binaryMessenger: BinaryMessenger, instanceManager: InstanceManager) {
    super(binaryMessenger, instanceManager);
  }
}
