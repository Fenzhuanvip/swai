/*
 * Native HarmonyOS Torch / Flashlight Tool (`torch`).
 * Controls the device rear flashlight via @kit.CameraKit (@ohos.multimedia.camera)
 * without requiring ohos.permission.CAMERA:
 * - status: query hardware support, supported modes, current mode, and cached status telemetry
 * - on / off / auto / toggle / set: switch TorchMode with hardware & mode support guards
 * - Graceful error diagnostics for 7400102 (camera busy / background restriction) and 7400201 (service reset)
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { camera } from '@kit.CameraKit';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';

const DOMAIN: number = 0x3F00;
const TAG: string = 'TorchTool';

export interface TorchStatusTelemetry {
  isTorchAvailable: boolean;
  isTorchActive: boolean;
  torchLevel: number;
}

export interface TorchManagerHandle {
  isTorchSupported(): boolean;
  isTorchModeSupported(mode: camera.TorchMode): boolean;
  getTorchMode(): camera.TorchMode;
  setTorchMode(mode: camera.TorchMode): void;
  getLastTelemetry(): TorchStatusTelemetry | null;
  dispose(): void;
}

export interface TorchServiceProvider {
  getManager(): TorchManagerHandle | null;
  resetManager(): void;
}

interface SerializedTorchState {
  ok: boolean;
  action: string;
  supported: boolean;
  mode: string;
  previousMode?: string;
  supportedModes: string[];
  isActive: boolean;
  isAvailable?: boolean;
  torchLevel?: number;
}

class NativeTorchManagerHandle implements TorchManagerHandle {
  private readonly raw: camera.CameraManager;
  private lastTelemetry: TorchStatusTelemetry | null = null;
  private statusCallback: ((err: BusinessError, info: camera.TorchStatusInfo) => void) | null = null;

  constructor(raw: camera.CameraManager) {
    this.raw = raw;
    this.attachStatusListener();
  }

  private attachStatusListener(): void {
    try {
      const cb = (err: BusinessError, info: camera.TorchStatusInfo): void => {
        if (err) {
          hilog.warn(DOMAIN, TAG, 'torchStatusChange callback error: code=%{public}d msg=%{public}s',
            err.code ?? -1, err.message ?? '');
          return;
        }
        if (info) {
          this.lastTelemetry = {
            isTorchAvailable: Boolean(info.isTorchAvailable),
            isTorchActive: Boolean(info.isTorchActive),
            torchLevel: typeof info.torchLevel === 'number' && Number.isFinite(info.torchLevel)
              ? info.torchLevel
              : 0
          };
        }
      };
      this.statusCallback = cb;
      this.raw.on('torchStatusChange', cb);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to register torchStatusChange listener: %{public}s', `${err}`);
      this.statusCallback = null;
    }
  }

  isTorchSupported(): boolean {
    return this.raw.isTorchSupported();
  }

  isTorchModeSupported(mode: camera.TorchMode): boolean {
    return this.raw.isTorchModeSupported(mode);
  }

  getTorchMode(): camera.TorchMode {
    return this.raw.getTorchMode();
  }

  setTorchMode(mode: camera.TorchMode): void {
    this.raw.setTorchMode(mode);
  }

  getLastTelemetry(): TorchStatusTelemetry | null {
    return this.lastTelemetry;
  }

  dispose(): void {
    if (this.statusCallback !== null) {
      try {
        this.raw.off('torchStatusChange', this.statusCallback);
      } catch (_offErr) {
        // ignore listener cleanup errors on dead camera service
      }
      this.statusCallback = null;
    }
    this.lastTelemetry = null;
  }
}

class DefaultTorchProvider implements TorchServiceProvider {
  private cachedManager: TorchManagerHandle | null = null;

  private getAbilityContext(): common.UIAbilityContext | null {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ?? null;
  }

  getManager(): TorchManagerHandle | null {
    if (this.cachedManager !== null) {
      return this.cachedManager;
    }
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return null;
    }
    const rawMgr = camera.getCameraManager(ctx);
    this.cachedManager = new NativeTorchManagerHandle(rawMgr);
    return this.cachedManager;
  }

  resetManager(): void {
    if (this.cachedManager !== null) {
      this.cachedManager.dispose();
      this.cachedManager = null;
    }
  }
}

export function formatTorchMode(mode: camera.TorchMode): string {
  switch (mode) {
    case camera.TorchMode.ON:
      return 'on';
    case camera.TorchMode.AUTO:
      return 'auto';
    case camera.TorchMode.OFF:
    default:
      return 'off';
  }
}

export function parseTorchMode(raw: Object | undefined): camera.TorchMode | null {
  if (typeof raw === 'number') {
    if (raw === 0) {
      return camera.TorchMode.OFF;
    }
    if (raw === 1) {
      return camera.TorchMode.ON;
    }
    if (raw === 2) {
      return camera.TorchMode.AUTO;
    }
    return null;
  }
  if (typeof raw === 'boolean') {
    return raw ? camera.TorchMode.ON : camera.TorchMode.OFF;
  }
  if (typeof raw === 'string') {
    const lower = raw.trim().toLowerCase();
    if (lower === 'off' || lower === '0' || lower === 'false' || lower === 'close' || lower === 'disable') {
      return camera.TorchMode.OFF;
    }
    if (lower === 'on' || lower === '1' || lower === 'true' || lower === 'open' || lower === 'enable') {
      return camera.TorchMode.ON;
    }
    if (lower === 'auto' || lower === '2') {
      return camera.TorchMode.AUTO;
    }
  }
  return null;
}

export class TorchTool {
  private static readonly defaultProvider: DefaultTorchProvider = new DefaultTorchProvider();
  private static customProvider: TorchServiceProvider | null = null;

  static setCustomProvider(provider: TorchServiceProvider | null): void {
    TorchTool.customProvider = provider;
  }

  private static getProvider(): TorchServiceProvider {
    return TorchTool.customProvider ?? TorchTool.defaultProvider;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Torch operation to perform: "status", "on", "off", "toggle", "auto", or "set".'
      ),
      'mode': new ToolProperty(
        'string',
        'Target torch mode when action="set": "on", "off", or "auto".'
      )
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'torch',
      'Control HarmonyOS device flashlight / torch via Camera Kit (@kit.CameraKit) without requiring camera permission.',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'torch',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'torch',
      output: output,
      isError: false
    };
  }

  private static normalizeAction(raw: Object | undefined): string {
    if (typeof raw !== 'string') {
      return '';
    }
    const lower = raw.trim().toLowerCase();
    if (lower === 'get_status' || lower === 'state' || lower === 'get' || lower === 'query') {
      return 'status';
    }
    if (lower === 'open' || lower === 'turn_on' || lower === 'enable') {
      return 'on';
    }
    if (lower === 'close' || lower === 'turn_off' || lower === 'disable') {
      return 'off';
    }
    if (lower === 'set_mode') {
      return 'set';
    }
    return lower;
  }

  private static collectSupportedModes(mgr: TorchManagerHandle): string[] {
    const candidates: camera.TorchMode[] = [
      camera.TorchMode.OFF,
      camera.TorchMode.ON,
      camera.TorchMode.AUTO
    ];
    const supported: string[] = [];
    for (let i = 0; i < candidates.length; i++) {
      const m = candidates[i];
      try {
        if (mgr.isTorchModeSupported(m)) {
          supported.push(formatTorchMode(m));
        }
      } catch (_e) {
        // skip unsupported probe errors
      }
    }
    return supported;
  }

  private static buildStatePayload(
    action: string,
    mgr: TorchManagerHandle,
    supported: boolean,
    previousMode?: camera.TorchMode
  ): SerializedTorchState {
    let currentMode: camera.TorchMode = camera.TorchMode.OFF;
    if (supported) {
      currentMode = mgr.getTorchMode();
    }
    const telemetry = mgr.getLastTelemetry();
    const state: SerializedTorchState = {
      ok: true,
      action: action,
      supported: supported,
      mode: formatTorchMode(currentMode),
      supportedModes: supported ? TorchTool.collectSupportedModes(mgr) : [],
      isActive: currentMode === camera.TorchMode.ON || (telemetry !== null && telemetry.isTorchActive)
    };
    if (previousMode !== undefined) {
      state.previousMode = formatTorchMode(previousMode);
    }
    if (telemetry !== null) {
      state.isAvailable = telemetry.isTorchAvailable;
      state.torchLevel = telemetry.torchLevel;
    }
    return state;
  }

  private static formatCameraError(err: Object, provider: TorchServiceProvider): string {
    const bErr = err as BusinessError;
    const code = typeof bErr?.code === 'number' ? bErr.code : -1;
    const msg = typeof bErr?.message === 'string' && bErr.message.length > 0 ? bErr.message : `${err}`;

    if (code === 7400102) {
      return `Torch operation not allowed (7400102): ${msg}. The rear camera may be in use by another app or Swai is restricted while in the background. Close active camera apps or bring Swai to the foreground and retry.`;
    }
    if (code === 7400201) {
      provider.resetManager();
      return `Camera service fatal error (7400201): ${msg}. CameraManager handle has been reset; please retry.`;
    }
    if (code === 7400101) {
      return `Invalid torch parameter (7400101): ${msg}`;
    }
    return code > 0 ? `Torch operation failed (code ${code}): ${msg}` : `Torch operation failed: ${msg}`;
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = TorchTool.normalizeAction(args['action']);
    if (action.length === 0) {
      return TorchTool.fail(toolCallId, 'Missing required parameter "action" (expected: status, on, off, toggle, auto, set).');
    }

    const provider = TorchTool.getProvider();
    let mgr: TorchManagerHandle | null = null;
    try {
      mgr = provider.getManager();
    } catch (err) {
      return TorchTool.fail(toolCallId, TorchTool.formatCameraError(err as Object, provider));
    }

    if (!mgr) {
      return TorchTool.fail(
        toolCallId,
        'UIAbilityContext is unavailable; open Swai foreground window before controlling the torch.'
      );
    }

    try {
      const supported = mgr.isTorchSupported();

      if (action === 'status') {
        const payload = TorchTool.buildStatePayload('status', mgr, supported);
        return TorchTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (!supported) {
        return TorchTool.fail(toolCallId, 'This device does not have a supported torch / flashlight hardware.');
      }

      let targetMode: camera.TorchMode | null = null;
      const previousMode = mgr.getTorchMode();

      if (action === 'on') {
        targetMode = camera.TorchMode.ON;
      } else if (action === 'off') {
        targetMode = camera.TorchMode.OFF;
      } else if (action === 'auto') {
        targetMode = camera.TorchMode.AUTO;
      } else if (action === 'toggle') {
        targetMode = previousMode === camera.TorchMode.ON ? camera.TorchMode.OFF : camera.TorchMode.ON;
      } else if (action === 'set') {
        targetMode = parseTorchMode(args['mode'] ?? args['state']);
        if (targetMode === null) {
          return TorchTool.fail(
            toolCallId,
            'Missing or invalid parameter "mode" for action="set" (expected: "on", "off", or "auto").'
          );
        }
      } else {
        return TorchTool.fail(
          toolCallId,
          `Unknown torch action "${action}". Supported actions: status, on, off, toggle, auto, set.`
        );
      }

      if (!mgr.isTorchModeSupported(targetMode)) {
        return TorchTool.fail(
          toolCallId,
          `Torch mode "${formatTorchMode(targetMode)}" is not supported on this device. Supported modes: ${TorchTool.collectSupportedModes(mgr).join(', ') || 'none'}.`
        );
      }

      mgr.setTorchMode(targetMode);
      hilog.info(DOMAIN, TAG, 'setTorchMode(%{public}s) succeeded (prev=%{public}s)',
        formatTorchMode(targetMode), formatTorchMode(previousMode));

      const payload = TorchTool.buildStatePayload(action, mgr, true, previousMode);
      return TorchTool.ok(toolCallId, JSON.stringify(payload, null, 2));
    } catch (err) {
      return TorchTool.fail(toolCallId, TorchTool.formatCameraError(err as Object, provider));
    }
  }
}
