/*
 * Copyright (c) 2026 Huawei Device Co., Ltd.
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

// DeviceOrientationManager angle math: the locked-capture mapping is a pure
// UI-degree table independent of lens facing and sensor orientation, because
// PhotoOutput.getPhotoRotation compensates the camera lens angle internally.

import { describe, it, expect } from '@ohos/hypium';
import { DartMessenger } from '../../../main/ets/io/flutter/plugins/camera/DartMessenger';
import { DeviceOrientationManager } from
  '../../../main/ets/io/flutter/plugins/camera/features/sensororientation/DeviceOrientationManager';
import { BinaryMessageHandler, BinaryMessenger, BinaryReply, TaskQueue, TaskQueueOptions } from
  '@ohos/flutter_ohos/src/main/ets/plugin/common/BinaryMessenger';
import SendableBinaryMessageHandler from
  '@ohos/flutter_ohos/src/main/ets/plugin/common/SendableBinaryMessageHandler';
import { DeviceOrientation } from
  '@ohos/flutter_ohos/src/main/ets/embedding/engine/systemchannels/PlatformChannel';
import Ability from '@ohos.app.ability.Ability';

// Minimal stubs: the mapping under test never touches the messenger or the
// ability, so empty shells (cast via ESObject per upstream test conventions)
// keep the constructor happy without recording anything.
class EmptyTaskQueue implements TaskQueue {
}

class EmptyBinaryMessenger implements BinaryMessenger {
  send(_channel: String, _message: ArrayBuffer | null, _callback?: BinaryReply | null): void {
  }

  makeBackgroundTaskQueue(_options?: TaskQueueOptions): TaskQueue {
    return new EmptyTaskQueue();
  }

  setMessageHandler(_channel: String, _handler: BinaryMessageHandler | SendableBinaryMessageHandler | null,
    _taskQueue?: TaskQueue, ..._args: Object[]): void {
  }
}

class AbilityShell {
}

function makeFakeAbility(): Ability {
  return (new AbilityShell() as ESObject) as Ability;
}

export default function orientationAndMessengerTest() {
  describe('OrientationAndMessengerTest', () => {
    it('deviceOrientationManager_captureRotationDegreeMapsOrientationToUiDegrees', 0, () => {
      const backSensor90: DeviceOrientationManager = new DeviceOrientationManager(
        makeFakeAbility(), new DartMessenger(new EmptyBinaryMessenger()), false, 90);
      expect(backSensor90.getCaptureRotationDegree(DeviceOrientation.PORTRAIT_UP)).assertEqual(0);
      expect(backSensor90.getCaptureRotationDegree(DeviceOrientation.LANDSCAPE_LEFT)).assertEqual(90);
      expect(backSensor90.getCaptureRotationDegree(DeviceOrientation.PORTRAIT_DOWN)).assertEqual(180);
      expect(backSensor90.getCaptureRotationDegree(DeviceOrientation.LANDSCAPE_RIGHT)).assertEqual(270);

      // Same mapping for the front lens with a different sensor orientation.
      const frontSensor270: DeviceOrientationManager = new DeviceOrientationManager(
        makeFakeAbility(), new DartMessenger(new EmptyBinaryMessenger()), true, 270);
      expect(frontSensor270.getCaptureRotationDegree(DeviceOrientation.PORTRAIT_UP)).assertEqual(0);
      expect(frontSensor270.getCaptureRotationDegree(DeviceOrientation.LANDSCAPE_LEFT)).assertEqual(90);
      expect(frontSensor270.getCaptureRotationDegree(DeviceOrientation.PORTRAIT_DOWN)).assertEqual(180);
      expect(frontSensor270.getCaptureRotationDegree(DeviceOrientation.LANDSCAPE_RIGHT)).assertEqual(270);
    });
  });
}
