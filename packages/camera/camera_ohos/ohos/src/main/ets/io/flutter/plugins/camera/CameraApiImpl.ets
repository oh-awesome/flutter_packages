/*
 * Copyright (c) 2025 Hunan OpenValley Digital Industry Development Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *  http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import { BinaryMessenger, MethodResult } from '@ohos/flutter_ohos';
import MethodChannel, { MethodResult as FlutterMethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import Any from '@ohos/flutter_ohos/src/main/ets/plugin/common/Any';
import { CameraApi, PlatformCameraDescription, PlatformCameraLensDirection, PlatformMediaSettings, PlatformImageFormatGroup, PlatformDeviceOrientation, PlatformFlashMode, PlatformExposureMode, PlatformFocusMode, PlatformPoint, Result, CameraEventApi,
  PlatformVideoStabilizationMode, PlatformImageFileFormat,
  FlutterError } from './Messages';
import { CameraUtils } from './CameraUtils';
import { FlashMode } from './features/flash/FlashMode';
import { ExposureMode } from './features/exposurelock/ExposureMode';
import { FocusMode } from './features/autofocus/FocusMode';
import { Point } from './features/Point';
import { Camera } from './Camera';
import { CameraPermissions } from './CameraPermissions';
import { DartMessenger } from './DartMessenger';
import { CameraProperties } from './CameraProperties';
import { CameraPropertiesImpl } from './CameraPropertiesImpl';
import { CameraFeatureFactoryImpl } from './features/CameraFeatureFactoryImpl';
import { ResolutionPreset, ResolutionPreset_valueOf } from './types/ResolutionPreset';
import { DeviceOrientation } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/systemchannels/PlatformChannel';
import { EventChannel, Log, TextureRegistry } from '@ohos/flutter_ohos';
import { SurfaceTextureEntry } from '@ohos/flutter_ohos/src/main/ets/view/TextureRegistry';
import { HashMap } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import camera from '@ohos.multimedia.camera';
import UIAbility from '@ohos.app.ability.UIAbility';
import common from '@ohos.app.ability.common';

const TAG: string = "CameraApiImpl";

const enum STATUS {
  DEFAULT,
  CREATE_ING,
  INITIALIZE_ING,
}

enum CAMERA {
  Back = 'back',
  Front = 'front',
  External = 'external',
}

// 定义参数对象接口
interface InitializeParams {
  imageFormatGroup: PlatformImageFormatGroup;
}

interface OrientationParams {
  orientation: string;
}

interface FlashModeParams {
  mode: string;
}

interface ExposureModeParams {
  mode: string;
}

interface ExposurePointParams {
  x: number;
  y: number;
}

interface VideoRecordingParams {
  enableStream: boolean;
}

interface ZoomParams {
  zoom: number;
}

interface ExposureOffsetParams {
  offset: number;
}

interface FocusModeParams {
  mode: string;
}

interface FocusPointParams {
  x?: number;
  y?: number;
  reset?: boolean;
}

interface CameraNameParams {
  cameraName: string;
}

interface DisposeParams {
  cameraId: number;
}

// 定义接口来解决类型问题
interface CallArgument {
  argument(key: string): string | number | boolean | null;
}

interface ResultCallback {
  success(cameraId: number): void;
  error(errorCode: string, errorMessage: string, errorDetails: Object): void;
}

interface ExceptionResultCallback {
  error(errorCode: string, errorMessage: string, errorDetails: Object): void;
}
// Add MethodResult interface for object literals
// Rename to avoid conflict with imported MethodResult
interface CameraMethodResult {
  success: (value: Any) => void;
  error: (errorCode: string, errorMessage: string, errorDetails: Any) => void;
  notImplemented: () => void;
}

export class CameraApiImpl extends CameraApi {
  private currentFps = 30;
  private currentVideoBitrate = 100000000;
  private currentAudioBitrate = 48000;

  getMinExposureOffset(): number {
    try {
      if (this.camera == null) {
        return 0.0;
      }
      return this.camera!.getMinExposureOffset();
    } catch (error) {
      console.error('getMinExposureOffset error:', error);
      return 0.0;
    }
  }

  getMaxExposureOffset(): number {
    try {
      if (this.camera == null) {
        return 0.0;
      }
      return this.camera!.getMaxExposureOffset();
    } catch (error) {
      console.error('getMaxExposureOffset error:', error);
      return 0.0;
    }
  }

  getExposureOffsetStepSize(): number {
    try {
      if (this.camera == null) {
        return 0.0;
      }
      return this.camera!.getExposureOffsetStepSize();
    } catch (error) {
      console.error('getExposureOffsetStepSize error:', error);
      return 0.0;
    }
  }
  // Fix method signature to match CameraApi interface
  pausePreview(): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('pausePreview success');
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error(`pausePreview error: ${errorCode}: ${errorMessage}`);
        },
        notImplemented: () => {
          console.error('pausePreview not implemented');
        }
      };
      this.camera!.pausePreview(methodResult);
    } catch (error) {
      console.error('PAUSE_PREVIEW_ERROR: Failed to pause preview');
    }
  }

  // Fix method signature to match CameraApi interface
  resumePreview(): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('resumePreview success');
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error(`resumePreview error: ${errorCode}: ${errorMessage}`);
        },
        notImplemented: () => {
          console.error('resumePreview not implemented');
        }
      };
      this.camera!.resumePreview(methodResult);
    } catch (error) {
      console.error('RESUME_PREVIEW_ERROR: Failed to resume preview');
    }
  }
  // resumePreview(): void {
  //   throw new Error('Method not implemented.');
  // }
  getMaxZoomLevel(): number {
    try {
      if (this.camera == null) {
        return 1.0;
      }
      return this.camera!.getMaxZoomLevel();
    } catch (error) {
      console.error('getMaxZoomLevel error:', error);
      return 1.0;
    }
  }

  getMinZoomLevel(): number {
    try {
      if (this.camera == null) {
        return 1.0;
      }
      return this.camera!.getMinZoomLevel();
    } catch (error) {
      console.error('getMinZoomLevel error:', error);
      return 1.0;
    }
  }

  setFocusPoint(point: PlatformPoint | null, result: Result<void>): void {
    try {
      if (this.camera == null) {
        result.error(new Error('FOCUS_POINT_ERROR: Camera not initialized'));
        return;
      }
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('FOCUS_POINT_ERROR: Method not implemented'));
        }
      };
      if (point == null) {
        this.camera!.setFocusPoint(methodResult, new Point(null, null));
      } else {
        this.camera!.setFocusPoint(methodResult, new Point(point.getX(), point.getY()));
      }
    } catch (error) {
      result.error(new Error('FOCUS_POINT_ERROR: Failed to set focus point'));
    }
  }

  async setDescriptionWhileRecording(description: string): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      try {
        if (this.camera == null) {
          reject(new Error('Camera not initialized'));
          return;
        }
        const methodResult: CameraMethodResult = {
          success: (value: Any) => {
            console.log('setDescriptionWhileRecording success');
            resolve();
          },
          error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
            console.error(`setDescriptionWhileRecording error: ${errorCode}: ${errorMessage}`);
            reject(new Error(`${errorMessage}`));
          },
          notImplemented: () => {
            console.error('setDescriptionWhileRecording not implemented');
            reject(new Error('setDescriptionWhileRecording not implemented'));
          }
        };
        const cameraProperties: CameraProperties = new CameraPropertiesImpl(description, CameraUtils.getCameraManager(this.context));
        this.camera.setDescriptionWhileRecording(methodResult, cameraProperties);
      } catch (error) {
        console.error('DESCRIPTION_ERROR: Failed to set description while recording');
        reject(error);
      }
    });
  }
  private methodChannel: MethodChannel;
  private binaryMessenger: BinaryMessenger;
  private context: common.Context;
  private ability: UIAbility;
  private textureRegistry: TextureRegistry;
  private imageStreamChannel: EventChannel;

  // 从 MethodCallHandlerImpl 移植的属性
  private cameraPermissions: CameraPermissions;
  private camera: Camera | null = null;
  private flutterTexture: SurfaceTextureEntry | null = null;
  private textureId: number = -1;
  private curStatus: STATUS = STATUS.DEFAULT;
  // The in-flight release of the previous camera instance started by create. Rebuilding (open) must
  // wait for this to settle: a new open racing the still-running release leaves stale session/output
  // state at the camera service and surfaces as device OnError (7400103 'Session not config') on the
  // open chain when the rebuild lands mid-release (rapid toggles of the example's audio toggle).
  private pendingRelease: Promise<void> | null = null;
  private currentImageFormat: string = 'jpeg';
  private currentResolutionPreset: ResolutionPreset = ResolutionPreset.medium;
  private currentEnableAudio: boolean = false;
  private cameraIdPositionMap: Map<string, camera.CameraPosition> = new Map();
  private isSwitchingCamera: boolean = false;

  // Pending startImageStream deferred during a camera transition (create/initialize/switch/dispose).
  // Holds the arrival-time textureId (the Dart cameraId): when the transition exits, the request is
  // executed only if that id still matches the current textureId, otherwise dropped silently —
  // the Dart side re-subscribes under the new cameraId and re-issues startImageStream itself.
  // Single slot (newest wins); cleared by stopImageStream (subscription gone), when the instance
  // is released, and when the initialize open fails.
  private pendingStartImageStream: number | null = null;

  private _disposeTimerId: number = -1;
  private static readonly DISPOSE_GRACE_MS: number = 800;

  constructor(ability: UIAbility, binaryMessenger: BinaryMessenger, textureRegistry: TextureRegistry) {
    super();
    this.ability = ability;
    this.context = ability.context;
    this.binaryMessenger = binaryMessenger;
    this.textureRegistry = textureRegistry;
    this.methodChannel = new MethodChannel(binaryMessenger, 'plugins.flutter.io/camera_ohos');
    this.imageStreamChannel = new EventChannel(binaryMessenger, 'plugins.flutter.io/camera_ohos/imageStream');
    this.cameraPermissions = new CameraPermissions();

    // 确保状态正确初始化
    this.curStatus = STATUS.DEFAULT;
    this.textureId = -1;
    this.camera = null;
    this.flutterTexture = null;
  }

  // 添加正确的 create 方法实现以匹配 CameraApi 接口
  // 在 create 方法中增强错误处理
  create(cameraName: string, mediaSettings: PlatformMediaSettings, result: Result<number>): void {
    try {
      this._cancelPendingDispose();

      console.log('mediaSettings:', JSON.stringify(mediaSettings));

      if (this.curStatus != STATUS.DEFAULT) {
        result.success(-1);
        return;
      }
      this.curStatus = STATUS.CREATE_ING;

      if (this.camera) {
        // Record the in-flight release so the rebuild below waits for it (see pendingRelease):
        // an unawaited release races the new instance's open at the camera service. Adapted
        // resolution: this branch releases via releaseCamera() (lightweight) instead of the
        // dev-branch dispose() path; the serialization mechanism is adopted as-is.
        this.pendingRelease = this.camera.releaseCamera().catch((e: Error): void => Log.e(TAG, 'create: releaseCamera of old camera failed: ' + e.message));
      }
      if (this.textureId > -1) {
        this.unregisterTexture(this.textureId);
      }

      // 检查权限
      this.cameraPermissions.requestPermissions(
        this.context,
        mediaSettings.getEnableAudio(),
        async (errCode: string | null, errDesc: string | null) => {

          if (errCode == null) {
            try {
              // Serialize the rebuild behind the previous instance's release (see pendingRelease).
              // Timeout guard: a wedged release must not block the rebuild forever.
              if (this.pendingRelease != null) {
                try {
                  await Promise.race([
                    this.pendingRelease,
                    new Promise<void>((resolve: () => void) => setTimeout(resolve, 2000)),
                  ]);
                } catch (e) {
                  Log.e(TAG, 'create: waiting for the previous release failed: ' + (e as Error).message);
                }
                this.pendingRelease = null;
                // Grace period after the release promise settles: the camera service tears the
                // old session/device down asynchronously, so the client-side IPC returning does
                // NOT mean the service-side resources have landed. Reopening inside that window
                // surfaces as device OnError (7400103 'Session not config'). A short fixed delay
                // keeps the new open clear of the teardown; it only applies when an actual
                // release happened, so first-time create stays immediate.
                await new Promise<void>((resolve: () => void) => setTimeout(resolve, 300));
              }
              this.registerCameraTexture();


              // 创建相机实例
              class CallArgumentImpl implements CallArgument {
                argument(key: string): string | number | boolean | null {
                  switch (key) {
                    case 'cameraName': return cameraName;
                    case 'resolutionPreset': return mediaSettings.getResolutionPreset();
                    case 'fps': return mediaSettings.getFps();
                    case 'videoBitrate': return mediaSettings.getVideoBitrate();
                    case 'audioBitrate': return mediaSettings.getAudioBitrate();
                    case 'enableAudio': return mediaSettings.getEnableAudio();
                    default: return null;
                  }
                }
              }
              const call: CallArgument = new CallArgumentImpl();



              this.instantiateCamera(call, result);
            } catch (e) {

              this.curStatus = STATUS.DEFAULT;
              result.error(new Error(`CREATE_ERROR: ${(e as Error).message}`));
            }
          } else {

            // The rebuild is aborted; drop the recorded release reference (the release itself
            // already ran, so an already-settled promise reference is just stale state).
            this.pendingRelease = null;
            this.curStatus = STATUS.DEFAULT;
            result.error(new Error(`${errCode}: ${errDesc}`));
          }
        }
      );
    } catch (error) {

      this.curStatus = STATUS.DEFAULT;
      result.error(new Error(`CREATE_ERROR: ${(error as Error).message}`));
    }
  }


  getAvailableCameras(): PlatformCameraDescription[] {
    try {
      try {
        const cameraManager = CameraUtils.getCameraManager(this.context);
        const devices = cameraManager.getSupportedCameras();
        for (const d of devices) {
          this.cameraIdPositionMap.set(d.cameraId, d.cameraPosition);
        }
      } catch (e) {
        Log.w(TAG, 'getAvailableCameras: failed to update cameraIdPositionMap: ' + e.message);
      }
      const cameras = CameraUtils.getAvailableCameras(this.context);
      return cameras.map(cameraMap => {
        const name = cameraMap.get('name') as string || '';
        const lensFacing = cameraMap.get('lensFacing')
        let lensDirection:PlatformCameraLensDirection = PlatformCameraLensDirection.back
        if (lensFacing === CAMERA.Back) {
          lensDirection = PlatformCameraLensDirection.back;
        } else if (lensFacing === CAMERA.Front) {
          lensDirection = PlatformCameraLensDirection.front;
        } else if (lensFacing === CAMERA.External) {
          lensDirection = PlatformCameraLensDirection.external;
        }
        const sensorOrientation = cameraMap.get('sensorOrientation') as number || 0;

        return new PlatformCameraDescription(name, lensDirection, sensorOrientation);
      });
    } catch (error) {
      console.error('getAvailableCameras error:', error);
      return [];
    }
  }

  private resolveCurrentCameraId(requestedCameraId: string): string {
    let currentDevices: camera.CameraDevice[] = [];
    try {
      const cameraManager = CameraUtils.getCameraManager(this.context);
      currentDevices = cameraManager.getSupportedCameras();
    } catch (e) {
      Log.w(TAG, 'resolveCurrentCameraId: getSupportedCameras failed: ' + e.message);
      return requestedCameraId;
    }
    if (currentDevices.some((d: camera.CameraDevice) => d.cameraId === requestedCameraId)) {
      return requestedCameraId;
    }
    const desiredPosition = this.cameraIdPositionMap.get(requestedCameraId);
    if (desiredPosition === undefined) {
      Log.w(TAG, `resolveCurrentCameraId: unknown camera ID '${requestedCameraId}', using as-is`);
      return requestedCameraId;
    }
    const matchingDevice = currentDevices.find((d: camera.CameraDevice) => d.cameraPosition === desiredPosition);
    if (matchingDevice) {
      Log.i(TAG, `resolveCurrentCameraId: resolved stale ID '${requestedCameraId}' (position=${desiredPosition}) → '${matchingDevice.cameraId}'`);
      return matchingDevice.cameraId;
    }
    Log.w(TAG, `resolveCurrentCameraId: no camera found for position ${desiredPosition}, using original ID '${requestedCameraId}'`);
    return requestedCameraId;
  }

  // 在 initialize 方法中增强错误处理
  async initialize(imageFormat: PlatformImageFormatGroup): Promise<void> {
    this._cancelPendingDispose();

    this.curStatus = STATUS.INITIALIZE_ING;
    if (this.camera != null) {
      try {
        const imageFormatString = PlatformImageFormatGroup[imageFormat];
        this.currentImageFormat = imageFormatString;
        await this.camera.open(imageFormatString);
        this.curStatus = STATUS.DEFAULT;
        // Transition exit: run a pending deferred startImageStream now that the instance has
        // settled. The failure path below drops the request instead (context invalidated).
        this._evaluatePendingStartImageStream();
      } catch (e) {
        Log.e(TAG, 'initialize failed: ' + e.message);
        this.curStatus = STATUS.DEFAULT;
        // The open failed: the deferred request context is invalidated, drop it so it cannot
        // fire against the closed instance in a later lifecycle.
        if (this.pendingStartImageStream != null) {
          this.pendingStartImageStream = null;
          Log.d(TAG, 'initialize: dropped pending startImageStream after open failure');
        }
        // 先发送错误事件到 Dart 层（此时 dartMessenger 等资源仍可用）
        const cameraEventApi = new CameraEventApi(this.binaryMessenger, this.camera.dartMessenger.getCameraIdSuffix());
        cameraEventApi.error(e.message, { reply: () => {} });
        // 再关闭相机释放资源（Camera.close 内部有 isClosed 守卫，重复调用安全，
        // 且 close 会发送 closed 事件，应在 error 事件之后到达 Dart 侧）
        try {
          await this.camera.close();
        } catch (closeError) {
          Log.e(TAG, 'close after initialize failed: ' + closeError.message);
        }
        throw new FlutterError('CameraError', e.message, '', '');
      }
    } else {
      this.curStatus = STATUS.DEFAULT;
      const cameraEventApi = new CameraEventApi(this.binaryMessenger, '');
      cameraEventApi.error("Camera not found. Please call the 'create' method before calling 'initialize'.", { reply: () => {} });
      throw new FlutterError('cameraNotFound',"Camera not found. Please call the 'create' method before calling 'initialize'.",'','');
    }
  }

  // 在 dispose 方法中改进错误处理
  async dispose(): Promise<void> {
    if (this._disposeTimerId !== -1) {
      Log.w(TAG, 'dispose: already pending, ignoring');
      return;
    }
    this._disposeTimerId = setTimeout((): void => {
      this._disposeTimerId = -1;
      this._doRealDispose();
    }, CameraApiImpl.DISPOSE_GRACE_MS);
    Log.w(TAG, `dispose: deferred ${CameraApiImpl.DISPOSE_GRACE_MS}ms (lifecycle jitter grace window)`);
  }

  private _cancelPendingDispose(): void {
    if (this._disposeTimerId !== -1) {
      clearTimeout(this._disposeTimerId);
      this._disposeTimerId = -1;
      Log.w(TAG, 'dispose: cancelled by initialize/create (resumed reinit)');
    }
  }

  async disposeImmediately(): Promise<void> {
    this._cancelPendingDispose();
    await this._doRealDispose();
  }

  private async _doRealDispose(): Promise<void> {
    const cam = this.camera;
    try {
      // 先停止相机
      if (cam) {
        try {
          await cam.close();
        } catch (closeError) {
          console.error(`Failed to close camera: ${closeError}`);
        }
        try {
          await cam.dispose();
        } catch (disposeError) {
          console.error(`Failed to dispose camera: ${disposeError}`);
        }
      }
      if (this.camera === cam) {
        this.camera = null;
        // A pending deferred startImageStream belongs to a subscription of the instance being
        // released (Dart cancels stream subscriptions on dispose); drop it so it cannot execute
        // after the instance is gone. A following create issues fresh requests under its new
        // cameraId.
        this.pendingStartImageStream = null;
        if (this.textureId > -1) {
          try {
            this.unregisterTexture(this.textureId);
          } catch (textureError) {
            console.error(`Failed to unregister texture: ${textureError}`);
          }
        }
      } else {
        Log.w(TAG, '_doRealDispose: camera replaced during await, keeping new camera');
      }
    } catch (error) {
      console.error(`DISPOSE_ERROR: ${(error as Error).message}`);
    }
  }

  lockCaptureOrientation(orientation: PlatformDeviceOrientation): void {
    try {
      const deviceOrientation = CameraUtils.deserializeDeviceOrientation(PlatformDeviceOrientation[orientation]);
      this.camera!.lockCaptureOrientation(deviceOrientation);
      console.log('lockCaptureOrientation success');
    } catch (error) {
      console.error('lockCaptureOrientation error:', error);
    }
  }

  unlockCaptureOrientation(): void {
    try {
      this.camera!.unlockCaptureOrientation();
      console.log('unlockCaptureOrientation success');
    } catch (error) {
      console.error('unlockCaptureOrientation error:', error);
    }
  }

  takePicture(result: Result<string>): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(value as string);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('TAKE_PICTURE_ERROR: Method not implemented'));
        }
      };
      this.camera!.takePicture(methodResult);
    } catch (error) {
      result.error(new Error('TAKE_PICTURE_ERROR: Failed to take picture'));
    }
  }

  startVideoRecording(enableStream: boolean): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('startVideoRecording success:', value);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error('startVideoRecording error:', errorCode, errorMessage);
        },
        notImplemented: () => {
          console.error('startVideoRecording not implemented');
        }
      };
      this.camera!.startVideoRecording(methodResult, enableStream ? this.imageStreamChannel : null);
    } catch (error) {
      console.error('startVideoRecording error:', error);
    }
  }

  stopVideoRecording(result: Result<string>): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('stopVideoRecording success:', value);
          result.success(value);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error('stopVideoRecording error:', errorCode, errorMessage);
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          console.error('stopVideoRecording not implemented');
          result.error(new Error('STOP_VIDEO_RECORDING_ERROR: Method not implemented'));
        }
      };
      this.camera!.stopVideoRecording(methodResult);
    } catch (error) {
      console.error('stopVideoRecording error:', error);
      result.error(new Error('STOP_VIDEO_RECORDING_ERROR: Failed to stop video recording'));
    }
  }

  pauseVideoRecording(): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('pauseVideoRecording success:', value);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error('pauseVideoRecording error:', errorCode, errorMessage);
        },
        notImplemented: () => {
          console.error('pauseVideoRecording not implemented');
        }
      };
      this.camera!.pauseVideoRecording(methodResult);
    } catch (error) {
      console.error('pauseVideoRecording error:', error);
    }
  }

  resumeVideoRecording(): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('resumeVideoRecording success:', value);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error('resumeVideoRecording error:', errorCode, errorMessage);
        },
        notImplemented: () => {
          console.error('resumeVideoRecording not implemented');
        }
      };
      this.camera!.resumeVideoRecording(methodResult);
    } catch (error) {
      console.error('resumeVideoRecording error:', error);
    }
  }

  startImageStream(): void {
    try {
      // Mid-transition (create/initialize/switch/dispose): defer instead of running or erroring.
      // Running here executes against a half-initialized instance and corrupts the camera service
      // state ('GetSupportedOutputCapability parse error' / 'Session not config' dialogs), and an
      // error reply would just surface as a new Dart-side dialog. Record a pending request,
      // evaluated when the transition exits (see _evaluatePendingStartImageStream). A DEFAULT-state
      // null camera keeps the existing catch-logged behavior below.
      if (this.curStatus != STATUS.DEFAULT || this.isSwitchingCamera) {
        this.pendingStartImageStream = this.textureId;
        Log.w(TAG, 'startImageStream: mid-transition, deferring (textureId=' + this.textureId + ')');
        return;
      }
      this.camera!.startPreviewWithImageStream(this.imageStreamChannel);
      console.log('startImageStream success');
    } catch (error) {
      console.error('startImageStream error:', error);
    }
  }

  stopImageStream(): void {
    try {
      // A stop (subscription cancel) arriving while a start is pending makes the pending start
      // obsolete: the subscription is gone, so the transition exit must not start a stream nobody
      // listens to. Cleared first so the cancel always wins.
      if (this.pendingStartImageStream != null) {
        this.pendingStartImageStream = null;
        Log.d(TAG, 'stopImageStream: cleared pending startImageStream (subscription cancelled)');
      }
      if (this.camera == null) {
        console.error('stopImageStream error: camera is null');
        return;
      }
      // Guard 1: a stop landing on the current instance with no active image stream (e.g. a
      // Dart-side subscription cancel reaching a freshly recreated instance after a lifecycle
      // recreate) is a no-op: neither stop nor preview restart applies, and firing startPreview
      // without a release prefix onto an instance whose open() is in flight raises 7400101
      // SERVICE_FATAL_ERROR.
      if (!this.camera.isImageStreamActiveState()) {
        Log.d(TAG, 'stopImageStream: no active image stream, skipping');
        return;
      }
      // Guard 2: during create/initialize/switch/dispose the in-flight transition's own flow
      // restarts the preview when ready; a deferred restart here would race it on the same
      // cameraInput (7400101). Skipped rather than deferred: after initialize completes the
      // preview is already restarted by open() itself, so deferring would only add a redundant
      // restart.
      if (this.curStatus != STATUS.DEFAULT || this.isSwitchingCamera) {
        this.camera.clearImageStreamActiveState();
        Log.w(TAG, 'stopImageStream: mid-transition, skipping preview restart');
        return;
      }
      // Normal path (behavior unchanged): the restart IS the stop; the startPreview rebuild
      // replaces the stream session, so clear the marker up front so a back-to-back second
      // stop stays a no-op.
      this.camera.clearImageStreamActiveState();
      this.camera.startPreview();
      console.log('stopImageStream success');
    } catch (error) {
      console.error('stopImageStream error:', error);
    }
  }

  // Evaluates the pending deferred startImageStream (see pendingStartImageStream): runs only when
  // the instance has settled (DEFAULT state, not switching, camera present, request's arrival-time
  // textureId still matching); otherwise dropped silently. Failures during execution are logged
  // only — the original call already returned to Dart, so throwing here would just create the
  // error surface the deferral exists to avoid. A transition still in flight leaves the request
  // pending for the next exit point.
  private _evaluatePendingStartImageStream(): void {
    if (this.pendingStartImageStream == null) {
      return;
    }
    if (this.curStatus != STATUS.DEFAULT || this.isSwitchingCamera) {
      // Still mid-transition (e.g. a new create/initialize has already arrived): leave the
      // request pending for the next exit point.
      return;
    }
    const requestedTextureId: number | null = this.pendingStartImageStream;
    this.pendingStartImageStream = null;
    if (this.camera == null) {
      Log.d(TAG, 'startImageStream: pending request dropped: no camera instance');
      return;
    }
    if (requestedTextureId !== this.textureId) {
      Log.d(TAG, 'startImageStream: pending request dropped: stale cameraId (requested ' +
        requestedTextureId + ', current ' + this.textureId + ')');
      return;
    }
    if (this.camera.isImageStreamActiveState()) {
      Log.d(TAG, 'startImageStream: pending request skipped: image stream already active');
      return;
    }
    try {
      this.camera.startPreviewWithImageStream(this.imageStreamChannel);
      Log.i(TAG, 'startImageStream: pending request executed after transition settled');
    } catch (e) {
      Log.e(TAG, 'startImageStream: pending request failed (logged only): ' + (e as Error).message);
    }
  }

  setImageFileFormat(format: PlatformImageFileFormat, result: Result<void>): void {
    try {
      if (this.camera == null) {
        result.error(new Error('IMAGE_FILE_FORMAT_ERROR: Camera not initialized'));
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('IMAGE_FILE_FORMAT_ERROR: Method not implemented'));
        }
      };
      this.camera.setImageFileFormat(methodResult, format);
    } catch (error) {
      result.error(new Error('IMAGE_FILE_FORMAT_ERROR: Failed to set image file format'));
    }
  }

  setFlashMode(flashMode: PlatformFlashMode, result: Result<void>): void {
    try {
      const flashModeString = PlatformFlashMode[flashMode];
      const mode = FlashMode.getValueForString(flashModeString);
      if (mode == null) {
        result.error(new Error(`FLASH_MODE_ERROR: Unknown flash mode ${flashModeString}`));
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('FLASH_MODE_ERROR: Method not implemented'));
        }
      };
      this.camera!.setFlashMode(methodResult, mode);
    } catch (error) {
      result.error(new Error('FLASH_MODE_ERROR: Failed to set flash mode'));
    }
  }

  setExposureMode(exposureMode: PlatformExposureMode, result: Result<void>): void {
    try {
      const exposureModeString = PlatformExposureMode[exposureMode];
      const mode = ExposureMode.getValueForString(exposureModeString);
      if (mode == null) {
        result.error(new Error(`EXPOSURE_MODE_ERROR: Unknown exposure mode ${exposureModeString}`));
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('EXPOSURE_MODE_ERROR: Method not implemented'));
        }
      };
      this.camera!.setExposureMode(methodResult, mode);
    } catch (error) {
      result.error(new Error('EXPOSURE_MODE_ERROR: Failed to set exposure mode'));
    }
  }

  setExposurePoint(point: PlatformPoint | null, result: Result<void>): void {
    try {
      if (this.camera == null) {
        result.error(new Error('FOCUS_POINT_ERROR: Camera not initialized'));
        return;
      }
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('EXPOSURE_POINT_ERROR: Method not implemented'));
        }
      };
      if (point == null) {
        this.camera!.setExposurePoint(methodResult, new Point(null, null));
      } else {
        this.camera!.setExposurePoint(methodResult, new Point(point.getX(), point.getY()));
      }
    } catch (error) {
      result.error(new Error('EXPOSURE_POINT_ERROR: Failed to set exposure point'));
    }
  }

  setExposureOffset(offset: number, result: Result<number>): void {
    try {
      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(value as number);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('EXPOSURE_OFFSET_ERROR: Method not implemented'));
        }
      };
      this.camera!.setExposureOffset(methodResult, offset);
    } catch (error) {
      result.error(new Error('EXPOSURE_OFFSET_ERROR: Failed to set exposure offset'));
    }
  }

  setFocusMode(focusMode: PlatformFocusMode): void {
    try {
      const focusModeString = PlatformFocusMode[focusMode];
      const mode = FocusMode.getValueForString(focusModeString);
      if (mode == null) {
        console.error(`FOCUS_MODE_ERROR: Unknown focus mode ${focusModeString}`);
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log('setFocusMode success');
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error(`setFocusMode error: ${errorCode}: ${errorMessage}`);
        },
        notImplemented: () => {
          console.error('setFocusMode not implemented');
        }
      };
      this.camera!.setFocusMode(methodResult, mode);
    } catch (error) {
      console.error('FOCUS_MODE_ERROR: Failed to set focus mode');
    }
  }

  setZoomLevel(zoom: number, result: Result<void>): void {
    try {
      if (this.camera == null) {
        result.error(new Error('ZOOM_ERROR: Camera not initialized'));
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          result.error(new Error('ZOOM_ERROR: Method not implemented'));
        }
      };
      this.camera.setZoomLevel(methodResult, zoom);
    } catch (error) {
      result.error(new Error('ZOOM_ERROR: Failed to set zoom level'));
    }
  }


  // 从 MethodCallHandlerImpl 移植的私有方法
  private registerCameraTexture(): void {
    this.textureId = this.textureRegistry.getTextureId();
    this.flutterTexture = this.textureRegistry.registerTexture(this.textureId);
  }

  private unregisterTexture(textureId: number): void {
    this.textureRegistry!.unregisterTexture(textureId);
    this.textureId = -1;
  }


  private instantiateCamera(call: CallArgument, result: Result<number>): void {
    let cameraName: string = call.argument('cameraName') as string;
    const resolutionPreset: ResolutionPreset = call.argument('resolutionPreset') as ResolutionPreset;
    let fps: number | null = call.argument('fps') as number | null;
    let videoBitrate: number | null = call.argument('videoBitrate') as number | null;
    let audioBitrate: number | null = call.argument('audioBitrate') as number | null;

    this.currentFps = fps ?? 30;
    this.currentVideoBitrate = videoBitrate ?? 100000000;
    this.currentAudioBitrate = audioBitrate ?? 48000;

    let enableAudio: boolean = call.argument('enableAudio') as boolean;

    this._cancelPendingDispose();

    this.currentResolutionPreset = resolutionPreset;
    this.currentEnableAudio = enableAudio;
    cameraName = this.resolveCurrentCameraId(cameraName);
    const dartMessenger: DartMessenger =
      new DartMessenger(this.binaryMessenger, this.textureId);
    const cameraProperties: CameraProperties =
      new CameraPropertiesImpl(cameraName, CameraUtils.getCameraManager(this.context));

    this.camera =
      new Camera(
        this.ability,
        this.flutterTexture!,
        new CameraFeatureFactoryImpl(),
        dartMessenger,
        cameraProperties,
        resolutionPreset,
        enableAudio,
        this.cameraPermissions,
        this.textureRegistry,
        this.currentFps,
        this.currentVideoBitrate,
        this.currentAudioBitrate);

    this.camera.onAutoSwitchToRearCamera = (): void => {
      this.switchToRearCamera().catch((e: Error): void =>
        Log.e(TAG, 'Auto switch to rear camera failed: ' + e.message));
    };

    const reply: HashMap<String, Object> = new HashMap();
    reply.set('cameraId', this.textureId);
    result.success(this.textureId);
  }


  private handleException(error: BusinessError, result: ExceptionResultCallback): void {
    if (Object.values(camera.CameraErrorCode).includes(error.code)) {
      const errorDetails: Record<string, string> = {};
      result.error("CameraError", error.message, errorDetails);
      return;
    }
    // 对于未知错误，也要抛出以确保错误不被静默处理
    const errorDetails: Record<string, string> = {};
    result.error('CAMERA_ERROR', error.message || 'Unknown error', errorDetails);
    // 同时抛出错误以保持与 MethodCallHandlerImpl 的一致性
    throw error as Error;
  }

  // 停止监听方法
  stopListening(): void {
    this._cancelPendingDispose();
    this.methodChannel.setMethodCallHandler(null);
  }

  prepareForVideoRecording(): void {
    console.log('prepareForVideoRecording success');
  }

  private async switchToRearCamera(): Promise<void> {
    if (this.isSwitchingCamera) {
      Log.w(TAG, 'switchToRearCamera: already in progress, ignoring');
      return;
    }
    this.isSwitchingCamera = true;
    this._cancelPendingDispose();
    try {
      const cameraManager = CameraUtils.getCameraManager(this.context);
      let allCameraDevices: camera.CameraDevice[];
      try {
        allCameraDevices = cameraManager.getSupportedCameras();
      } catch (e) {
        Log.e(TAG, 'switchToRearCamera: getSupportedCameras failed: ' + e.message);
        return;
      }

      const backCamera = allCameraDevices.find(
        (d: camera.CameraDevice) => d.cameraPosition === camera.CameraPosition.CAMERA_POSITION_BACK
      );
      if (!backCamera) {
        Log.w(TAG, 'switchToRearCamera: no rear camera found');
        return;
      }

      if (this.camera != null) {
        try {
          this.camera.onAutoSwitchToRearCamera = null; // 避免循环触发
          await this.camera.close();
        } catch (e) {
          Log.e(TAG, 'switchToRearCamera: close current camera failed: ' + e.message);
        }
      }

      if (!this.flutterTexture) {
        Log.e(TAG, 'switchToRearCamera: flutterTexture is null, cannot proceed');
        return;
      }

      const dartMessenger = new DartMessenger(this.binaryMessenger, this.textureId);
      let cameraProperties: CameraProperties;
      try {
        cameraProperties = new CameraPropertiesImpl(backCamera.cameraId, cameraManager);
      } catch (e) {
        Log.e(TAG, 'switchToRearCamera: create CameraPropertiesImpl failed: ' + e.message);
        return;
      }

      this.camera = new Camera(
        this.ability,
        this.flutterTexture,
        new CameraFeatureFactoryImpl(),
        dartMessenger,
        cameraProperties,
        this.currentResolutionPreset,
        this.currentEnableAudio,
        this.cameraPermissions,
        this.textureRegistry,
        this.currentFps,
        this.currentVideoBitrate,
        this.currentAudioBitrate
      );
      this.camera.onAutoSwitchToRearCamera = (): void => {
        this.switchToRearCamera().catch((e: Error): void =>
          Log.e(TAG, 'Auto switch to rear camera failed: ' + e.message));
      };

      try {
        await this.camera.open(this.currentImageFormat);
      } catch (e) {
        Log.e(TAG, 'switchToRearCamera: open rear camera failed: ' + e.message);
        return;
      }

      try {
        const cameraEventApi = new CameraEventApi(this.binaryMessenger,
          this.camera?.dartMessenger?.getCameraIdSuffix());
        cameraEventApi.cameraSwitched('CAMERA_AUTO_SWITCHED_TO_REAR', { reply: () => {} });
      } catch (e) {
        Log.e(TAG, 'switchToRearCamera: send CAMERA_AUTO_SWITCHED_TO_REAR event failed: ' + e.message);
      }
    } finally {
      this.isSwitchingCamera = false;
      // Transition exit: run a pending deferred startImageStream if the instance settled (the
      // switch failure paths leave the old camera closed, in which case the evaluator drops the
      // request silently).
      this._evaluatePendingStartImageStream();
    }
  }

  // 设置视频防抖模式
  setVideoStabilizationMode(mode: PlatformVideoStabilizationMode, result: Result<void>): void {
    console.log(TAG, `CameraApiImpl.ets - setVideoStabilizationMode called with mode: ${mode}`);
    try {
      if (this.camera == null) {
        console.error(TAG, 'CameraApiImpl.ets - setVideoStabilizationMode error: Camera not initialized');
        result.error(new Error('VIDEO_STABILIZATION_ERROR: Camera not initialized'));
        return;
      }

      const methodResult: CameraMethodResult = {
        success: (value: Any) => {
          console.log(TAG, 'CameraApiImpl.ets - setVideoStabilizationMode success');
          result.success(undefined);
        },
        error: (errorCode: string, errorMessage: string, errorDetails: Any) => {
          console.error(TAG, `CameraApiImpl.ets - setVideoStabilizationMode error: ${errorCode}: ${errorMessage}`);
          result.error(new Error(`${errorCode}: ${errorMessage}`));
        },
        notImplemented: () => {
          console.error(TAG, 'CameraApiImpl.ets - setVideoStabilizationMode not implemented');
          result.error(new Error('VIDEO_STABILIZATION_ERROR: Method not implemented'));
        }
      };
      // 传递给底层相机对象处理
      this.camera.setVideoStabilizationMode(methodResult, mode);
    } catch (error) {
      console.error(TAG, `CameraApiImpl.ets - setVideoStabilizationMode exception: ${error}`);
      result.error(new Error('VIDEO_STABILIZATION_ERROR: Failed to set video stabilization mode'));
    }
  }

  // 获取当前设备支持的视频防抖模式列表
  getSupportedVideoStabilizationModes(result: Result<Array<PlatformVideoStabilizationMode>>): void {
    console.log(TAG, 'CameraApiImpl.ets - getSupportedVideoStabilizationModes called');
    try {
      if (this.camera == null) {
        console.error(TAG, 'CameraApiImpl.ets - getSupportedVideoStabilizationModes error: Camera not initialized');
        result.error(new Error('VIDEO_STABILIZATION_ERROR: Camera not initialized'));
        return;
      }

      // 调用相机对象获取支持的防抖模式
      const modes = this.camera.getSupportedVideoStabilizationModes();
      console.log(TAG, `CameraApiImpl.ets - getSupportedVideoStabilizationModes modes: ${JSON.stringify(modes)}`);
      result.success(modes);
    } catch (error) {
      console.error(TAG, `CameraApiImpl.ets - getSupportedVideoStabilizationModes exception: ${error}`);
      result.error(new Error('VIDEO_STABILIZATION_ERROR: Failed to get supported video stabilization modes'));
    }
  }
}
