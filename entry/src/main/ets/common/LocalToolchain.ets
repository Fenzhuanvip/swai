/*
 * 本地完整 POSIX 工具链（来自 pocket-harness-ohos 的 IEC 执行核 + 预编译命令库）。
 *
 * 能力：在应用沙箱内直接运行 bash 5 / git / python3.12 / curl / jq / ripgrep / toybox / vim 等
 * 交叉编译（aarch64-linux-ohos）命令库，通过 libiec_server.so (NAPI, 导入名 'iec') 的
 * 执行服务（execStart/execPoll/execRelease）起进程；无需 HiSH Linux 或远程服务器。
 *
 * 初始化顺序（与 pocket-harness-ohos 一致）：
 *   initIecResourceManager → startIecServer → 解包 rawfile 运行时(仅首次) →
 *   为 runtime-manifest.json 中每个命令写 bin/<name> 启动器(writeSoLauncher) → 组装 env。
 */
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import util from '@ohos.util';
import {
  initIecResourceManager,
  startIecServer,
  ensureDir,
  writeSoLauncher,
  unpackResource,
  installCaBundle,
  writeRawfileVersionMarker,
  checkRawfileVersionMarker,
  writeTxtFile,
  execStart,
  execPoll,
  execRelease,
  execTerminate,
  execCloseStdin,
  execKillStale
} from 'iec';

interface RuntimeCommand {
  name: string;
  library: string;
  entry: string;
  arity?: number;
}

interface RuntimeManifest {
  version: string;
  commands: RuntimeCommand[];
}

export interface LocalExecResult {
  ok: boolean;
  output: string;
  error: string;
  exitCode: number;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => resolve(), ms);
  });
}

export class LocalToolchain {
  private static instance: LocalToolchain | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private root: string = '';
  private libraries: string = '';
  private env: Record<string, string> = {};
  private ready: boolean = false;
  private preparing: Promise<void> | undefined = undefined;
  private lastError: string = '';

  static get(): LocalToolchain {
    if (LocalToolchain.instance === undefined) {
      LocalToolchain.instance = new LocalToolchain();
    }
    return LocalToolchain.instance;
  }

  isReady(): boolean {
    return this.ready;
  }

  getRoot(): string {
    return this.root;
  }

  getLastError(): string {
    return this.lastError;
  }

  async ensure(ctx?: common.UIAbilityContext): Promise<void> {
    if (this.ready) {
      return;
    }
    if (ctx !== undefined) {
      this.context = ctx;
    }
    if (this.context === undefined) {
      this.context = AppStorage.get<common.UIAbilityContext>('abilityContext');
    }
    if (this.context === undefined) {
      throw new Error('LocalToolchain: no ability context');
    }
    if (this.preparing === undefined) {
      this.preparing = this.doEnsure();
    }
    try {
      await this.preparing;
    } catch (err) {
      this.preparing = undefined;
      this.lastError = (err as Error).message;
      throw err as Error;
    }
  }

  private async doEnsure(): Promise<void> {
    const ctx = this.context as common.UIAbilityContext;
    const raw = ctx.resourceManager.getRawFileContentSync('tools/runtime-manifest.json');
    const text = util.TextDecoder.create('utf-8').decodeToString(raw);
    const manifest = JSON.parse(text) as RuntimeManifest;
    if (manifest.version === undefined || manifest.commands === undefined || manifest.commands.length === 0) {
      throw new Error('runtime-manifest.json invalid');
    }
    this.root = ctx.filesDir + '/pocket-runtime-' + manifest.version;
    this.libraries = this.findLibraryDir(ctx, manifest.commands);
    if (!initIecResourceManager(ctx.resourceManager)) {
      throw new Error('initIecResourceManager failed');
    }
    if (!startIecServer()) {
      throw new Error('startIecServer failed');
    }
    try {
      execKillStale();
    } catch (e) {
      // 旧进程清理失败不影响启动
    }
    ensureDir(this.root);
    ensureDir(this.root + '/bin');
    ensureDir(this.root + '/home');
    ensureDir(this.root + '/tmp');
    ensureDir(this.root + '/certs');
    ensureDir(this.root + '/engine');
    ensureDir(this.root + '/vim');
    ensureDir(this.root + '/git-templates/hooks');
    ensureDir(this.root + '/git-templates/info');
    ensureDir(this.root + '/git-templates/branches');

    const engineEntry = this.root + '/engine/node_modules/@deepseek-ai/dsh/lib/bin.js';
    let installedOk = false;
    try {
      installedOk = checkRawfileVersionMarker(manifest.version) && fs.accessSync(engineEntry);
    } catch (e) {
      installedOk = false;
    }
    if (!installedOk) {
      // 与 pocket-harness NativeRuntime 一致：四个归档按各自目标目录解包
      const archives: string[] = ['tools/official-engine.tar.gz', 'tools/npm.tar.gz', 'tools/python-stdlib.tar', 'tools/vim-runtime.tar.gz'];
      const dests: string[] = [this.root + '/engine', this.root, this.root, this.root + '/vim'];
      let i = 0;
      while (i < archives.length) {
        try {
          await unpackResource(archives[i], dests[i]);
        } catch (e) {
          // 单个归档失败不阻断其它工具；engine 未落盘则不写标记，下次重试
        }
        i++;
      }
      try {
        if (fs.accessSync(engineEntry)) {
          writeRawfileVersionMarker(manifest.version);
        }
      } catch (e) {
        // ignore
      }
    }

    const launcherSig = manifest.version + '\n' + this.libraries + '\n';
    const sigPath = this.root + '/.launchers-ok';
    let launchersOk = false;
    try {
      if (fs.accessSync(sigPath)) {
        launchersOk = fs.readTextSync(sigPath) === launcherSig;
      }
    } catch (e) {
      launchersOk = false;
    }
    if (!launchersOk) {
      let i = 0;
      while (i < manifest.commands.length) {
        const c = manifest.commands[i];
        const arity: number = c.arity === 3 ? 3 : 2;
        const code = writeSoLauncher(this.root + '/bin/' + c.name,
          this.libraries + c.library, c.entry, arity);
        if (code !== 0) {
          throw new Error('writeSoLauncher failed: ' + c.name);
        }
        i++;
      }
      try {
        writeTxtFile(sigPath, launcherSig);
      } catch (e) {
        // 签名文件写失败不致命
      }
    }
    try {
      installCaBundle(this.root + '/certs');
    } catch (e) {
      // 证书安装可选
    }
    this.env = this.buildEnv(ctx);
    this.ready = true;
  }

