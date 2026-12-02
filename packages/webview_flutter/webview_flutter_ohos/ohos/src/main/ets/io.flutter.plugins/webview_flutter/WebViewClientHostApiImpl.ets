// Copyright (c) 2023 Hunan OpenValley Digital Industry Development Co., Ltd.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_ODID file.
// Based on WebViewClientHostApiImpl.java originally written by
// Copyright 2013 The Flutter Authors.

import { Reply, WebViewClientHostApi, HttpAuthHandler, SslErrorHandler } from './GeneratedOhosWebView';
import { InstanceManager } from './InstanceManager';
import { WebViewClientFlutterApiImpl } from './WebViewClientFlutterApiImpl';
import { WebViewPlatformView } from './WebViewHostApiImpl';
import Log from '@ohos/flutter_ohos/src/main/ets/util/Log';

const TAG: string = 'WebViewClientHostApiImpl';

// Values of `web_webview.NavigationThrottleAction` (API 26.1+).
// Declared as constants instead of enum references so this file compiles
// against SDK typings that don't declare the NavigationThrottle API.
/** NavigationThrottleAction.PROCEED. */
export const NAVIGATION_THROTTLE_ACTION_PROCEED: number = 0;
/** NavigationThrottleAction.CANCEL. */
export const NAVIGATION_THROTTLE_ACTION_CANCEL: number = 1;
/** NavigationThrottleAction.DEFER. */
export const NAVIGATION_THROTTLE_ACTION_DEFER: number = 2;

// Value of `web_webview.PageTransition.FORWARD_BACK` (API 26.1+), the
// qualifier flag of `NavigationInfo.pageTransition` marking back/forward
// history navigations. iOS does not consult
// `decidePolicyForNavigationAction` for history navigations, so they are
// skipped to match its behavior.
/** PageTransition.FORWARD_BACK qualifier flag. */
export const PAGE_TRANSITION_FORWARD_BACK: number = 0x01000000;

// Structural subsets of `web_webview.NavigationInfo` /
// `web_webview.DeferThrottleCallback` (API 26.1+). Declared locally, instead
// of importing the `web_webview` types, so this file compiles against SDK
// typings that don't declare the NavigationThrottle API; the real ArkWeb
// objects satisfy them structurally at runtime. Fields are optional so the
// phase-dependent field availability documented for `NavigationInfo` (e.g.
// `requestMethod` is only guaranteed in `willStartRequest`) is represented.
/** Structural subset of `web_webview.NavigationInfo` fields used here. */
export interface ThrottleNavigationInfo {
  url?: string;
  isMainFrame?: boolean;
  isRedirect?: boolean;
  hasUserGesture?: boolean;
  requestMethod?: string;
  pageTransition?: number;
}

/** Structural type of `web_webview.DeferThrottleCallback`. */
export interface ThrottleDeferCallback {
  proceed(): void;
  cancel(): void;
}

export interface WebViewClient {
  onPageStarted(view: WebViewPlatformView, url: string): void;

  onPageFinished(view: WebViewPlatformView, url: string): void;

  onReceivedError(view: WebViewPlatformView, request: WebResourceRequest, error: WebResourceError): void;

  onReceivedHttpError(view: WebViewPlatformView, request: WebResourceRequest, response: WebResourceResponse): void;

  shouldOverrideUrlLoading(view: WebViewPlatformView, request: WebResourceRequest): boolean;

  /**
   * NavigationThrottle-based (API 26.1+) replacement of
   * [shouldOverrideUrlLoading], backed by
   * `WebviewController.setNavigationThrottle`.
   *
   * `navigationInfo` is a `web_webview.NavigationInfo` (typed as the local
   * structural [ThrottleNavigationInfo] to stay compatible with compile SDKs
   * that don't declare the NavigationThrottle API). Returns:
   * - [NAVIGATION_THROTTLE_ACTION_DEFER] when the Dart side is consulted; the
   *   decision is then delivered by calling `proceed()`/`cancel()` on
   *   `deferThrottleCallback` (a `web_webview.DeferThrottleCallback`, typed
   *   as the local structural [ThrottleDeferCallback]).
   * - [NAVIGATION_THROTTLE_ACTION_PROCEED] when no decision is required.
   */
  shouldOverrideUrlLoadingThrottled(
    view: WebViewPlatformView,
    navigationInfo: ThrottleNavigationInfo,
    deferThrottleCallback: ThrottleDeferCallback
  ): number;

  doUpdateVisitedHistory(view: WebViewPlatformView, url: string, isReload: boolean): void;
  
  onReceivedHttpAuthRequest(
    view: WebViewPlatformView,
    handler: HttpAuthHandler,
    host: string,
    realm: string
  ): void;

  onReceivedSslError(
    view: WebViewPlatformView,
    handler: SslErrorHandler,
    url: string,
    certificate: string,
    description: string,
  ): void;
}

export class WebViewClientImpl implements WebViewClient {
  private flutterApi: WebViewClientFlutterApiImpl;
  private returnValueForShouldOverrideUrlLoading: boolean = false;
  private emptyReply: Reply<void> = {
    reply: (reply) => {
    }
  }

  constructor(flutterApi: WebViewClientFlutterApiImpl) {
    this.flutterApi = flutterApi;
  }

