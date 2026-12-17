/*
* Copyright (c) 2023 Hunan OpenValley Digital Industry Development Co., Ltd.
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
import {
  FlutterAbility,
  FlutterEngine,
  FlutterEngineGroup,
  FlutterInjector,
  MethodCall,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos'
import { DartEntrypoint } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/dart/DartExecutor';
import { Options } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/FlutterEngineGroup';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

// Multi-engine test: the 'run' button on the Dart side asks for a url_launcher test in a sub
// engine, and that engine reports its result on SUB_ENGINE_CHANNEL. It is opt-in, so the default
// behavior of the example app is unchanged.
const MULTI_ENGINE_CHANNEL = 'url_launcher_example/multi_engine'
const SUB_ENGINE_CHANNEL = 'url_launcher_example/sub_engine'
const SUB_ENGINE_ENTRYPOINT = 'subEngineMain'

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    // A failure while registering the demo channel must not affect the example app: only log it.
    try {
      this.setupMultiEngineDemoChannel(flutterEngine);
    } catch (e) {
      console.error('EntryAbility', 'setup multi-engine demo channel failed: ' + JSON.stringify(e));
    }
  }

  private setupMultiEngineDemoChannel(flutterEngine: FlutterEngine): void {
    const ability = this;
    new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), MULTI_ENGINE_CHANNEL)
      .setMethodCallHandler({
        onMethodCall(call: MethodCall, result: MethodResult): void {
          if (call.method === 'run') {
            ability.runSubEngineTest(result)
          } else {
            result.notImplemented()
          }
        }
      })
  }

  /**
   * Runs the url_launcher test of the sub engine and replies to the main engine with its result.
   *
   * The sub engine is created by FlutterEngineGroup for the Dart entry point subEngineMain and
   * only gets GeneratedPluginRegistrant.registerWith: it is never attached to this FlutterAbility
   * nor to a FlutterView, so its plugins get onAttachedToEngine but never onAttachedToAbility.
   * That is where launchUrl used to fail with PlatformException(channel-error).
   *
   * The engine runs the entry point before registerWith returns, so the test waits for the 'ready'
   * reply of this channel before it calls url_launcher. The URL is started with the context of
   * this Ability, which the plugin resolves by itself as the latest attached Ability.
   */
  private runSubEngineTest(result: MethodResult): void {
    let engine: FlutterEngine | null = null
    try {
      const loader = FlutterInjector.getInstance().getFlutterLoader()
      const entrypoint = new DartEntrypoint(loader.findAppBundlePath(), '', SUB_ENGINE_ENTRYPOINT)
      const options = new Options(this.context).setDartEntrypoint(entrypoint)
      engine = new FlutterEngineGroup().createAndRunEngineByOptions(options)
      // Plugins only get onAttachedToEngine here, never onAttachedToAbility.
      GeneratedPluginRegistrant.registerWith(engine)
      new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), SUB_ENGINE_CHANNEL)
        .setMethodCallHandler({
          onMethodCall(call: MethodCall, subResult: MethodResult): void {
            if (call.method === 'ready') {
              subResult.success(true)
            } else if (call.method === 'result') {
              const testResult: string = call.args as string
              subResult.success(null)
              console.info('EntryAbility', 'sub engine test result: ' + testResult)
              result.success(testResult)
              // The test is over, the sub engine must not outlive it. Destroy it once the
              // dispatch of this message has returned, not from inside its own handler.
              setTimeout(() => engine?.destroy(), 0)
            } else {
              subResult.notImplemented()
            }
          }
        })
    } catch (e) {
      // Only this test fails, never the main engine.
      engine?.destroy()
      const message = 'Failed to run the sub engine test: ' + JSON.stringify(e)
      result.error('SUB_ENGINE_ERROR', message, null)
    }
  }
}