  private findLibraryDir(ctx: common.UIAbilityContext, commands: RuntimeCommand[]): string {
    const probe = 'libiec_server.so';
    const firstLib = commands.length > 0 ? commands[0].library : '';
    const candidates: string[] = [];
    const reported: string = ctx.applicationInfo.nativeLibraryPath;
    if (reported !== undefined && reported !== null && reported.length > 0) {
      candidates.push(reported.endsWith('/') ? reported : reported + '/');
    }
    candidates.push('/data/storage/el1/bundle/libs/arm64/');
    candidates.push('/data/storage/el1/bundle/libs/x86_64/');
    let i = 0;
    while (i < candidates.length) {
      const dir = candidates[i];
      try {
        if (fs.accessSync(dir + probe)) {
          return dir;
        }
        if (firstLib.length > 0 && fs.accessSync(dir + firstLib)) {
          return dir;
        }
      } catch (e) {
        // try next candidate
      }
      i++;
    }
    throw new Error('LocalToolchain: native libraries not found');
  }

  private buildEnv(ctx: common.UIAbilityContext): Record<string, string> {
    const stableHome = ctx.filesDir + '/pocket-home';
    const stableTmp = ctx.filesDir + '/pocket-tmp';
    ensureDir(stableHome);
    ensureDir(stableTmp);
    ensureDir(stableHome + '/.config');
    ensureDir(stableHome + '/.cache');
    const caFile = this.root + '/certs/cacert.pem';
    const env: Record<string, string> = {
      'PATH': this.root + '/bin',
      'HOME': stableHome,
      'TMPDIR': stableTmp,
      'SHELL': this.root + '/bin/bash',
      'TERM': 'dumb',
      'LANG': 'C.UTF-8',
      'LC_ALL': 'C.UTF-8',
      'IEC_SYSROOT': this.root,
      'GIT_EXEC_PATH': this.root + '/bin',
      'GIT_TEMPLATE_DIR': this.root + '/git-templates',
      'GIT_SSL_CAINFO': caFile,
      'CURL_CA_BUNDLE': caFile,
      'SSL_CERT_FILE': caFile,
      'PYTHONHOME': this.root + '/python',
      'PIP_CACHE_DIR': stableHome + '/.cache/pip',
      'VIMRUNTIME': this.root + '/vim/runtime',
      'PAGER': 'less',
      'GIT_PAGER': 'less',
      'EDITOR': 'vi',
      'VISUAL': 'vi',
      'GIT_EDITOR': 'vi',
      'DSH_HOME': ctx.filesDir + '/harness-home',
      'DSH_TELEMETRY_DISABLED': '1'
    };
    return env;
  }

  /**
   * 在本地工具链里执行一条命令（bash -lc），返回 stdout/stderr/退出码。
   * 调用方需先 ensure()（或让本方法内部自动 ensure）。
   */
  async exec(command: string, timeoutSeconds: number = 30, cwd?: string): Promise<LocalExecResult> {
    await this.ensure();
    const defaultHome: string = this.env['HOME'];
    const workDir: string = (cwd !== undefined && cwd.length > 0) ? cwd : defaultHome;
    const bash: string = this.root + '/bin/bash';
    const handle = execStart({
      cmd: bash,
      args: ['-lc', command],
      cwd: workDir,
      env: this.env,
      envReplace: true,
      keepStdinOpen: false,
      timeoutMs: timeoutSeconds * 1000,
      maxOutputBytes: 4 * 1024 * 1024
    });
    const id = handle.id;
    let out = '';
    let err = '';
    const deadline = Date.now() + timeoutSeconds * 1000 + 3000;
    let exitCode = -1;
    try {
      while (true) {
        const p = execPoll(id, 65536, 65536, 'utf8');
        if (p.out !== undefined && p.out.length > 0) {
          out += p.out;
        }
        if (p.err !== undefined && p.err.length > 0) {
          err += p.err;
        }
        if (!p.running) {
          exitCode = p.code;
          if (p.timedOut) {
            err += '\n[timeout] 命令超时，已终止';
            exitCode = 124;
          }
          if (p.outDropped > 0 || p.errDropped > 0) {
            err += '\n[truncated] 输出超过上限已截断';
          }
          break;
        }
        if (Date.now() > deadline) {
          try {
            execTerminate(id, 300);
          } catch (e) {
            // ignore
          }
          try {
            execCloseStdin(id);
          } catch (e) {
            // ignore
          }
          err += '\n[timeout] 命令超时，已终止';
          exitCode = 124;
          break;
        }
        await sleep(30);
      }
      return {
        ok: exitCode === 0,
        output: out,
        error: err,
        exitCode: exitCode
      };
    } finally {
      try {
        execRelease(id);
      } catch (e) {
        // ignore
      }
    }
  }
}
