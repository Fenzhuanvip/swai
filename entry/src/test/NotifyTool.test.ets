/*
 * Unit tests for NotifyTool (`notify` native service via @kit.NotificationKit).
 * Verifies send/list/cancel/cancel_all, NAPI additionalText omission, and keep-alive isolation.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import { WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import {
  ActiveNotificationSummary,
  AGENT_NOTIFICATION_BASE_ID,
  AGENT_NOTIFICATION_LABEL,
  NotifyServiceProvider,
  NotifyTool
} from '../main/ets/agent/tools/NotifyTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

class MockNotifyProvider implements NotifyServiceProvider {
  public notificationsEnabled: boolean = true;
  public lastPublishedNotification: notificationManager.NotificationRequest | null = null;
  public activeNotifications: Array<ActiveNotificationSummary> = [
    // Simulated BackgroundKeepAliveManager notification (different label, low ID)
    { id: 101, label: '', title: 'Swai 后台任务运行中', text: '保活中' }
  ];
  public cancelledKeys: string[] = [];

  async ensureNotificationEnabled(): Promise<boolean> {
    return this.notificationsEnabled;
  }

  async publishNotification(req: notificationManager.NotificationRequest): Promise<void> {
    this.lastPublishedNotification = req;
    this.activeNotifications.push({
      id: req.id ?? 0,
      label: req.label ?? '',
      title: req.content?.normal?.title ?? '',
      text: req.content?.normal?.text ?? ''
    });
  }

  async getActiveNotifications(): Promise<Array<ActiveNotificationSummary>> {
    return this.activeNotifications;
  }

  async cancelNotification(id: number, label: string): Promise<void> {
    this.cancelledKeys.push(`${label}:${id}`);
    this.activeNotifications = this.activeNotifications.filter(
      (n: ActiveNotificationSummary) => !(n.id === id && n.label === label)
    );
  }

  async buildEntryWantAgent(): Promise<WantAgent | undefined> {
    return undefined;
  }
}

export default function notifyToolTest() {
  describe('NotifyToolTest', () => {
    it('sends_lists_and_cancels_agent_notifications_while_preserving_keep_alive', 0, async () => {
      const provider = new MockNotifyProvider();
      NotifyTool.resetNotificationIdForTest();
      NotifyTool.setCustomProvider(provider);
      try {
        const send1 = await ToolRegistry.executeRaw({
          id: 'not-1',
          type: 'function',
          function: {
            name: 'notify',
            arguments: JSON.stringify({ action: 'send', title: '任务完成', text: '报告已生成' })
          }
        });
        expect(send1.isError).assertFalse();
        const n1Obj = JSON.parse(send1.output) as Record<string, Object>;
        expect(n1Obj['id']).assertEqual(AGENT_NOTIFICATION_BASE_ID);
        expect(n1Obj['label']).assertEqual(AGENT_NOTIFICATION_LABEL);
        expect(provider.lastPublishedNotification !== null).assertTrue();
        const normalObj = provider.lastPublishedNotification!.content.normal as Object;
        expect(Object.keys(normalObj).includes('additionalText')).assertFalse();

        const send2 = await NotifyTool.execute('not-2', {
          'action': 'send',
          'message': '仅正文也允许',
          'additional_text': '附注'
        });
        expect(send2.isError).assertFalse();
        const n2Obj = JSON.parse(send2.output) as Record<string, Object>;
        expect(n2Obj['title']).assertEqual('Swai 通知');

        const listRes = await NotifyTool.execute('not-3', { 'action': 'list' });
        expect(listRes.isError).assertFalse();
        const listObj = JSON.parse(listRes.output) as Record<string, Object>;
        expect(listObj['count']).assertEqual(2);

        // Low IDs (< 50000) must be rejected to protect keep-alive notification
        const badCancel = await NotifyTool.execute('not-4', { 'action': 'cancel', 'id': 101 });
        expect(badCancel.isError).assertTrue();

        // cancel_all must only cancel swai_agent notifications, preserving keep-alive id=101
        const clearRes = await NotifyTool.execute('not-5', { 'action': 'cancel_all' });
        expect(clearRes.isError).assertFalse();
        expect(provider.activeNotifications.length).assertEqual(1);
        expect(provider.activeNotifications[0].id).assertEqual(101);
        expect(provider.cancelledKeys.length).assertEqual(2);
      } finally {
        NotifyTool.resetNotificationIdForTest();
        NotifyTool.setCustomProvider(null);
      }
    });

    it('rejects_empty_payload_and_disabled_notifications', 0, async () => {
      const provider = new MockNotifyProvider();
      NotifyTool.setCustomProvider(provider);
      try {
        const emptyRes = await NotifyTool.execute('not-e1', { 'action': 'send' });
        expect(emptyRes.isError).assertTrue();

        provider.notificationsEnabled = false;
        const disabledRes = await NotifyTool.execute('not-e2', {
          'action': 'send',
          'title': '测试',
          'text': '禁用拦截'
        });
        expect(disabledRes.isError).assertTrue();
      } finally {
        NotifyTool.setCustomProvider(null);
      }
    });
  });
}
