/*
 * Copyright (C) 2026 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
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
import { describe, beforeAll, beforeEach, afterEach, afterAll, it, expect } from '@ohos/hypium';
import UrlLauncherPlugin from '../../../../index';
import { BinaryMessenger, TaskQueue, BinaryMessageHandler, BinaryReply } from '@ohos/flutter_ohos';

class FakeBinaryMessenger implements BinaryMessenger {
  public registered: Map<string, BinaryMessageHandler | null> = new Map();

  makeBackgroundTaskQueue(options?: TaskQueue): TaskQueue {
    return new EmptyTaskQueue();
  }

  send(channel: String, message: ArrayBuffer | null, callback?: BinaryReply | null): void {
  }

  setMessageHandler(channel: String, handler: BinaryMessageHandler | null,
    taskQueue?: TaskQueue, ...args: Object[]): void {
    this.registered.set(channel.toString(), handler);
  }
}

class EmptyTaskQueue implements TaskQueue {
}

/** Fake Ability context (UrlLauncher only holds the reference and reads filesDir) */
class FakeAbilityContext {
  filesDir: string = '/data/app/files';
}

class FakeAbility {
  context: FakeAbilityContext = new FakeAbilityContext();
}

/** Stands in for FlutterPluginBinding: the plugin only calls getBinaryMessenger(); passed with "as ESObject" */
class FakeEngineBinding {
  private messenger: FakeBinaryMessenger;

  constructor(messenger: FakeBinaryMessenger) {
    this.messenger = messenger;
  }

  getBinaryMessenger(): FakeBinaryMessenger {
    return this.messenger;
  }
}

/** Stands in for AbilityPluginBinding: the plugin only calls getAbility().context */
class FakeAbilityBinding {
  private ability: FakeAbility;

  constructor(ability: FakeAbility) {
    this.ability = ability;
  }

  getAbility(): FakeAbility {
    return this.ability;
  }
}

const CH_CAN_LAUNCH = 'dev.flutter.pigeon.UrlLauncherApi.canLaunchUrl';
const CH_LAUNCH = 'dev.flutter.pigeon.UrlLauncherApi.launchUrl';
const CH_OPEN_WEBVIEW = 'dev.flutter.pigeon.UrlLauncherApi.openUrlInWebView';
const CH_CLOSE_WEBVIEW = 'dev.flutter.pigeon.UrlLauncherApi.closeWebView';

/**
 * Counts the channels that have a live (non-null) handler.
 * Unregistering is setMessageHandler(ch, null): the Map key stays and only the value becomes null, so size cannot be used directly.
 */
function activeChannelCount(m: FakeBinaryMessenger): number {
  let n = 0;
  let v1 = m.registered.get(CH_CAN_LAUNCH);
  let v2 = m.registered.get(CH_LAUNCH);
  let v3 = m.registered.get(CH_OPEN_WEBVIEW);
  let v4 = m.registered.get(CH_CLOSE_WEBVIEW);
  if (v1 !== null && v1 !== undefined) {
    n++;
  }
  if (v2 !== null && v2 !== undefined) {
    n++;
  }
  if (v3 !== null && v3 !== undefined) {
    n++;
  }
  if (v4 !== null && v4 !== undefined) {
    n++;
  }
  return n;
}

/**
 * Unit tests of UrlLauncherPlugin.ets (full lifecycle, with fake bindings injected)
 *
 * Behavior of the class under test:
 * - onAttachedToEngine: creates the api and registers the 4 channels, whether or not an Ability ever arrives
 * - onAttachedToAbility: registers the Ability and injects its context into the api
 * - onDetachedFromAbility only releases the context; onDetachedFromEngine unregisters the 4 channels
 */
export default function urlLauncherPluginTest() {
  describe('UrlLauncherPluginTest', () => {
    let plugin: UrlLauncherPlugin = new UrlLauncherPlugin();
    let messenger: FakeBinaryMessenger = new FakeBinaryMessenger();
    let engineBinding: FakeEngineBinding = new FakeEngineBinding(messenger);
    let abilityBinding: FakeAbilityBinding = new FakeAbilityBinding(new FakeAbility());

    beforeAll(() => {
      plugin = new UrlLauncherPlugin();
      messenger = new FakeBinaryMessenger();
      engineBinding = new FakeEngineBinding(messenger);
      abilityBinding = new FakeAbilityBinding(new FakeAbility());
    });
    beforeEach(() => {
      messenger.registered.clear();
    });
    afterEach(() => {
    });
    afterAll(() => {
    });

    // ---------- identity ----------
    it('getUniqueClassName_returns_class_name', 0, () => {
      expect(plugin.getUniqueClassName()).assertEqual('UrlLauncherPlugin');
    });

    // ---------- lifecycle: Engine first, then Ability ----------
    it('attachEngine_then_attachAbility_registers_channels', 0, () => {
      // Engine alone: the 4 channels are already registered, no Ability needed
      plugin.onAttachedToEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      // Ability arrives: its context is injected into the api
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      // Ability detaches: the channels are not unregistered
      plugin.onDetachedFromAbility();
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(0);
    });

    it('detachAbility_keeps_channels_registered', 0, () => {
      plugin.onAttachedToEngine(engineBinding as ESObject);
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromAbility();
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromEngine(engineBinding as ESObject);
    });

    // ---------- lifecycle: Ability first, then Engine; re-attach after detach ----------
    it('attachAbility_before_engine_defers_setup', 0, () => {
      // Ability arrives first: there is no messenger yet, so nothing is registered (only the context is injected)
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(0);
      // Engine arrives: the 4 channels are registered right away
      plugin.onAttachedToEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromAbility();
      plugin.onDetachedFromEngine(engineBinding as ESObject);
    });

    it('reattachEngine_after_detach_registers_channels', 0, () => {
      plugin.onAttachedToEngine(engineBinding as ESObject);
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      // Engine detaches: the channels are unregistered and api/binding are cleared
      plugin.onDetachedFromEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(0);
      // Engine re-attached: the 4 channels are registered again, no Ability needed
      plugin.onAttachedToEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      // Re-attaching the Ability only injects its context again; the channels stay at 4
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromAbility();
      plugin.onDetachedFromEngine(engineBinding as ESObject);
    });

    it('detachEngine_after_ability_deregisters_channels', 0, () => {
      plugin.onAttachedToEngine(engineBinding as ESObject);
      plugin.onAttachedToAbility(abilityBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(4);
      plugin.onDetachedFromEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(0);
    });

    // ---------- safety when nothing is attached ----------
    it('onDetachedFromAbility_without_attach_is_noop', 0, () => {
      plugin.onDetachedFromAbility();
      expect(activeChannelCount(messenger)).assertEqual(0);
    });

    it('detach_engine_without_attach_is_noop', 0, () => {
      plugin.onDetachedFromEngine(engineBinding as ESObject);
      expect(activeChannelCount(messenger)).assertEqual(0);
    });
  });
}
