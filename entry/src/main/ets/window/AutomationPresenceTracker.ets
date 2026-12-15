/*
 * AutomationPresenceTracker: Deterministic external-app automation presence state machine
 * and tool-call classifier for ThinkingCapsuleManager.
 *
 * Ensures floating overlays (edge beam + capsule / PiP) appear ONLY when the agent is
 * actively operating an external app while Swai is in the background, and never revive
 * after returning to Swai unless a new external app operation begins.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

export const DEFAULT_OWN_BUNDLE: string = 'com.shuwei.shellbridge';
export const DEFAULT_PENDING_LAUNCH_TTL_MS: number = 12000;

export type ExternalAutomationSignalKind =
  | 'start_external'
  | 'external_action'
  | 'return_self'
  | 'none';

export interface ExternalAutomationSignal {
  kind: ExternalAutomationSignalKind;
  targetBundle: string;
}

function normalizeOwnBundle(ownBundleName?: string): string {
  const trimmed = (ownBundleName ?? '').trim();
  return trimmed.length > 0 ? trimmed : DEFAULT_OWN_BUNDLE;
}

function isSelfBundle(bundle: string, ownBundle: string): boolean {
  const clean = bundle.trim();
  if (clean.length === 0) {
    return false;
  }
  return clean === ownBundle || clean === DEFAULT_OWN_BUNDLE;
}

function stripShellQuotes(token: string): string {
  const trimmed = token.trim();
  if (trimmed.length >= 2) {
    const first = trimmed.charAt(0);
    const last = trimmed.charAt(trimmed.length - 1);
    if ((first === '\'' && last === '\'') || (first === '"' && last === '"')) {
      return trimmed.slice(1, trimmed.length - 1).trim();
    }
  }
  return trimmed;
}

/**
 * Inspects a shell command string (or embedded shell snippet inside Python/JS code)
 * for HarmonyOS external app launch (`aa start`), Home key navigation, UI input
 * (`uitest uiInput`, `uinput`), or explicit return-to-self (`aa start -b <ownBundle>`).
 */