  onPageStarted(view: WebViewPlatformView, url: string) {
    this.flutterApi.onPageStartedImpl(this, view, url, this.emptyReply);
  }

  onPageFinished(view: WebViewPlatformView, url: string) {
    this.flutterApi.onPageFinishedImpl(this, view, url, this.emptyReply);
  }

  onReceivedError(view: WebViewPlatformView, request: WebResourceRequest, error: WebResourceError) {
    this.flutterApi.onReceivedRequestErrorImpl(this, view, request, error, this.emptyReply);
  }

  onReceivedHttpError(view: WebViewPlatformView, request: WebResourceRequest, response: WebResourceResponse) {
    this.flutterApi.onReceivedHttpErrorImpl(this, view, request, response, this.emptyReply);
  }

  shouldOverrideUrlLoading(view: WebViewPlatformView, request: WebResourceRequest): boolean {
    this.flutterApi.requestLoadingImpl(this, view, request, this.emptyReply);
    // The client is only allowed to stop navigations that target the main frame because
    // overridden URLs are passed to `loadUrl` and `loadUrl` cannot load a subframe.
    return request.isMainFrame() && this.returnValueForShouldOverrideUrlLoading;
  }

  shouldOverrideUrlLoadingThrottled(
    view: WebViewPlatformView,
    navigationInfo: ThrottleNavigationInfo,
    deferThrottleCallback: ThrottleDeferCallback
  ): number {
    if (!this.returnValueForShouldOverrideUrlLoading) {
      // The Dart side has not registered `onNavigationRequest`; continue the
      // navigation without consulting it.
      return NAVIGATION_THROTTLE_ACTION_PROCEED;
    }
    this.flutterApi.requestLoadingWithDecisionImpl(
      this,
      view,
      WebViewClientFlutterApiImpl.createWebResourceRequestDataFromNavigationInfo(navigationInfo),
      {
        reply: (allow: boolean | null) => {
          // Use-after-release guard: the DEFER decision is asynchronous, so
          // the view (and with it the deferred navigation) may already have
          // been released by the time the Dart reply arrives. There is no
          // navigation left to resume or cancel; drop the decision instead
          // of calling into the destroyed Web component.
          if (view.isReleased()) {
            return;
          }
          try {
            if (allow === true) {
              deferThrottleCallback.proceed();
            } else {
              // Includes the `null` reply (e.g. channel error); match iOS,
              // which cancels the navigation when the decision fails.
              deferThrottleCallback.cancel();
            }
          } catch (err) {
            // Defensive only: the deferred navigation may already be gone
            // even though the view is still alive (e.g. torn down by
            // ArkWeb); a late decision must not crash the app.
            Log.e(TAG, 'deferThrottleCallback err = ' + err);
          }
        }
      }
    );
    return NAVIGATION_THROTTLE_ACTION_DEFER;
  }

  doUpdateVisitedHistory(view: WebViewPlatformView, url: string, isReload: boolean) {
    this.flutterApi.doUpdateVisitedHistoryImpl(this, view, url, isReload, this.emptyReply);
  }

  onReceivedHttpAuthRequest(
    view: WebViewPlatformView,
    handler: HttpAuthHandler,
    host: string,
    realm: string) {
  this.flutterApi.onReceivedHttpAuthRequestImpl(this, view, handler, host, realm, this.emptyReply);
}

  onReceivedSslError(
    view: WebViewPlatformView,
    handler: SslErrorHandler,
    url: string,
    certificate: string,
    description: string,
  ): void {
    this.flutterApi.onReceivedSslErrorImpl(this, view, handler, url, certificate, description, this.emptyReply);
  }

  setReturnValueForShouldOverrideUrlLoading(value: boolean) {
    this.returnValueForShouldOverrideUrlLoading = value;
  }
}

export class WebViewClientCreator {
  createWebViewClient(flutterApi: WebViewClientFlutterApiImpl): WebViewClient {
    return new WebViewClientImpl(flutterApi);
  }
}

export class WebViewClientHostApiImpl extends WebViewClientHostApi {
  private instanceManager: InstanceManager;
  private webViewClientCreator: WebViewClientCreator;
  private flutterApi: WebViewClientFlutterApiImpl;

  constructor(
    instanceManager: InstanceManager,
    webViewClientCreator: WebViewClientCreator,
    flutterApi: WebViewClientFlutterApiImpl
  ) {
    super();
    this.instanceManager = instanceManager;
    this.webViewClientCreator = webViewClientCreator;
    this.flutterApi = flutterApi;
  }

  create(instanceId: number) {
    const webViewClient: WebViewClient = this.webViewClientCreator.createWebViewClient(this.flutterApi);
    this.instanceManager.addDartCreatedInstance(webViewClient, instanceId);
  }

  setSynchronousReturnValueForShouldOverrideUrlLoading(instanceId: number, value: boolean) {
    const webViewClient: WebViewClient = this.instanceManager.getInstance(instanceId);
    if (webViewClient instanceof WebViewClientImpl) {
      webViewClient.setReturnValueForShouldOverrideUrlLoading(value);
    } else {
      throw new Error("This WebViewClient doesn't support setting the returnValueForShouldOverrideUrlLoading.");
    }
  }
}