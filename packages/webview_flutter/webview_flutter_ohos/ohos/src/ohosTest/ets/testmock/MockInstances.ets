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

// Test helper: fake ArkWeb request/header objects. WebResourceRequest is an
// ambient (declare class) type from @ohos web.d.ts, so it cannot be
// implemented or extended; a plain class is passed with a double assertion.
// Header is an ambient interface and can be implemented directly.

/** HTTP Header fake (web global Header interface). */
export class FakeHeader implements Header {
  public headerKey: string = '';
  public headerValue: string = '';

  constructor(key: string, value: string) {
    this.headerKey = key;
    this.headerValue = value;
  }
}

/** Resource request fake; mainFrame is injectable to cover subframe cases. */
export class FakeWebResourceRequest {
  public requestUrl: string = 'about:blank';
  public mainFrame: boolean = true;
  public redirect: boolean = false;
  public requestGesture: boolean = true;
  public requestMethod: string = 'GET';
  public requestHeaders: Header[] = [];

  constructor() {
    this.requestHeaders.push(new FakeHeader('Accept', 'text/html'));
  }

  getRequestUrl(): string {
    return this.requestUrl;
  }

  isMainFrame(): boolean {
    return this.mainFrame;
  }

  isRedirect(): boolean {
    return this.redirect;
  }

  isRequestGesture(): boolean {
    return this.requestGesture;
  }

  getRequestMethod(): string {
    return this.requestMethod;
  }

  getRequestHeader(): Header[] {
    return this.requestHeaders;
  }
}
