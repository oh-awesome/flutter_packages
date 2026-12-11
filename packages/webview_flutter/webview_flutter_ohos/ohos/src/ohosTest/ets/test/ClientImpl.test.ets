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

// Unit tests for WebViewClientImpl: shouldOverrideUrlLoading must return
// `request.isMainFrame() && returnValueForShouldOverrideUrlLoading` to match
// the Android implementation (WebViewClientProxyApi#shouldOverrideUrlLoading),
// because an overridden URL is passed to `loadUrl`, which cannot load a
// subframe. Events are verified through the MockBinaryMessenger.

import { describe, it, expect } from '@ohos/hypium';
import { InstanceManager } from '../../../main/ets/io.flutter.plugins/webview_flutter/InstanceManager';
import {
  WebViewClientFlutterApiImpl
} from '../../../main/ets/io.flutter.plugins/webview_flutter/WebViewClientFlutterApiImpl';
import {
  WebViewClientHostApiImpl,
  WebViewClientCreator,
  WebViewClientImpl
} from '../../../main/ets/io.flutter.plugins/webview_flutter/WebViewClientHostApiImpl';
import { MockBinaryMessenger } from '../testmock/MockBinaryMessenger';
import { FakeWebResourceRequest } from '../testmock/MockInstances';
import { FakeWebViewPlatformView } from '../testmock/MockViews';

const CHANNEL_PREFIX: string = 'dev.flutter.pigeon.webview_flutter_ohos.';

function newManager(): InstanceManager {
  return new InstanceManager({
    onFinalize: (identifier: number): void => {
    }
  });
}

export default function clientImplTest() {
  describe('ClientImplTest', () => {
    // ---------- WebViewClientImpl.shouldOverrideUrlLoading ----------
    it('webViewClientShouldOverrideUrlLoadingUsesSynchronousReturnValue', 0, () => {
      const messenger: MockBinaryMessenger = new MockBinaryMessenger();
      const manager: InstanceManager = newManager();
      const client: WebViewClientImpl =
        new WebViewClientImpl(new WebViewClientFlutterApiImpl(messenger, manager));
      manager.addHostCreatedInstance(client);
      const view: FakeWebViewPlatformView = new FakeWebViewPlatformView(messenger, manager);
      const request: WebResourceRequest = new FakeWebResourceRequest() as Object as WebResourceRequest;
      expect(client.shouldOverrideUrlLoading(view, request)).assertFalse();
      client.setReturnValueForShouldOverrideUrlLoading(true);
      expect(client.shouldOverrideUrlLoading(view, request)).assertTrue();
      expect(messenger.hasSentTo(CHANNEL_PREFIX + 'WebViewClientFlutterApi.requestLoading')).assertTrue();
    })

    it('webViewClientShouldOverrideUrlLoadingSubFrameIsNeverIntercepted', 0, () => {
      const messenger: MockBinaryMessenger = new MockBinaryMessenger();
      const manager: InstanceManager = newManager();
      const client: WebViewClientImpl =
        new WebViewClientImpl(new WebViewClientFlutterApiImpl(messenger, manager));
      manager.addHostCreatedInstance(client);
      const view: FakeWebViewPlatformView = new FakeWebViewPlatformView(messenger, manager);
      const request: FakeWebResourceRequest = new FakeWebResourceRequest();
      request.mainFrame = false;
      // A subframe navigation can never be intercepted, even when the
      // synchronous return value says the WebView should abort loading.
      client.setReturnValueForShouldOverrideUrlLoading(true);
      expect(client.shouldOverrideUrlLoading(
        view, request as Object as WebResourceRequest
      )).assertFalse();
      // The request is still forwarded to Dart via requestLoading.
      expect(messenger.hasSentTo(CHANNEL_PREFIX + 'WebViewClientFlutterApi.requestLoading')).assertTrue();
    })

    // ---------- WebViewClientHostApiImpl ----------
    it('webViewClientHostApiSetSynchronousReturnValueApplies', 0, () => {
      const messenger: MockBinaryMessenger = new MockBinaryMessenger();
      const manager: InstanceManager = newManager();
      const api: WebViewClientHostApiImpl = new WebViewClientHostApiImpl(
        manager, new WebViewClientCreator(), new WebViewClientFlutterApiImpl(messenger, manager)
      );
      api.create(12);
      api.setSynchronousReturnValueForShouldOverrideUrlLoading(12, true);
      const client: WebViewClientImpl = manager.getInstance(12) as Object as WebViewClientImpl;
      const view: FakeWebViewPlatformView = new FakeWebViewPlatformView(messenger, manager);
      expect(client.shouldOverrideUrlLoading(
        view, new FakeWebResourceRequest() as Object as WebResourceRequest
      )).assertTrue();
    })
  })
}
