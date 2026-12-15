/*
 * Unit tests for DeviceTool (`device` native service) and ToolRegistry integration.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import { vibrator } from '@kit.SensorServiceKit';
import {
  AudioSnapshot,
  BatterySnapshot,
  DeviceInfoSnapshot,
  DeviceServiceProvider,
  DeviceTool,
  NetworkSnapshot,
  parseVibrateUsage,
  PowerSnapshot,
  resolveClipboardMimeType
} from '../main/ets/agent/tools/DeviceTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

class MockDeviceProvider implements DeviceServiceProvider {
  public lastClipboardMime: string = '';
  public lastClipboardText: string = '';
  public lastVibrateDuration: number = 0;
  public lastVibratePreset: string = '';
  public lastVibrateUsage: string = '';
  public stopVibrateCalls: number = 0;
  public keepScreenOnState: boolean = false;
  public brightnessValue: number = -1;

  getBattery(): BatterySnapshot {
    return {
      soc: 84,
      chargingStatus: 'charging',
      pluggedType: 'usb',
      healthStatus: 'good',
      temperatureC: 31.5,
      voltageMv: 4210,
      isPresent: true,
      technology: 'Li-ion'
    };
  }

  getDeviceInfo(): DeviceInfoSnapshot {
    return {
      deviceType: 'phone',
      brand: 'HUAWEI',
      manufacture: 'HUAWEI',
      marketName: 'MockPhone',
      productModel: 'MOCK-01',
      displayVersion: 'HarmonyOS 6.0.2',
      osFullName: 'OpenHarmony-6.0.2',
      sdkApiVersion: 22
    };
  }

  getNetwork(): NetworkSnapshot {
    return {
      hasDefaultNet: true,
      bearerTypes: ['wifi'],
      interfaceName: 'wlan0',
      ipAddresses: ['192.168.1.42'],
      dnsServers: ['192.168.1.1']
    };
  }

  getAudio(): AudioSnapshot {
    return {
      ringerMode: 'normal',
      mediaVolume: 8,
      ringtoneVolume: 6,
      alarmVolume: 10
    };
  }

  getPower(): PowerSnapshot {
    return {
      isScreenActive: true,
      powerMode: 'normal',
      localTimeIso: '2026-12-14T15:00:00+08:00',
      epochMs: 1797231600000
    };
  }

  async setClipboard(mimeType: string, text: string): Promise<void> {
    this.lastClipboardMime = mimeType;
    this.lastClipboardText = text;
  }

  async vibrateTime(durationMs: number, usage: vibrator.Usage): Promise<void> {
    this.lastVibrateDuration = durationMs;
    this.lastVibrateUsage = usage;
  }

  async vibratePreset(effectId: string, _count: number, usage: vibrator.Usage): Promise<void> {
    this.lastVibratePreset = effectId;
    this.lastVibrateUsage = usage;
  }

  async stopVibration(): Promise<void> {
    this.stopVibrateCalls += 1;
  }

  async setWindowKeepScreenOn(enabled: boolean): Promise<void> {
    this.keepScreenOnState = enabled;
  }

  async setWindowBrightness(brightness: number): Promise<void> {
    this.brightnessValue = brightness;
  }
}

export default function deviceToolTest() {
  describe('DeviceToolTest', () => {
    it('parses_vibrate_usage_and_clipboard_mime_types', 0, () => {
      expect(parseVibrateUsage('alarm')).assertEqual('alarm');
      expect(parseVibrateUsage('invalid_usage')).assertEqual('physicalFeedback');
      expect(resolveClipboardMimeType('html')).assertEqual('text/html');
      expect(resolveClipboardMimeType('uri')).assertEqual('text/uri');
      expect(resolveClipboardMimeType(undefined)).assertEqual('text/plain');
    });

    it('returns_aggregated_status_and_handles_clipboard_vibrate_window_via_registry', 0, async () => {
      const provider = new MockDeviceProvider();
      DeviceTool.setCustomProvider(provider);
      try {
        const statusRes = await ToolRegistry.executeRaw({
          id: 'dev-1',
          type: 'function',
          function: { name: 'device', arguments: JSON.stringify({ action: 'status' }) }
        });
        expect(statusRes.isError).assertFalse();
        const statusObj = JSON.parse(statusRes.output) as Record<string, Object>;
        const battery = statusObj['battery'] as Record<string, Object>;
        const net = statusObj['network'] as Record<string, Object>;
        expect(battery['soc']).assertEqual(84);
        expect(net['interfaceName']).assertEqual('wlan0');

        const clipRes = await ToolRegistry.executeRaw({
          id: 'dev-2',
          type: 'function',
          function: {
            name: 'device',
            arguments: JSON.stringify({ action: 'clipboard_set', text: 'hello harmony', mime_type: 'plain' })
          }
        });
        expect(clipRes.isError).assertFalse();
        expect(provider.lastClipboardText).assertEqual('hello harmony');
        expect(provider.lastClipboardMime).assertEqual('text/plain');

        const vibRes = await DeviceTool.execute('dev-3', { 'action': 'vibrate', 'duration_ms': 350, 'usage': 'alarm' });
        expect(vibRes.isError).assertFalse();
        expect(provider.lastVibrateDuration).assertEqual(350);
        expect(provider.lastVibrateUsage).assertEqual('alarm');

        const stopRes = await DeviceTool.execute('dev-4', { 'action': 'stop_vibrate' });
        expect(stopRes.isError).assertFalse();
        expect(provider.stopVibrateCalls).assertEqual(1);

        const keepRes = await DeviceTool.execute('dev-5', { 'action': 'keep_screen_on', 'enabled': true });
        expect(keepRes.isError).assertFalse();
        expect(provider.keepScreenOnState).assertTrue();

        const brightRes = await DeviceTool.execute('dev-6', { 'action': 'window_brightness', 'brightness': 0.75 });
        expect(brightRes.isError).assertFalse();
        expect(provider.brightnessValue).assertEqual(0.75);
      } finally {
        DeviceTool.setCustomProvider(null);
      }
    });

    it('validates_invalid_parameters', 0, async () => {
      const provider = new MockDeviceProvider();
      DeviceTool.setCustomProvider(provider);
      try {
        const emptyClip = await DeviceTool.execute('dev-e1', { 'action': 'clipboard_set', 'text': '' });
        expect(emptyClip.isError).assertTrue();

        const badDur = await DeviceTool.execute('dev-e2', { 'action': 'vibrate', 'duration_ms': 99999 });
        expect(badDur.isError).assertTrue();

        const badBright = await DeviceTool.execute('dev-e3', { 'action': 'window_brightness', 'brightness': 1.5 });
        expect(badBright.isError).assertTrue();

        const followSys = await DeviceTool.execute('dev-e4', { 'action': 'window_brightness', 'brightness': -1 });
        expect(followSys.isError).assertFalse();
        expect(provider.brightnessValue).assertEqual(-1);
      } finally {
        DeviceTool.setCustomProvider(null);
      }
    });
  });
}
