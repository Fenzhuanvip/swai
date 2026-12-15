/*
 * Native HarmonyOS Local System Notification Tool (`notify`).
 * Publishes and manages local banner notifications via @kit.NotificationKit.
 *
 * Isolation guarantee with BackgroundKeepAliveManager:
 * - All agent notifications use dedicated label "swai_agent" and high IDs (>= 50000).
 * - cancel_all ONLY cancels active notifications with label === "swai_agent"
 *   and never invokes notificationManager.cancelAll(), protecting keep-alive notifications.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { common, WantAgent, wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';

const DOMAIN: number = 0x3F00;
const TAG: string = 'NotifyTool';

export const AGENT_NOTIFICATION_LABEL: string = 'swai_agent';
export const AGENT_NOTIFICATION_BASE_ID: number = 50000;

export interface ActiveNotificationSummary {
  id: number;
  label: string;
  title: string;
  text: string;
  additionalText?: string;
}

export interface NotifyServiceProvider {
  ensureNotificationEnabled(): Promise<boolean>;
  publishNotification(req: notificationManager.NotificationRequest): Promise<void>;
  getActiveNotifications(): Promise<Array<ActiveNotificationSummary>>;
  cancelNotification(id: number, label: string): Promise<void>;
  buildEntryWantAgent(): Promise<WantAgent | undefined>;
}

interface SendPayload {
  ok: boolean;
  action: string;
  id: number;
  label: string;
  title: string;
  text: string;
}

interface ListPayload {
  ok: boolean;
  action: string;
  count: number;
  notifications: ActiveNotificationSummary[];
}

interface CancelPayload {
  ok: boolean;
  action: string;
  cancelledIds: number[];
  label: string;
}

function parseSlotType(raw: Object | undefined): notificationManager.SlotType {
  if (typeof raw !== 'string') {
    return notificationManager.SlotType.SERVICE_INFORMATION;
  }
  const lower = raw.trim().toLowerCase();
  if (lower === 'social' || lower === 'social_communication') {
    return notificationManager.SlotType.SOCIAL_COMMUNICATION;
  }
  if (lower === 'content' || lower === 'content_information') {
    return notificationManager.SlotType.CONTENT_INFORMATION;
  }
  if (lower === 'customer' || lower === 'customer_service') {
    return notificationManager.SlotType.CUSTOMER_SERVICE;
  }
  return notificationManager.SlotType.SERVICE_INFORMATION;
}

class DefaultNotifyProvider implements NotifyServiceProvider {
  private getAbilityContext(): common.UIAbilityContext | null {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ?? null;
  }

  async ensureNotificationEnabled(): Promise<boolean> {
    const enabled = await notificationManager.isNotificationEnabled();
    if (enabled) {
      return true;
    }
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return false;
    }
    try {
      await notificationManager.requestEnableNotification(ctx);
      return await notificationManager.isNotificationEnabled();
    } catch (err) {
      const bErr = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification rejected: code=%{public}d msg=%{public}s',
        bErr?.code ?? -1, bErr?.message ?? '');
      return false;
    }
  }

  async publishNotification(req: notificationManager.NotificationRequest): Promise<void> {
    await notificationManager.publish(req);
  }

  async getActiveNotifications(): Promise<Array<ActiveNotificationSummary>> {
    const list = await notificationManager.getActiveNotifications();
    const out: ActiveNotificationSummary[] = [];
    for (let i = 0; i < list.length; i++) {
      const item = list[i];
      const normal = item.content?.normal;
      const summary: ActiveNotificationSummary = {
        id: item.id ?? 0,
        label: item.label ?? '',
        title: normal?.title ?? '',
        text: normal?.text ?? ''
      };
      if (normal?.additionalText && normal.additionalText.length > 0) {
        summary.additionalText = normal.additionalText;
      }
      out.push(summary);
    }
    return out;
  }

  async cancelNotification(id: number, label: string): Promise<void> {
    await notificationManager.cancel(id, label);
  }

  async buildEntryWantAgent(): Promise<WantAgent | undefined> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return undefined;
    }
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: ctx.applicationInfo.name,
            abilityName: 'EntryAbility'
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (_e) {
      return undefined;
    }
  }
}

export class NotifyTool {
  private static readonly defaultProvider: DefaultNotifyProvider = new DefaultNotifyProvider();
  private static customProvider: NotifyServiceProvider | null = null;
  private static nextNotificationId: number = AGENT_NOTIFICATION_BASE_ID;

  static setCustomProvider(provider: NotifyServiceProvider | null): void {
    NotifyTool.customProvider = provider;
  }

  static resetNotificationIdForTest(): void {
    NotifyTool.nextNotificationId = AGENT_NOTIFICATION_BASE_ID;
  }

  private static getProvider(): NotifyServiceProvider {
    return NotifyTool.customProvider ?? NotifyTool.defaultProvider;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Notification action: "send", "list", "cancel", or "cancel_all".'
      ),
      'title': new ToolProperty('string', 'Notification title for action="send".'),
      'text': new ToolProperty('string', 'Notification body text for action="send".'),
      'additional_text': new ToolProperty('string', 'Optional secondary text for action="send".'),
      'id': new ToolProperty('number', 'Notification ID (>= 50000) for action="send" or "cancel".'),
      'slot_type': new ToolProperty('string', 'Notification slot: "service" (default), "social", "content", or "customer".')
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'notify',
      'Send and manage HarmonyOS local system banner notifications via @kit.NotificationKit (isolated from background keep-alive notifications).',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'notify',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'notify',
      output: output,
      isError: false
    };
  }

  private static normalizeAction(raw: Object | undefined): string {
    if (typeof raw !== 'string') {
      return '';
    }
    const lower = raw.trim().toLowerCase();
    if (lower === 'notify' || lower === 'publish' || lower === 'send_notification' || lower === 'push') {
      return 'send';
    }
    if (lower === 'list_notifications') {
      return 'list';
    }
    if (lower === 'cancel_notification' || lower === 'delete' || lower === 'remove') {
      return 'cancel';
    }
    if (lower === 'cancel_all_notifications' || lower === 'clear') {
      return 'cancel_all';
    }
    return lower;
  }

  private static allocateNotificationId(rawId: Object | undefined): number {
    if (rawId !== undefined && rawId !== null) {
      const parsed = Number(rawId);
      if (Number.isFinite(parsed) && parsed >= AGENT_NOTIFICATION_BASE_ID) {
        return Math.round(parsed);
      }
    }
    const id = NotifyTool.nextNotificationId;
    NotifyTool.nextNotificationId = id >= 59999 ? AGENT_NOTIFICATION_BASE_ID : id + 1;
    return id;
  }

  private static formatError(action: string, err: Object): string {
    const bErr = err as BusinessError;
    const code = typeof bErr?.code === 'number' ? bErr.code : -1;
    const msg = typeof bErr?.message === 'string' && bErr.message.length > 0 ? bErr.message : `${err}`;
    if (code === 1600004) {
      return `Notifications are disabled by the user (1600004). Enable notifications for Swai in System Settings.`;
    }
    return code > 0 ? `notify.${action} failed (code ${code}): ${msg}` : `notify.${action} failed: ${msg}`;
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = NotifyTool.normalizeAction(args['action']);
    if (action.length === 0) {
      return NotifyTool.fail(
        toolCallId,
        'Missing required parameter "action" (expected: send, list, cancel, cancel_all).'
      );
    }

    const provider = NotifyTool.getProvider();
    try {
      if (action === 'send') {
        const rawTitle = typeof args['title'] === 'string' ? (args['title'] as string).trim() : '';
        const rawTextField = args['text'] ?? args['content'] ?? args['message'] ?? args['body'];
        const rawText = typeof rawTextField === 'string' ? (rawTextField as string).trim() : '';
        if (rawTitle.length === 0 && rawText.length === 0) {
          return NotifyTool.fail(
            toolCallId,
            'Non-empty "title" and "text" are required for action="send". Example params: {"title": "任务完成", "text": "详情内容"}.'
          );
        }
        const title = rawTitle.length > 0 ? rawTitle : 'Swai 通知';
        const text = rawText.length > 0 ? rawText : title;
        const enabled = await provider.ensureNotificationEnabled();
        if (!enabled) {
          return NotifyTool.fail(
            toolCallId,
            'Notifications are disabled for Swai. Please allow notifications in System Settings.'
          );
        }
        const id = NotifyTool.allocateNotificationId(args['id']);
        const additionalText = typeof args['additional_text'] === 'string'
          ? (args['additional_text'] as string).trim()
          : '';
        const wantAgentObj = await provider.buildEntryWantAgent();
        const normalContent: notificationManager.NotificationBasicContent = {
          title: title,
          text: text
        };
        if (additionalText.length > 0) {
          normalContent.additionalText = additionalText;
        }
        const req: notificationManager.NotificationRequest = {
          id: id,
          label: AGENT_NOTIFICATION_LABEL,
          notificationSlotType: parseSlotType(args['slot_type'] ?? args['slotType']),
          content: {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: normalContent
          }
        };
        if (wantAgentObj !== undefined) {
          req.wantAgent = wantAgentObj;
        }
        await provider.publishNotification(req);
        hilog.info(DOMAIN, TAG, 'notify.send published id=%{public}d label=%{public}s', id, AGENT_NOTIFICATION_LABEL);
        const payload: SendPayload = {
          ok: true,
          action: 'send',
          id: id,
          label: AGENT_NOTIFICATION_LABEL,
          title: title,
          text: text
        };
        return NotifyTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'list') {
        const active = await provider.getActiveNotifications();
        const agentOnly: ActiveNotificationSummary[] = [];
        for (let i = 0; i < active.length; i++) {
          if (active[i].label === AGENT_NOTIFICATION_LABEL) {
            agentOnly.push(active[i]);
          }
        }
        const payload: ListPayload = {
          ok: true,
          action: 'list',
          count: agentOnly.length,
          notifications: agentOnly
        };
        return NotifyTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'cancel') {
        const id = Number(args['id'] ?? args['notification_id'] ?? args['notificationId']);
        if (!Number.isFinite(id) || id < AGENT_NOTIFICATION_BASE_ID) {
          return NotifyTool.fail(
            toolCallId,
            `Valid agent notification "id" (>= ${AGENT_NOTIFICATION_BASE_ID}) is required for action="cancel". Example params: {"id": ${AGENT_NOTIFICATION_BASE_ID}}.`
          );
        }
        const rounded = Math.round(id);
        await provider.cancelNotification(rounded, AGENT_NOTIFICATION_LABEL);
        const payload: CancelPayload = {
          ok: true,
          action: 'cancel',
          cancelledIds: [rounded],
          label: AGENT_NOTIFICATION_LABEL
        };
        return NotifyTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'cancel_all') {
        const active = await provider.getActiveNotifications();
        const cancelledIds: number[] = [];
        for (let i = 0; i < active.length; i++) {
          if (active[i].label === AGENT_NOTIFICATION_LABEL) {
            await provider.cancelNotification(active[i].id, AGENT_NOTIFICATION_LABEL);
            cancelledIds.push(active[i].id);
          }
        }
        const payload: CancelPayload = {
          ok: true,
          action: 'cancel_all',
          cancelledIds: cancelledIds,
          label: AGENT_NOTIFICATION_LABEL
        };
        return NotifyTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      return NotifyTool.fail(
        toolCallId,
        `Unknown notify action "${action}". Supported actions: send, list, cancel, cancel_all.`
      );
    } catch (err) {
      return NotifyTool.fail(toolCallId, NotifyTool.formatError(action, err as Object));
    }
  }
}
