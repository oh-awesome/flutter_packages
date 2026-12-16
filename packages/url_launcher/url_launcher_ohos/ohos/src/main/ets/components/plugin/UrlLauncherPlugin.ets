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
import AbilityAware from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityAware';
import {
  AbilityPluginBinding
} from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityPluginBinding';
import {
  FlutterPlugin,
  FlutterPluginBinding
} from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import common from '@ohos.app.ability.common';
import { UrlLauncher } from './UrlLauncher';

const TAG = 'UrlLauncherPlugin'

/** A plugin instance together with the context of its attached Ability. Ordered by attach time. */
class AttachedAbility {
  public plugin: UrlLauncherPlugin;
  public context: common.UIAbilityContext;

  constructor(plugin: UrlLauncherPlugin, context: common.UIAbilityContext) {
    this.plugin = plugin;
    this.context = context;
  }
}

export default class UrlLauncherPlugin implements FlutterPlugin, AbilityAware {

  /**
   * startAbility is only available on a UIAbilityContext, and a sub engine (created through
   * FlutterEngineGroup, attached with attachToFlutterEngine only) never receives
   * onAttachedToAbility. Abilities that are still attached are tracked per plugin instance, so
   * an engine without an Ability uses the most recently attached one at launch time.
   */
  private static attachedAbilities: AttachedAbility[] = [];

  private pluginBinding: FlutterPluginBinding | null = null;
  private urlLauncherApi: UrlLauncher | null = null;

  getUniqueClassName(): string {
    return 'UrlLauncherPlugin'
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    console.debug(TAG, 'onAttachedToAbility ')
    const context: common.UIAbilityContext = binding.getAbility().context;
    UrlLauncherPlugin.removeAttachedAbility(this);
    UrlLauncherPlugin.attachedAbilities.push(new AttachedAbility(this, context));
    this.ensureApi();
    this.urlLauncherApi?.setAbilityContext(context);
  }

  onDetachedFromAbility(): void {
    // The channels live on the Engine's messenger and do not depend on the Ability, so they are
    // not unregistered here: an engine that outlives its Ability (cached engine) keeps them, and
    // re-attaching an Ability needs no re-registration. Only the context references are released.
    UrlLauncherPlugin.removeAttachedAbility(this);
    this.urlLauncherApi?.setAbilityContext(null);
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    console.debug(TAG, 'onAttachedToEngine')
    this.pluginBinding = binding;
    // Aligned with Android: the channels are registered as soon as the Engine attaches,
    // regardless of whether an Ability ever arrives. A sub engine only gets this callback;
    // without setup() here, Dart would receive PlatformException(channel-error).
    this.ensureApi();
    this.urlLauncherApi?.setup(binding.getBinaryMessenger(), this.urlLauncherApi);
  }


  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.urlLauncherApi?.setup(this.pluginBinding?.getBinaryMessenger() ?? null, null);
    this.urlLauncherApi = null;
    this.pluginBinding = null;
    UrlLauncherPlugin.removeAttachedAbility(this);
  }

  private ensureApi(): void {
    if (this.urlLauncherApi === null) {
      // No context is cached here: it is resolved at launch time (the engine's own Ability,
      // otherwise the latest Ability that is still attached).
      this.urlLauncherApi = new UrlLauncher(null, () => UrlLauncherPlugin.latestAbilityContext());
    }
  }

  /** Context of the most recently attached Ability that is still registered, or null if none. */
  private static latestAbilityContext(): common.UIAbilityContext | null {
    const abilities: AttachedAbility[] = UrlLauncherPlugin.attachedAbilities;
    if (abilities.length === 0) {
      return null;
    }
    return abilities[abilities.length - 1].context;
  }

  private static removeAttachedAbility(plugin: UrlLauncherPlugin): void {
    UrlLauncherPlugin.attachedAbilities =
      UrlLauncherPlugin.attachedAbilities.filter((item: AttachedAbility) => item.plugin !== plugin);
  }
}
