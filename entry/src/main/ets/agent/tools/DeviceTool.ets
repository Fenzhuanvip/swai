/*
 * Native HarmonyOS Device & System Utility Tool (`device`).
 * Aggregates ACL-free system inspection & utility APIs:
 * - status / battery / network: batteryInfo, deviceInfo, net.connection, audio volume/ringer, power
 * - clipboard_set: pasteboard.setData (write-only, zero permission)
 * - vibrate / stop_vibrate: @kit.SensorServiceKit vibrator (ohos.permission.VIBRATE, system_grant)
 * - keep_screen_on / window_brightness: mainWindow controls
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { audio } from '@kit.AudioKit';
import { batteryInfo, BusinessError, deviceInfo, pasteboard, power } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { vibrator } from '@kit.SensorServiceKit';
import type window from '@ohos.window';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';
import { formatLocalIso } from './CalendarTool';

const DOMAIN: number = 0x3F00;
const TAG: string = 'DeviceTool';

export interface BatterySnapshot {
  soc: number;
  chargingStatus: string;
  pluggedType: string;
  healthStatus: string;
  temperatureC: number;
  voltageMv: number;
  isPresent: boolean;
  technology: string;
}

export interface DeviceInfoSnapshot {
  deviceType: string;
  brand: string;
  manufacture: string;
  marketName: string;
  productModel: string;
  displayVersion: string;
  osFullName: string;
  sdkApiVersion: number;
}

export interface NetworkSnapshot {
  hasDefaultNet: boolean;
  bearerTypes: string[];
  interfaceName: string;
  ipAddresses: string[];
  dnsServers: string[];
  error?: string;
}

export interface AudioSnapshot {
  ringerMode: string;
  mediaVolume?: number;
  ringtoneVolume?: number;
  alarmVolume?: number;
  error?: string;
}

export interface PowerSnapshot {
  isScreenActive: boolean;
  powerMode: string;
  localTimeIso: string;
  epochMs: number;
}

export interface DeviceServiceProvider {
  getBattery(): BatterySnapshot;
  getDeviceInfo(): DeviceInfoSnapshot;
  getNetwork(): NetworkSnapshot;
  getAudio(): AudioSnapshot;
  getPower(): PowerSnapshot;
  setClipboard(mimeType: string, text: string): Promise<void>;
  vibrateTime(durationMs: number, usage: vibrator.Usage): Promise<void>;
  vibratePreset(effectId: string, count: number, usage: vibrator.Usage): Promise<void>;
  stopVibration(): Promise<void>;
  setWindowKeepScreenOn(enabled: boolean): Promise<void>;
  setWindowBrightness(brightness: number): Promise<void>;
}

interface DeviceStatusPayload {
  ok: boolean;
  action: string;
  battery: BatterySnapshot;
  device: DeviceInfoSnapshot;
  network: NetworkSnapshot;
  audio: AudioSnapshot;
  power: PowerSnapshot;
}

interface BatteryActionPayload {
  ok: boolean;
  action: string;
  battery: BatterySnapshot;
}

interface NetworkActionPayload {
  ok: boolean;
  action: string;
  network: NetworkSnapshot;
}

interface ClipboardActionPayload {
  ok: boolean;
  action: string;
  mimeType: string;
  length: number;
}

interface VibrateActionPayload {
  ok: boolean;
  action: string;
  mode: string;
  durationMs?: number;
  effectId?: string;
  count?: number;
  usage: string;
}

interface SimpleOkPayload {
  ok: boolean;
  action: string;
  enabled?: boolean;
  brightness?: number;
  followSystem?: boolean;
}

function formatChargeState(state: batteryInfo.BatteryChargeState): string {
  switch (state) {
    case batteryInfo.BatteryChargeState.ENABLE:
      return 'charging';
    case batteryInfo.BatteryChargeState.DISABLE:
      return 'discharging';
    case batteryInfo.BatteryChargeState.FULL:
      return 'full';
    case batteryInfo.BatteryChargeState.NONE:
    default:
      return 'none';
  }
}

function formatPluggedType(plugged: batteryInfo.BatteryPluggedType): string {
  switch (plugged) {
    case batteryInfo.BatteryPluggedType.AC:
      return 'ac';
    case batteryInfo.BatteryPluggedType.USB:
      return 'usb';
    case batteryInfo.BatteryPluggedType.WIRELESS:
      return 'wireless';
    case batteryInfo.BatteryPluggedType.NONE:
    default:
      return 'none';
  }
}

function formatHealthStatus(health: batteryInfo.BatteryHealthState): string {
  switch (health) {
    case batteryInfo.BatteryHealthState.GOOD:
      return 'good';
    case batteryInfo.BatteryHealthState.OVERHEAT:
      return 'overheat';
    case batteryInfo.BatteryHealthState.OVERVOLTAGE:
      return 'overvoltage';
    case batteryInfo.BatteryHealthState.COLD:
      return 'cold';
    case batteryInfo.BatteryHealthState.DEAD:
      return 'dead';
    case batteryInfo.BatteryHealthState.UNKNOWN:
    default:
      return 'unknown';
  }
}

function formatBearerType(bearer: connection.NetBearType): string {
  switch (bearer) {
    case connection.NetBearType.BEARER_CELLULAR:
      return 'cellular';
    case connection.NetBearType.BEARER_WIFI:
      return 'wifi';
    case connection.NetBearType.BEARER_BLUETOOTH:
      return 'bluetooth';
    case connection.NetBearType.BEARER_ETHERNET:
      return 'ethernet';
    case connection.NetBearType.BEARER_VPN:
      return 'vpn';
    default:
      return `bearer_${bearer}`;
  }
}

function formatRingerMode(mode: audio.AudioRingMode): string {
  switch (mode) {
    case audio.AudioRingMode.RINGER_MODE_SILENT:
      return 'silent';
    case audio.AudioRingMode.RINGER_MODE_VIBRATE:
      return 'vibrate';
    case audio.AudioRingMode.RINGER_MODE_NORMAL:
      return 'normal';
    default:
      return `mode_${mode}`;
  }
}

function formatPowerMode(mode: power.DevicePowerMode): string {
  switch (mode) {
    case power.DevicePowerMode.MODE_NORMAL:
      return 'normal';
    case power.DevicePowerMode.MODE_POWER_SAVE:
      return 'power_save';
    case power.DevicePowerMode.MODE_PERFORMANCE:
      return 'performance';
    case power.DevicePowerMode.MODE_EXTREME_POWER_SAVE:
      return 'extreme_power_save';
    case power.DevicePowerMode.MODE_CUSTOM_POWER_SAVE:
      return 'custom_power_save';
    default:
      return `mode_${mode}`;
  }
}

const VALID_VIBRATE_USAGES: string[] = [
  'unknown',
  'alarm',
  'ring',
  'notification',
  'communication',
  'touch',
  'media',
  'physicalFeedback',
  'simulateReality'
];

export function parseVibrateUsage(raw: Object | undefined): vibrator.Usage {
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    for (let i = 0; i < VALID_VIBRATE_USAGES.length; i++) {
      if (VALID_VIBRATE_USAGES[i] === trimmed) {
        return trimmed as vibrator.Usage;
      }
    }
  }
  return 'physicalFeedback';
}

export function resolveClipboardMimeType(raw: Object | undefined): string {
  if (typeof raw !== 'string') {
    return pasteboard.MIMETYPE_TEXT_PLAIN;
  }
  const lower = raw.trim().toLowerCase();
  if (lower === 'html' || lower === 'text/html') {
    return pasteboard.MIMETYPE_TEXT_HTML;
  }
  if (lower === 'uri' || lower === 'text/uri') {
    return pasteboard.MIMETYPE_TEXT_URI;
  }
  return pasteboard.MIMETYPE_TEXT_PLAIN;
}

class DefaultDeviceProvider implements DeviceServiceProvider {
  private getMainWindow(): window.Window | null {
    const win = AppStorage.get<window.Window>('mainWindow');
    return win ?? null;
  }

  getBattery(): BatterySnapshot {
    const rawTemp = batteryInfo.batteryTemperature;
    // HarmonyOS batteryTemperature is in 0.1 degree Celsius units (e.g. 315 => 31.5 C)
    const tempC = Math.round(rawTemp) / 10;
    const rawVoltage = batteryInfo.voltage;
    // HarmonyOS voltage is in microvolts (uV) when > 100000, convert to mV
    const voltageMv = rawVoltage > 100000 ? Math.round(rawVoltage / 1000) : rawVoltage;
    return {
      soc: batteryInfo.batterySOC,
      chargingStatus: formatChargeState(batteryInfo.chargingStatus),
      pluggedType: formatPluggedType(batteryInfo.pluggedType),
      healthStatus: formatHealthStatus(batteryInfo.healthStatus),
      temperatureC: tempC,
      voltageMv: voltageMv,
      isPresent: batteryInfo.isBatteryPresent,
      technology: batteryInfo.technology ?? ''
    };
  }

  getDeviceInfo(): DeviceInfoSnapshot {
    return {
      deviceType: deviceInfo.deviceType ?? '',
      brand: deviceInfo.brand ?? '',
      manufacture: deviceInfo.manufacture ?? '',
      marketName: deviceInfo.marketName ?? '',
      productModel: deviceInfo.productModel ?? '',
      displayVersion: deviceInfo.displayVersion ?? '',
      osFullName: deviceInfo.osFullName ?? '',
      sdkApiVersion: deviceInfo.sdkApiVersion
    };
  }

  getNetwork(): NetworkSnapshot {
    try {
      const hasDefault = connection.hasDefaultNetSync();
      if (!hasDefault) {
        return {
          hasDefaultNet: false,
          bearerTypes: [],
          interfaceName: '',
          ipAddresses: [],
          dnsServers: []
        };
      }
      const netHandle = connection.getDefaultNetSync();
      const bearerTypes: string[] = [];
      try {
        const caps = connection.getNetCapabilitiesSync(netHandle);
        if (caps && Array.isArray(caps.bearerTypes)) {
          for (let i = 0; i < caps.bearerTypes.length; i++) {
            bearerTypes.push(formatBearerType(caps.bearerTypes[i]));
          }
        }
      } catch (_capErr) {
        // ignore capability query failure
      }
      let interfaceName = '';
      const ipAddresses: string[] = [];
      const dnsServers: string[] = [];
      try {
        const props = connection.getConnectionPropertiesSync(netHandle);
        if (props) {
          interfaceName = props.interfaceName ?? '';
          if (Array.isArray(props.linkAddresses)) {
            for (let i = 0; i < props.linkAddresses.length; i++) {
              const addr = props.linkAddresses[i]?.address?.address;
              if (addr && addr.length > 0) {
                ipAddresses.push(addr);
              }
            }
          }
          if (Array.isArray(props.dnses)) {
            for (let i = 0; i < props.dnses.length; i++) {
              const dns = props.dnses[i]?.address;
              if (dns && dns.length > 0) {
                dnsServers.push(dns);
              }
            }
          }
        }
      } catch (_propErr) {
        // ignore connection properties failure
      }
      return {
        hasDefaultNet: true,
        bearerTypes: bearerTypes,
        interfaceName: interfaceName,
        ipAddresses: ipAddresses,
        dnsServers: dnsServers
      };
    } catch (err) {
      const bErr = err as BusinessError;
      return {
        hasDefaultNet: false,
        bearerTypes: [],
        interfaceName: '',
        ipAddresses: [],
        dnsServers: [],
        error: `${bErr?.message ?? err}`
      };
    }
  }

  getAudio(): AudioSnapshot {
    try {
      const audioMgr = audio.getAudioManager();
      const volMgr = audioMgr.getVolumeManager();
      const groupMgr = volMgr.getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
      const ringerMode = formatRingerMode(groupMgr.getRingerModeSync());
      let mediaVolume: number | undefined = undefined;
      let ringtoneVolume: number | undefined = undefined;
      let alarmVolume: number | undefined = undefined;
      try {
        mediaVolume = groupMgr.getVolumeSync(audio.AudioVolumeType.MEDIA);
      } catch (_e1) {}
      try {
        ringtoneVolume = groupMgr.getVolumeSync(audio.AudioVolumeType.RINGTONE);
      } catch (_e2) {}
      try {
        alarmVolume = groupMgr.getVolumeSync(audio.AudioVolumeType.ALARM);
      } catch (_e3) {}
      return {
        ringerMode: ringerMode,
        mediaVolume: mediaVolume,
        ringtoneVolume: ringtoneVolume,
        alarmVolume: alarmVolume
      };
    } catch (err) {
      const bErr = err as BusinessError;
      return {
        ringerMode: 'unknown',
        error: `${bErr?.message ?? err}`
      };
    }
  }

  getPower(): PowerSnapshot {
    let isActive = true;
    let powerMode = 'normal';
    try {
      isActive = power.isActive();
    } catch (_e1) {}
    try {
      powerMode = formatPowerMode(power.getPowerMode());
    } catch (_e2) {}
    const nowMs = Date.now();
    return {
      isScreenActive: isActive,
      powerMode: powerMode,
      localTimeIso: formatLocalIso(nowMs),
      epochMs: nowMs
    };
  }

  async setClipboard(mimeType: string, text: string): Promise<void> {
    const data = pasteboard.createData(mimeType, text);
    const sysBoard = pasteboard.getSystemPasteboard();
    await sysBoard.setData(data);
  }

  async vibrateTime(durationMs: number, usage: vibrator.Usage): Promise<void> {
    const effect: vibrator.VibrateTime = {
      type: 'time',
      duration: durationMs
    };
    const attr: vibrator.VibrateAttribute = {
      id: 0,
      usage: usage
    };
    try {
      await vibrator.startVibration(effect, attr);
    } catch (err) {
      const bErr = err as BusinessError;
      // On HarmonyOS in silent mode, notification/alarm/ring usages fail with 14600101;
      // fall back to physicalFeedback so haptic feedback still works reliably.
      if (bErr?.code === 14600101 && usage !== 'physicalFeedback') {
        const fallbackAttr: vibrator.VibrateAttribute = { id: 0, usage: 'physicalFeedback' };
        await vibrator.startVibration(effect, fallbackAttr);
        return;
      }
      throw err as Error;
    }
  }

  async vibratePreset(effectId: string, count: number, usage: vibrator.Usage): Promise<void> {
    const effect: vibrator.VibratePreset = {
      type: 'preset',
      effectId: effectId,
      count: count
    };
    const attr: vibrator.VibrateAttribute = {
      id: 0,
      usage: usage
    };
    try {
      await vibrator.startVibration(effect, attr);
    } catch (err) {
      const bErr = err as BusinessError;
      if (bErr?.code === 14600101 && usage !== 'physicalFeedback') {
        const fallbackAttr: vibrator.VibrateAttribute = { id: 0, usage: 'physicalFeedback' };
        await vibrator.startVibration(effect, fallbackAttr);
        return;
      }
      throw err as Error;
    }
  }

  async stopVibration(): Promise<void> {
    await vibrator.stopVibration();
  }

  async setWindowKeepScreenOn(enabled: boolean): Promise<void> {
    const win = this.getMainWindow();
    if (!win) {
      throw new Error('Main window is unavailable; open Swai foreground window first.');
    }
    await win.setWindowKeepScreenOn(enabled);
  }

  async setWindowBrightness(brightness: number): Promise<void> {
    const win = this.getMainWindow();
    if (!win) {
      throw new Error('Main window is unavailable; open Swai foreground window first.');
    }
    await win.setWindowBrightness(brightness);
  }
}

export class DeviceTool {
  private static readonly defaultProvider: DefaultDeviceProvider = new DefaultDeviceProvider();
  private static customProvider: DeviceServiceProvider | null = null;

  static setCustomProvider(provider: DeviceServiceProvider | null): void {
    DeviceTool.customProvider = provider;
  }

  private static getProvider(): DeviceServiceProvider {
    return DeviceTool.customProvider ?? DeviceTool.defaultProvider;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Device operation: "status", "battery", "network", "clipboard_set", "vibrate", "stop_vibrate", "keep_screen_on", or "window_brightness".'
      ),
      'text': new ToolProperty('string', 'Text content to write to the system clipboard (action="clipboard_set").'),
      'mime_type': new ToolProperty('string', 'Optional clipboard MIME type: "plain" (default), "html", or "uri".'),
      'duration_ms': new ToolProperty('number', 'Vibration duration in ms (10-5000, default 200) for action="vibrate".'),
      'preset_id': new ToolProperty('string', 'Optional preset haptic effectId (e.g. "haptic.clock.timer") for action="vibrate".'),
      'count': new ToolProperty('number', 'Optional repeat count (1-10) when preset_id is specified.'),
      'usage': new ToolProperty('string', 'Vibration usage: "notification" (default), "alarm", "ring", "touch", "media".'),
      'enabled': new ToolProperty('boolean', 'Whether to keep the app screen awake (action="keep_screen_on").'),
      'brightness': new ToolProperty('number', 'App window brightness in [0.0, 1.0], or -1 to follow system default (action="window_brightness").')
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'device',
      'Inspect HarmonyOS device/battery/network/audio/power status, write text to system clipboard, trigger haptic vibration, and adjust app window keep-screen-on or brightness.',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'device',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'device',
      output: output,
      isError: false
    };
  }

  private static normalizeAction(raw: Object | undefined): string {
    if (typeof raw !== 'string') {
      return '';
    }
    const lower = raw.trim().toLowerCase();
    if (lower === 'info' || lower === 'get_status' || lower === 'system_info') {
      return 'status';
    }
    if (lower === 'copy' || lower === 'set_clipboard' || lower === 'clipboard') {
      return 'clipboard_set';
    }
    if (lower === 'set_brightness' || lower === 'brightness') {
      return 'window_brightness';
    }
    if (lower === 'keep_awake' || lower === 'screen_on') {
      return 'keep_screen_on';
    }
    return lower;
  }

  private static formatError(action: string, err: Object): string {
    const bErr = err as BusinessError;
    const code = typeof bErr?.code === 'number' ? bErr.code : -1;
    const msg = typeof bErr?.message === 'string' && bErr.message.length > 0 ? bErr.message : `${err}`;
    if (code === 201) {
      return `Permission denied (201) during device.${action}: ${msg}`;
    }
    return code > 0 ? `device.${action} failed (code ${code}): ${msg}` : `device.${action} failed: ${msg}`;
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = DeviceTool.normalizeAction(args['action']);
    if (action.length === 0) {
      return DeviceTool.fail(
        toolCallId,
        'Missing required parameter "action" (expected: status, battery, network, clipboard_set, vibrate, stop_vibrate, keep_screen_on, window_brightness).'
      );
    }

    const provider = DeviceTool.getProvider();
    try {
      if (action === 'status') {
        const payload: DeviceStatusPayload = {
          ok: true,
          action: 'status',
          battery: provider.getBattery(),
          device: provider.getDeviceInfo(),
          network: provider.getNetwork(),
          audio: provider.getAudio(),
          power: provider.getPower()
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'battery') {
        const payload: BatteryActionPayload = {
          ok: true,
          action: 'battery',
          battery: provider.getBattery()
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'network') {
        const payload: NetworkActionPayload = {
          ok: true,
          action: 'network',
          network: provider.getNetwork()
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'clipboard_set') {
        const rawText = args['text'] ?? args['content'];
        if (typeof rawText !== 'string' || rawText.length === 0) {
          return DeviceTool.fail(toolCallId, 'Missing required non-empty parameter "text" for action="clipboard_set".');
        }
        const mimeType = resolveClipboardMimeType(args['mime_type'] ?? args['mimeType']);
        await provider.setClipboard(mimeType, rawText);
        hilog.info(DOMAIN, TAG, 'clipboard_set succeeded (mime=%{public}s len=%{public}d)', mimeType, rawText.length);
        const payload: ClipboardActionPayload = {
          ok: true,
          action: 'clipboard_set',
          mimeType: mimeType,
          length: rawText.length
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'vibrate') {
        const usage = parseVibrateUsage(args['usage']);
        const rawPreset = args['preset_id'] ?? args['effect_id'];
        if (typeof rawPreset === 'string' && rawPreset.trim().length > 0) {
          const rawCount = Number(args['count'] ?? 1);
          const count = Number.isFinite(rawCount) ? Math.min(10, Math.max(1, Math.round(rawCount))) : 1;
          await provider.vibratePreset(rawPreset.trim(), count, usage);
          const payload: VibrateActionPayload = {
            ok: true,
            action: 'vibrate',
            mode: 'preset',
            effectId: rawPreset.trim(),
            count: count,
            usage: usage
          };
          return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
        }

        const rawDur = args['duration_ms'] ?? args['duration'];
        let durationMs = 200;
        if (rawDur !== undefined && rawDur !== null) {
          const parsedDur = Number(rawDur);
          if (!Number.isFinite(parsedDur) || parsedDur < 10 || parsedDur > 5000) {
            return DeviceTool.fail(toolCallId, 'Parameter "duration_ms" must be a number between 10 and 5000.');
          }
          durationMs = Math.round(parsedDur);
        }
        await provider.vibrateTime(durationMs, usage);
        const payload: VibrateActionPayload = {
          ok: true,
          action: 'vibrate',
          mode: 'time',
          durationMs: durationMs,
          usage: usage
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'stop_vibrate') {
        await provider.stopVibration();
        const payload: SimpleOkPayload = {
          ok: true,
          action: 'stop_vibrate'
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'keep_screen_on') {
        const rawEnabled = args['enabled'];
        if (typeof rawEnabled !== 'boolean') {
          return DeviceTool.fail(toolCallId, 'Missing required boolean parameter "enabled" for action="keep_screen_on".');
        }
        await provider.setWindowKeepScreenOn(rawEnabled);
        const payload: SimpleOkPayload = {
          ok: true,
          action: 'keep_screen_on',
          enabled: rawEnabled
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'window_brightness') {
        const rawVal = args['brightness'];
        const val = Number(rawVal);
        if (rawVal === undefined || rawVal === null || !Number.isFinite(val)) {
          return DeviceTool.fail(
            toolCallId,
            'Missing required numeric parameter "brightness" (0.0 to 1.0, or -1 to follow system default).'
          );
        }
        if (val !== -1 && (val < 0 || val > 1)) {
          return DeviceTool.fail(
            toolCallId,
            'Parameter "brightness" must be between 0.0 and 1.0, or -1 to restore system default.'
          );
        }
        await provider.setWindowBrightness(val);
        const payload: SimpleOkPayload = {
          ok: true,
          action: 'window_brightness',
          brightness: val,
          followSystem: val === -1
        };
        return DeviceTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      return DeviceTool.fail(
        toolCallId,
        `Unknown device action "${action}". Supported actions: status, battery, network, clipboard_set, vibrate, stop_vibrate, keep_screen_on, window_brightness.`
      );
    } catch (err) {
      return DeviceTool.fail(toolCallId, DeviceTool.formatError(action, err as Object));
    }
  }
}
