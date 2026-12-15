/*
 * Unit tests for TorchTool (`torch` native service via @kit.CameraKit) and ToolRegistry integration.
 * Covers mode parsing/formatting, status/on/off/toggle/auto/set actions, hardware/mode guards,
 * 7400102 camera-busy diagnostics, and 7400201 automatic manager reset.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import { camera } from '@kit.CameraKit';
import {
  formatTorchMode,
  parseTorchMode,
  TorchManagerHandle,
  TorchServiceProvider,
  TorchStatusTelemetry,
  TorchTool
} from '../main/ets/agent/tools/TorchTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

class MockCameraError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

class MockTorchManager implements TorchManagerHandle {
  public supported: boolean = true;
  public supportedModes: Set<camera.TorchMode> = new Set([
    camera.TorchMode.OFF,
    camera.TorchMode.ON,
    camera.TorchMode.AUTO
  ]);
  public currentMode: camera.TorchMode = camera.TorchMode.OFF;
  public telemetry: TorchStatusTelemetry | null = {
    isTorchAvailable: true,
    isTorchActive: false,
    torchLevel: 0
  };
  public nextError: MockCameraError | null = null;
  public disposed: boolean = false;

  isTorchSupported(): boolean {
    return this.supported;
  }

  isTorchModeSupported(mode: camera.TorchMode): boolean {
    return this.supportedModes.has(mode);
  }

  getTorchMode(): camera.TorchMode {
    return this.currentMode;
  }

  setTorchMode(mode: camera.TorchMode): void {
    if (this.nextError !== null) {
      const err = this.nextError;
      this.nextError = null;
      throw err;
    }
    this.currentMode = mode;
    if (this.telemetry !== null) {
      this.telemetry = {
        isTorchAvailable: true,
        isTorchActive: mode === camera.TorchMode.ON,
        torchLevel: mode === camera.TorchMode.ON ? 1 : 0
      };
    }
  }

  getLastTelemetry(): TorchStatusTelemetry | null {
    return this.telemetry;
  }

  dispose(): void {
    this.disposed = true;
  }
}

class MockTorchProvider implements TorchServiceProvider {
  public manager: MockTorchManager | null = new MockTorchManager();
  public resetCalls: number = 0;

  getManager(): TorchManagerHandle | null {
    return this.manager;
  }

  resetManager(): void {
    this.resetCalls += 1;
    if (this.manager !== null) {
      this.manager.dispose();
    }
  }
}

export default function torchToolTest() {
  describe('TorchToolTest', () => {
    it('parses_and_formats_torch_modes', 0, () => {
      expect(formatTorchMode(camera.TorchMode.OFF)).assertEqual('off');
      expect(formatTorchMode(camera.TorchMode.ON)).assertEqual('on');
      expect(formatTorchMode(camera.TorchMode.AUTO)).assertEqual('auto');

      expect(parseTorchMode('on')).assertEqual(camera.TorchMode.ON);
      expect(parseTorchMode('OFF')).assertEqual(camera.TorchMode.OFF);
      expect(parseTorchMode('auto')).assertEqual(camera.TorchMode.AUTO);
      expect(parseTorchMode(1)).assertEqual(camera.TorchMode.ON);
      expect(parseTorchMode(0)).assertEqual(camera.TorchMode.OFF);
      expect(parseTorchMode(2)).assertEqual(camera.TorchMode.AUTO);
      expect(parseTorchMode(true)).assertEqual(camera.TorchMode.ON);
      expect(parseTorchMode(false)).assertEqual(camera.TorchMode.OFF);
      expect(parseTorchMode('invalid')).assertNull();
    });

    it('supports_status_on_off_toggle_auto_and_set_via_tool_registry', 0, async () => {
      const provider = new MockTorchProvider();
      TorchTool.setCustomProvider(provider);
      try {
        const statusRes = await ToolRegistry.executeRaw({
          id: 'torch-1',
          type: 'function',
          function: { name: 'torch', arguments: JSON.stringify({ action: 'status' }) }
        });
        expect(statusRes.isError).assertFalse();
        const statusObj = JSON.parse(statusRes.output) as Record<string, Object>;
        expect(statusObj['supported']).assertTrue();
        expect(statusObj['mode']).assertEqual('off');
        expect(statusObj['isActive']).assertFalse();

        const onRes = await ToolRegistry.executeRaw({
          id: 'torch-2',
          type: 'function',
          function: { name: 'torch', arguments: JSON.stringify({ action: 'on' }) }
        });
        expect(onRes.isError).assertFalse();
        const onObj = JSON.parse(onRes.output) as Record<string, Object>;
        expect(onObj['mode']).assertEqual('on');
        expect(onObj['previousMode']).assertEqual('off');
        expect(onObj['isActive']).assertTrue();

        const toggleOffRes = await ToolRegistry.executeRaw({
          id: 'torch-3',
          type: 'function',
          function: { name: 'torch', arguments: JSON.stringify({ action: 'toggle' }) }
        });
        expect(toggleOffRes.isError).assertFalse();
        const toggleOffObj = JSON.parse(toggleOffRes.output) as Record<string, Object>;
        expect(toggleOffObj['mode']).assertEqual('off');
        expect(toggleOffObj['previousMode']).assertEqual('on');

        const autoRes = await ToolRegistry.executeRaw({
          id: 'torch-4',
          type: 'function',
          function: { name: 'torch', arguments: JSON.stringify({ action: 'set', mode: 'auto' }) }
        });
        expect(autoRes.isError).assertFalse();
        const autoObj = JSON.parse(autoRes.output) as Record<string, Object>;
        expect(autoObj['mode']).assertEqual('auto');
      } finally {
        TorchTool.setCustomProvider(null);
      }
    });

    it('guards_unsupported_hardware_and_modes', 0, async () => {
      const provider = new MockTorchProvider();
      TorchTool.setCustomProvider(provider);
      try {
        provider.manager!.supported = false;
        const noHwRes = await TorchTool.execute('torch-nohw', { 'action': 'on' });
        expect(noHwRes.isError).assertTrue();
        expect((noHwRes.error ?? '').includes('does not have a supported torch')).assertTrue();

        const statusNoHw = await TorchTool.execute('torch-nohw-status', { 'action': 'status' });
        expect(statusNoHw.isError).assertFalse();
        const statusObj = JSON.parse(statusNoHw.output) as Record<string, Object>;
        expect(statusObj['supported']).assertFalse();

        provider.manager!.supported = true;
        provider.manager!.supportedModes.delete(camera.TorchMode.AUTO);
        const noAutoRes = await TorchTool.execute('torch-noauto', { 'action': 'auto' });
        expect(noAutoRes.isError).assertTrue();
        expect((noAutoRes.error ?? '').includes('not supported')).assertTrue();
      } finally {
        TorchTool.setCustomProvider(null);
      }
    });

    it('reports_7400102_conflict_and_resets_manager_on_7400201', 0, async () => {
      const provider = new MockTorchProvider();
      TorchTool.setCustomProvider(provider);
      try {
        provider.manager!.nextError = new MockCameraError(7400102, 'Operation not allowed');
        const busyRes = await TorchTool.execute('torch-busy', { 'action': 'on' });
        expect(busyRes.isError).assertTrue();
        expect((busyRes.error ?? '').includes('7400102')).assertTrue();
        expect(provider.resetCalls).assertEqual(0);

        provider.manager!.nextError = new MockCameraError(7400201, 'Camera service fatal error');
        const fatalRes = await TorchTool.execute('torch-fatal', { 'action': 'on' });
        expect(fatalRes.isError).assertTrue();
        expect((fatalRes.error ?? '').includes('7400201')).assertTrue();
        expect(provider.resetCalls).assertEqual(1);
        expect(provider.manager!.disposed).assertTrue();
      } finally {
        TorchTool.setCustomProvider(null);
      }
    });
  });
}
