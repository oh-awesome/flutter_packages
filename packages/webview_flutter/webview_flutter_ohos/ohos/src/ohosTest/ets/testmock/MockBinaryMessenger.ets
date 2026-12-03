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
 
// Test helper: an observable Mock implementation of BinaryMessenger.
// Records all send / setMessageHandler calls and immediately replies null
// to send, so that Pigeon-generated FlutterApi callbacks can be verified
// synchronously.

import {
  BinaryMessenger,
  BinaryReply,
  BinaryMessageHandler,
  TaskQueue,
  TaskQueueOptions
} from '@ohos/flutter_ohos/src/main/ets/plugin/common/BinaryMessenger';
import MessageCodec from '@ohos/flutter_ohos/src/main/ets/plugin/common/MessageCodec';
import SendableBinaryMessageHandler from '@ohos/flutter_ohos/src/main/ets/plugin/common/SendableBinaryMessageHandler';

class MockTaskQueue implements TaskQueue {
}

export class MockBinaryMessenger implements BinaryMessenger {
  /** Channel name of each send() call, in call order. */
  public sendChannelNames: Array<string> = [];
  /** Total number of send() calls. */
  public sendCount: number = 0;
  /** Channel name of the most recent send() call. */
  public lastChannel: string = '';
  /** Message payload of the most recent send() call. */
  public lastMessage: ArrayBuffer | null = null;
  /** Channel names registered via setMessageHandler(), in call order. */
  public handlerChannelNames: Array<string> = [];
  /** Number of reply callbacks triggered by auto-replies. */
  public autoReplyCount: number = 0;
  /** Channel name -> registered handler (lets tests drive Pigeon handlers with raw argument arrays). */
  public handlers: Map<string, ESObject> = new Map<string, ESObject>();

  makeBackgroundTaskQueue(options?: TaskQueueOptions): TaskQueue {
    return new MockTaskQueue();
  }

  send(channel: String, message: ArrayBuffer | null, callback?: BinaryReply | null): void {
    const channelName: string = `${channel}`;
    this.sendChannelNames.push(channelName);
    this.sendCount++;
    this.lastChannel = channelName;
    this.lastMessage = message;
    if (callback) {
      // Reply null immediately to simulate the Dart side returning, driving
      // the upper Reply callback synchronously.
      this.autoReplyCount++;
      callback.reply(null);
    }
  }

  setMessageHandler(
    channel: String,
    handler: BinaryMessageHandler | SendableBinaryMessageHandler | null,
    taskQueue?: TaskQueue,
    ...args: Object[]
  ): void {
    this.handlerChannelNames.push(`${channel}`);
    const channelName: string = `${channel}`;
    if (handler != null) {
      this.handlers.set(channelName, handler as ESObject);
    } else {
      this.handlers.delete(channelName);
    }
  }

  /** Assertion helper: whether a message was ever sent to the given channel. */
  hasSentTo(channel: string): boolean {
    return this.sendChannelNames.indexOf(channel) !== -1;
  }

  /** Returns the handler registered for the given channel (null if not registered). */
  getHandler(channel: string): ESObject | null {
    return this.handlers.has(channel) ? this.handlers.get(channel) : null;
  }

  /** Assertion helper: whether a handler was ever registered for the given channel. */
  hasHandlerFor(channel: string): boolean {
    return this.handlerChannelNames.indexOf(channel) !== -1;
  }

  /**
   * Drives the handler of the given channel following the Pigeon protocol:
   * the argument array is first encoded with the codec (the
   * IncomingMessageHandler decodes it first), and the reply buffer is
   * decoded back into an array. Returns null when the channel is not
   * registered.
   */
  driveHandler(codec: MessageCodec<ESObject>, channel: string, args: Array<Object>): Array<Object> | null {
    const handler: ESObject | undefined = this.handlers.get(channel);
    if (handler === undefined) {
      return null;
    }
    const encoded: ArrayBuffer = codec.encodeMessage(args as ESObject);
    let replyBuffer: ArrayBuffer | null = null;
    handler.onMessage(encoded, {
      reply: (buffer: ArrayBuffer | null): void => {
        replyBuffer = buffer;
      }
    });
    if (replyBuffer === null) {
      return null;
    }
    return codec.decodeMessage(replyBuffer) as ESObject as Array<Object>;
  }

  reset(): void {
    this.sendChannelNames = [];
    this.sendCount = 0;
    this.lastChannel = '';
    this.lastMessage = null;
    this.handlerChannelNames = [];
    this.autoReplyCount = 0;
  }
}
