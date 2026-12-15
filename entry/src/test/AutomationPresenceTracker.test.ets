/*
 * Unit tests for AutomationPresenceTracker and external-app tool classification.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import {
  AutomationPresenceTracker,
  classifyShellAutomationCommand,
  classifyToolExternalAutomation,
  DEFAULT_OWN_BUNDLE
} from '../main/ets/window/AutomationPresenceTracker';

export default function automationPresenceTrackerTest() {
  describe('AutomationPresenceTrackerTest', () => {
    it('classifies_ui_tools_distinguishing_external_vs_self_vs_internal', 0, () => {
      const extLaunch = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'launch_app', bundle_name: 'com.tencent.wechat' })
      );
      expect(extLaunch.kind).assertEqual('start_external');
      expect(extLaunch.targetBundle).assertEqual('com.tencent.wechat');

      const selfLaunch = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'launch_app', bundle_name: DEFAULT_OWN_BUNDLE })
      );
      expect(selfLaunch.kind).assertEqual('return_self');

      const splitLaunch = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'launch_app', bundle_name: 'com.tencent.wechat', split_screen: true })
      );
      expect(splitLaunch.kind).assertEqual('none');

      const browserOverlay = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'show_browser_overlay' })
      );
      expect(browserOverlay.kind).assertEqual('none');

      const listApps = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'list_apps' })
      );
      expect(listApps.kind).assertEqual('none');

      const homeKey = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'home' })
      );
      expect(homeKey.kind).assertEqual('start_external');

      const clickNode = classifyToolExternalAutomation(
        'ui',
        JSON.stringify({ action: 'find_and_click', text: '发送' })
      );
      expect(clickNode.kind).assertEqual('external_action');
    });

    it('classifies_bash_and_offline_code_external_app_operations', 0, () => {
      const bashLaunch = classifyToolExternalAutomation(
        'bash',
        JSON.stringify({ command: "aa start -b 'com.xingin.xhs_hos' -a EntryAbility -u 100" })
      );
      expect(bashLaunch.kind).assertEqual('start_external');
      expect(bashLaunch.targetBundle).assertEqual('com.xingin.xhs_hos');

      const bashReturnSelf = classifyToolExternalAutomation(
        'bash',
        JSON.stringify({ command: `aa start -b ${DEFAULT_OWN_BUNDLE} -a EntryAbility -u 100` })
      );
      expect(bashReturnSelf.kind).assertEqual('return_self');

      const bashUiInput = classifyToolExternalAutomation(
        'bash',
        JSON.stringify({ command: 'uinput -T -c 420 900' })
      );
      expect(bashUiInput.kind).assertEqual('external_action');

      const bashHome = classifyToolExternalAutomation(
        'bash',
        JSON.stringify({ command: 'uitest uiInput keyEvent Home' })
      );
      expect(bashHome.kind).assertEqual('start_external');

      const bashPassive = classifyToolExternalAutomation(
        'bash',
        JSON.stringify({ command: 'bm dump -a && ps -ef | head -n 20' })
      );
      expect(bashPassive.kind).assertEqual('none');

      const pyPlain = classifyToolExternalAutomation(
        'offline_code',
        JSON.stringify({ code: 'import json\nprint(json.dumps({"ok": True}))' })
      );
      expect(pyPlain.kind).assertEqual('none');

      const pySwaiUiLaunch = classifyToolExternalAutomation(
        'offline_code',
        JSON.stringify({ code: 'import swai_ui as ui\nui.launch("com.tencent.wechat")\nui.wait_click(text="发现")' })
      );
      expect(pySwaiUiLaunch.kind).assertEqual('start_external');
      expect(pySwaiUiLaunch.targetBundle).assertEqual('com.tencent.wechat');

      const pySwaiUiReturnSelf = classifyToolExternalAutomation(
        'offline_code',
        JSON.stringify({ code: `import swai_ui as ui\nui.launch("${DEFAULT_OWN_BUNDLE}")` })
      );
      expect(pySwaiUiReturnSelf.kind).assertEqual('return_self');

      const pyShellUi = classifyShellAutomationCommand('hdc.shell("uitest uiInput click 100 200")');
      expect(pyShellUi.kind).assertEqual('external_action');
    });

    it('does_not_revive_overlay_when_exiting_app_after_returning_to_swai', 0, () => {
      const tracker = new AutomationPresenceTracker(12000);
      let t = 1000;

      // Turn starts in foreground without external app operation
      tracker.onTurnStart();
      expect(tracker.shouldShowFloating(t)).assertFalse();

      // Agent launches WeChat
      tracker.onExternalLaunchRequested(t);
      // Still in foreground until startAbility backgrounds Swai -> must NOT flash on top of Swai
      expect(tracker.shouldShowFloating(t + 50)).assertFalse();

      // Swai moves to background as WeChat opens -> overlay SHOULD show
      expect(tracker.onAppBackground(t + 300)).assertTrue();
      expect(tracker.shouldShowFloating(t + 300)).assertTrue();

      // Agent clicks inside WeChat -> remains active
      expect(tracker.onExternalAction(t + 1000)).assertTrue();
      expect(tracker.shouldShowFloating(t + 1000)).assertTrue();

      // Agent finishes external actions and returns to Swai (while turn is still summarizing!)
      tracker.onReturningToSelfApp();
      expect(tracker.shouldShowFloating(t + 1500)).assertFalse();
      tracker.onAppForeground();
      expect(tracker.shouldShowFloating(t + 1600)).assertFalse();

      // User manually exits Swai while turn is still finishing -> MUST NOT show overlay again!
      expect(tracker.onAppBackground(t + 2000)).assertFalse();
      expect(tracker.shouldShowFloating(t + 2000)).assertFalse();
    });

    it('never_shows_overlay_for_non_ui_tasks_or_foreground_only_actions', 0, () => {
      const tracker = new AutomationPresenceTracker(12000);
      let t = 5000;

      // Plain chat / coding task: user exits Swai while agent is working
      tracker.onTurnStart();
      expect(tracker.onAppBackground(t)).assertFalse();
      expect(tracker.shouldShowFloating(t)).assertFalse();

      // User comes back to Swai; agent runs a foreground dump_tree (does not leave Swai)
      tracker.onAppForeground();
      expect(tracker.onExternalAction(t + 100)).assertFalse();
      // User exits Swai manually -> must NOT show overlay
      expect(tracker.onAppBackground(t + 500)).assertFalse();
      expect(tracker.shouldShowFloating(t + 500)).assertFalse();
    });

    it('drops_stale_or_failed_foreground_launch_requests', 0, () => {
      const tracker = new AutomationPresenceTracker(5000);
      const t = 10000;

      // Case 1: launch fails while still in foreground
      tracker.onExternalLaunchRequested(t);
      tracker.onExternalLaunchFailed();
      expect(tracker.onAppBackground(t + 500)).assertFalse();
      expect(tracker.shouldShowFloating(t + 500)).assertFalse();

      // Case 2: launch never actually backgrounded Swai and TTL expired
      tracker.onAppForeground();
      tracker.onExternalLaunchRequested(t + 1000);
      expect(tracker.onAppBackground(t + 7000)).assertFalse();
      expect(tracker.shouldShowFloating(t + 7000)).assertFalse();
    });

    it('activates_overlay_when_external_app_operation_starts_while_already_in_background', 0, () => {
      const tracker = new AutomationPresenceTracker(12000);
      const t = 20000;

      // User leaves Swai before agent starts external app operation -> no overlay initially
      tracker.onTurnStart();
      expect(tracker.onAppBackground(t)).assertFalse();
      expect(tracker.shouldShowFloating(t)).assertFalse();

      // Agent then launches an external app while Swai is already in background -> overlay activates
      tracker.onExternalLaunchRequested(t + 2000);
      expect(tracker.shouldShowFloating(t + 2000)).assertTrue();

      // New turn clears state even if still in background
      tracker.onTurnStart();
      expect(tracker.shouldShowFloating(t + 3000)).assertFalse();
    });
  });
}