export function classifyShellAutomationCommand(
  command: string,
  ownBundleName: string = DEFAULT_OWN_BUNDLE
): ExternalAutomationSignal {
  if (!command || command.trim().length === 0) {
    return { kind: 'none', targetBundle: '' };
  }
  const ownBundle = normalizeOwnBundle(ownBundleName);

  // Split shell segments on common command separators / newlines so multiple `aa start`
  // invocations in one script can each be inspected accurately.
  let externalBundle = '';
  let hasImplicitExternalLaunch = false;
  let hasSelfLaunch = false;

  const aaStartRegex = /\baa\s+start\b([^\n;|&`]*)/g;
  let match: RegExpExecArray | null = aaStartRegex.exec(command);
  while (match !== null) {
    const argTail = match[1] ?? '';
    const bundleMatch = /(?:^|\s)(?:-b|--bundle)\s+('[^']*'|"[^"]*"|[^\s"'\\]+)/.exec(argTail);
    if (bundleMatch && bundleMatch[1]) {
      const target = stripShellQuotes(bundleMatch[1]);
      if (isSelfBundle(target, ownBundle)) {
        hasSelfLaunch = true;
      } else if (target.length > 0) {
        externalBundle = target;
      }
    } else if (/(?:^|\s)(?:-U|-A|--uri|--action)\s+\S+/.test(argTail)) {
      hasImplicitExternalLaunch = true;
    }
    match = aaStartRegex.exec(command);
  }

  if (externalBundle.length > 0 || hasImplicitExternalLaunch) {
    return { kind: 'start_external', targetBundle: externalBundle };
  }

  // Home key via uitest or uinput leaves Swai for the launcher.
  const isHomeKey = /\buitest\s+uiInput\s+keyEvent\s+(?:Home|1)\b/i.test(command) ||
    /\buinput\s+-K\b[^\n;|&`]*\s-(?:d|u)\s+1(?:\s|$)/.test(command);
  if (isHomeKey) {
    return { kind: 'start_external', targetBundle: '' };
  }

  // Direct UI interaction commands (tap/click/swipe/text/keyEvent).
  const hasDirectUiInput = /\buitest\s+uiInput\b/.test(command) ||
    /\buinput\s+-[TKMP]\b/.test(command);
  if (hasDirectUiInput) {
    return { kind: 'external_action', targetBundle: '' };
  }

  if (hasSelfLaunch) {
    return { kind: 'return_self', targetBundle: ownBundle };
  }

  return { kind: 'none', targetBundle: '' };
}

function classifySwaiUiScript(code: string, ownBundle: string): ExternalAutomationSignal {
  if (!/\bswai_ui\b/.test(code)) {
    return { kind: 'none', targetBundle: '' };
  }

  let externalLaunchBundle = '';
  let hasSelfLaunch = false;
  const launchCallRegex = /\.launch\(\s*(['"])([^'"]+)\1/g;
  let m: RegExpExecArray | null = launchCallRegex.exec(code);
  while (m !== null) {
    const target = (m[2] ?? '').trim();
    if (isSelfBundle(target, ownBundle)) {
      hasSelfLaunch = true;
    } else if (target.length > 0) {
      externalLaunchBundle = target;
    }
    m = launchCallRegex.exec(code);
  }

  const hasHomeCall = /\.home\(\s*\)/.test(code);
  const hasExternalUiCall = /\.(?:tap|click|wait_click|type_text|swipe|back|act|wait_until|wait_for|dismiss_if_present|judge|decide|check|locate_box)\s*\(/.test(code);

  if (externalLaunchBundle.length > 0) {
    return { kind: 'start_external', targetBundle: externalLaunchBundle };
  }
  if (hasHomeCall) {
    return { kind: 'start_external', targetBundle: '' };
  }
  if (hasExternalUiCall) {
    return { kind: 'external_action', targetBundle: '' };
  }
  if (hasSelfLaunch) {
    return { kind: 'return_self', targetBundle: ownBundle };
  }
  return { kind: 'none', targetBundle: '' };
}

/**
 * Classifies a DSH tool invocation into an external-app automation signal.
 */
export function classifyToolExternalAutomation(
  toolName: string,
  argsJson: string,
  ownBundleName: string = DEFAULT_OWN_BUNDLE
): ExternalAutomationSignal {
  const ownBundle = normalizeOwnBundle(ownBundleName);
  const name = (toolName ?? '').trim();

  if (name === 'jev_decide') {
    return { kind: 'external_action', targetBundle: '' };
  }

  let args: Record<string, Object> = {};
  try {
    if (argsJson && argsJson.trim().length > 0) {
      const parsed = JSON.parse(argsJson) as Object;
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        args = parsed as Record<string, Object>;
      }
    }
  } catch (_err) {
    args = {};
  }

  if (name === 'ui') {
    const action = typeof args['action'] === 'string' ? (args['action'] as string).trim() : '';
    const bundleName = typeof args['bundle_name'] === 'string' ? (args['bundle_name'] as string).trim() : '';
    const splitScreen = args['split_screen'] === true;

    // Swai-internal browser overlay & app inventory queries never control external apps.
    if (action === 'show_browser_overlay' || action === 'list_apps') {
      return { kind: 'none', targetBundle: '' };
    }

    if (action === 'launch_app') {
      if (isSelfBundle(bundleName, ownBundle)) {
        return { kind: 'return_self', targetBundle: ownBundle };
      }
      if (splitScreen) {
        return { kind: 'none', targetBundle: '' };
      }
      return { kind: 'start_external', targetBundle: bundleName };
    }

    if (action === 'home') {
      return { kind: 'start_external', targetBundle: '' };
    }

    if (action === 'run_sequence') {
      const steps = args['steps'];
      if (Array.isArray(steps)) {
        let externalBundle = '';
        let hasHomeStep = false;
        let hasOtherStep = false;
        let hasSelfLaunch = false;
        for (let i = 0; i < steps.length; i++) {
          const item = steps[i] as Record<string, Object>;
          if (!item || typeof item !== 'object') {
            continue;
          }
          const op = typeof item['op'] === 'string' ? (item['op'] as string).trim().toLowerCase() : '';
          if (op === 'launch') {
            const stepPkg = typeof item['bundle_name'] === 'string'
              ? (item['bundle_name'] as string).trim()
              : bundleName;
            if (isSelfBundle(stepPkg, ownBundle)) {
              hasSelfLaunch = true;
            } else {
              externalBundle = stepPkg;
            }
          } else if (op === 'home') {
            hasHomeStep = true;
          } else if (op.length > 0) {
            hasOtherStep = true;
          }
        }
        if (externalBundle.length > 0 || hasHomeStep) {
          return { kind: 'start_external', targetBundle: externalBundle };
        }
        if (hasOtherStep) {
          return {
            kind: 'external_action',
            targetBundle: isSelfBundle(bundleName, ownBundle) ? '' : bundleName
          };
        }
        if (hasSelfLaunch) {
          return { kind: 'return_self', targetBundle: ownBundle };
        }
      }
      return {
        kind: 'external_action',
        targetBundle: isSelfBundle(bundleName, ownBundle) ? '' : bundleName
      };
    }

    // Other UI actions (dump_tree, find_and_click, click_point, input_text, swipe, ocr, wait_for_ui, back)
    if (isSelfBundle(bundleName, ownBundle)) {
      return { kind: 'none', targetBundle: '' };
    }
    return { kind: 'external_action', targetBundle: bundleName };
  }

  if (name === 'bash') {
    const command = typeof args['command'] === 'string' ? (args['command'] as string) : '';
    return classifyShellAutomationCommand(command, ownBundle);
  }

  if (name === 'offline_code' || name === 'run_code') {
    const code = typeof args['code'] === 'string' ? (args['code'] as string) : '';
    if (code.trim().length === 0) {
      return { kind: 'none', targetBundle: '' };
    }
    const shellSignal = classifyShellAutomationCommand(code, ownBundle);
    if (shellSignal.kind === 'start_external' || shellSignal.kind === 'external_action') {
      return shellSignal;
    }
    const sdkSignal = classifySwaiUiScript(code, ownBundle);
    if (sdkSignal.kind !== 'none') {
      return sdkSignal;
    }
    if (shellSignal.kind === 'return_self') {
      return shellSignal;
    }
    return { kind: 'none', targetBundle: '' };
  }

  return { kind: 'none', targetBundle: '' };
}

export class AutomationPresenceTracker {
  private inBackground: boolean = false;
  private externalAppActive: boolean = false;
  private pendingExternalLaunchUntilMs: number = 0;
  private pendingLaunchTtlMs: number;

  constructor(pendingLaunchTtlMs: number = DEFAULT_PENDING_LAUNCH_TTL_MS) {
    this.pendingLaunchTtlMs = pendingLaunchTtlMs;
  }

  isInBackground(): boolean {
    return this.inBackground;
  }

  isExternalAppActive(nowMs: number = Date.now()): boolean {
    if (!this.externalAppActive) {
      return false;
    }
    if (!this.inBackground && this.pendingExternalLaunchUntilMs > 0 && nowMs > this.pendingExternalLaunchUntilMs) {
      this.externalAppActive = false;
      this.pendingExternalLaunchUntilMs = 0;
      return false;
    }
    return true;
  }

  hasPendingForegroundLaunch(nowMs: number = Date.now()): boolean {
    if (this.inBackground || !this.externalAppActive || this.pendingExternalLaunchUntilMs <= 0) {
      return false;
    }
    if (nowMs > this.pendingExternalLaunchUntilMs) {
      this.externalAppActive = false;
      this.pendingExternalLaunchUntilMs = 0;
      return false;
    }
    return true;
  }

  /**
   * Returns true iff floating surfaces should be displayed right now:
   * Swai MUST be in the background AND external app automation MUST be active.
   */
  shouldShowFloating(nowMs: number = Date.now()): boolean {
    return this.inBackground && this.isExternalAppActive(nowMs);
  }

  onTurnStart(): void {
    this.externalAppActive = false;
    this.pendingExternalLaunchUntilMs = 0;
  }

  onTurnEnd(): void {
    this.externalAppActive = false;
    this.pendingExternalLaunchUntilMs = 0;
  }

  onReturningToSelfApp(): void {
    this.externalAppActive = false;
    this.pendingExternalLaunchUntilMs = 0;
  }

  onExternalLaunchRequested(nowMs: number = Date.now()): void {
    this.externalAppActive = true;
    this.pendingExternalLaunchUntilMs = this.inBackground ? 0 : (nowMs + this.pendingLaunchTtlMs);
  }

  onExternalLaunchFailed(): void {
    if (!this.inBackground) {
      this.externalAppActive = false;
      this.pendingExternalLaunchUntilMs = 0;
    }
  }

  /**
   * Registers an in-place UI action (click/input/swipe/dump_tree/ocr/script_step/etc.).
   * Only arms external app mode if Swai is actually in the background (or has an active
   * pending foreground launch). Returns whether external app mode is active.
   */
  onExternalAction(nowMs: number = Date.now()): boolean {
    if (this.inBackground) {
      this.externalAppActive = true;
      this.pendingExternalLaunchUntilMs = 0;
      return true;
    }
    return this.hasPendingForegroundLaunch(nowMs);
  }

  /**
   * Swai entered foreground (returned by agent or user). Immediately drops external-app
   * automation state so exiting Swai later will NOT resurrect the floating overlay unless
   * a fresh external app operation is initiated.
   */
  onAppForeground(): void {
    this.inBackground = false;
    this.externalAppActive = false;
    this.pendingExternalLaunchUntilMs = 0;
  }

  /**
   * Swai moved to background. Returns true iff the floating overlay should appear.
   */
  onAppBackground(nowMs: number = Date.now()): boolean {
    this.inBackground = true;
    if (this.externalAppActive && this.pendingExternalLaunchUntilMs > 0) {
      if (nowMs <= this.pendingExternalLaunchUntilMs) {
        this.pendingExternalLaunchUntilMs = 0;
      } else {
        this.externalAppActive = false;
        this.pendingExternalLaunchUntilMs = 0;
      }
    }
    return this.externalAppActive;
  }

  reset(): void {
    this.inBackground = false;
    this.externalAppActive = false;
    this.pendingExternalLaunchUntilMs = 0;
  }
}
