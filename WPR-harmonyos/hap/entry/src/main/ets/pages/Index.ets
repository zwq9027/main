import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';
import picker from '@ohos.file.picker';
import image from '@ohos.multimedia.image';
import pasteboard from '@ohos.pasteboard';
import window from '@ohos.window';

const APP_VERSION = '1.2.20';
const FNA_RUNTIME_ZIP = 'fna_runtime.zip';
const FNA_RUNTIME_REV = '1.2.20';
const FNA_DIR_NAME = 'fna';

interface GameInfo {
  ProductId: string;
  Assembly: string;
  EntryPoint: string;
  Name: string;
  Author: string;
  Publisher: string;
  Version: string;
  Description: string;
  IconPath: string;
  IconFile: string;
}

function stageRawFile(name: string, destName?: string): string {
  const ctx = getContext();
  const fileName = destName ?? name;
  const path = `${ctx.filesDir}/${fileName}`;
  const data = ctx.resourceManager.getRawFileContentSync(name);
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(file.fd, data.buffer);
  fs.closeSync(file);
  return path;
}

function appendStageLog(message: string): void {
  try {
    const ctx = getContext();
    const path = `${ctx.filesDir}/fna_stage.log`;
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
    fs.writeSync(file.fd, `${message}\n`);
    fs.closeSync(file);
  } catch (e) {
    // Diagnostics only.
  }
}

function readLogTail(name: string, maxChars: number): string {
  try {
    const ctx = getContext();
    const text = fs.readTextSync(`${ctx.filesDir}/${name}`);
    return text.length > maxChars ? text.substring(text.length - maxChars) : text;
  } catch (e) {
    return '(missing)';
  }
}

function readLogHead(name: string, maxChars: number): string {
  try {
    const ctx = getContext();
    const text = fs.readTextSync(`${ctx.filesDir}/${name}`);
    return text.length > maxChars ? text.substring(0, maxChars) : text;
  } catch (e) {
    return '(missing)';
  }
}

function classifyUnsupportedReason(logText: string): string {
  if (logText.indexOf('unsupported RuntimeType') >= 0) {
    return '该 XAP 不是 XNA 游戏（可能是 Silverlight 应用），当前运行环境暂不支持。';
  }
  if (logText.indexOf('no public XNA Game subclass') >= 0) {
    return '该 XAP 中未找到可用的 XNA 游戏入口，当前运行环境暂不支持。';
  }
  if (logText.indexOf('BadImageFormatException') >= 0 ||
      logText.indexOf('DllNotFoundException') >= 0 ||
      logText.indexOf('EntryPointNotFoundException') >= 0 ||
      logText.indexOf('mixed-mode') >= 0 ||
      logText.indexOf('has native code') >= 0) {
    return '该游戏包含当前平台无法加载的原生组件或混合模式程序集，暂不支持运行。';
  }
  if (logText.indexOf('TypeLoadException') >= 0 ||
      logText.indexOf('MissingMethodException') >= 0 ||
      logText.indexOf('MissingFieldException') >= 0 ||
      logText.indexOf('MissingTypeException') >= 0) {
    return '该游戏依赖当前运行环境未提供的 XNA 或系统组件，暂不支持运行。';
  }
  if (logText.indexOf('NotImplementedException') >= 0) {
    return '该游戏用到了当前运行环境尚未实现的功能，暂不支持运行。';
  }
  if ((logText.indexOf('AppManifest') >= 0 ||
       logText.indexOf('WMAppManifest') >= 0 ||
       logText.indexOf('entry assembly') >= 0) &&
      (logText.indexOf('INSTALL FAILED') >= 0 || logText.indexOf('INSTALL EXCEPTION') >= 0)) {
    return '该 XAP 的清单或入口程序集格式不受支持，暂无法运行。';
  }
  return '';
}

function truncateLog(name: string): void {
  try {
    const ctx = getContext();
    const path = `${ctx.filesDir}/${name}`;
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.closeSync(file);
  } catch (e) {
    // Diagnostics only.
  }
}

function resetWprRunLogs(): void {
  truncateLog('wpr_host.log');
  truncateLog('wpr_native.log');
  truncateLog('fna_stage.log');
}

function findLastError(log: string): string {
  const lines: string[] = log.split('\n');
  for (let i = lines.length - 1; i >= 0; i--) {
    const line: string = lines[i];
    if (line.indexOf('INSTALL FAILED') >= 0 ||
        line.indexOf('INSTALL EXCEPTION') >= 0 ||
        line.indexOf('INSTALL UNHANDLED') >= 0 ||
        line.indexOf('LAUNCH EXCEPTION') >= 0 ||
        line.indexOf('LAUNCH FAILED') >= 0 ||
        line.indexOf('LAUNCH UNHANDLED') >= 0 ||
        line.indexOf('RUN FAILED') >= 0 ||
        line.indexOf('RUN UNHANDLED') >= 0 ||
        line.indexOf('XAP failed') >= 0 ||
        line.indexOf('chooseXapAndRun failed') >= 0 ||
        line.indexOf('stage failed') >= 0) {
      return line;
    }
  }
  return '';
}

// Find the top of the last managed/native failure in the captured stderr.
// The tail of a Mono crash only contains the ThreadPool frames; the exception
// type and message (what we actually need to debug a game) sit earlier.
function findFailureText(stdio: string): string {
  const lower: string = stdio.toLowerCase();
  const markers: string[] = [
    'unhandled exception',
    'fatal unhandled exception',
    'assertion at',
  ];
  for (let m = 0; m < markers.length; m++) {
    const idx: number = lower.lastIndexOf(markers[m]);
    if (idx >= 0) {
      return stdio.substring(idx, Math.min(stdio.length, idx + 12000));
    }
  }
  const sigIdx: number = lower.lastIndexOf('got a sigabrt');
  if (sigIdx >= 0) {
    return stdio.substring(Math.max(0, sigIdx - 6000), Math.min(stdio.length, sigIdx + 6000));
  }
  const exIdx: number = stdio.lastIndexOf('Exception');
  if (exIdx >= 0) {
    return stdio.substring(Math.max(0, exIdx - 300), Math.min(stdio.length, exIdx + 9000));
  }
  return '';
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}

// Runtime upgrades invalidate old native/managed crash logs. Clear them once
// so the final UI does not show a stale "last run failed" banner for a bug that
// has already been fixed in the new runtime.
function clearLogsForRuntimeUpgrade(): void {
  try {
    const ctx = getContext();
    const marker = `${ctx.filesDir}/${FNA_DIR_NAME}/.ready`;
    let previous = '';
    try {
      previous = fs.readTextSync(marker);
    } catch (e) {
      previous = '';
    }
    if (previous.length > 0 && previous !== FNA_RUNTIME_REV) {
      truncateLog('wpr_stdio.log');
      truncateLog('wpr_crash.log');
      truncateLog('wpr_host.log');
      truncateLog('wpr_native.log');
      truncateLog('fna_stage.log');
    }
  } catch (e) {
    // Diagnostics only.
  }
}

async function stageFnaRuntime(): Promise<string> {
  appendStageLog('stageFnaRuntime start');
  const ctx = getContext();
  const fnaDir = `${ctx.filesDir}/${FNA_DIR_NAME}`;
  const marker = `${fnaDir}/.ready`;

  let readyRev = '';
  try {
    readyRev = fs.readTextSync(marker);
  } catch (e) {
    readyRev = '';
  }

  if (readyRev !== FNA_RUNTIME_REV) {
    appendStageLog(`zip extract start (rev=${readyRev} -> ${FNA_RUNTIME_REV})`);
    const zipPath = stageRawFile(FNA_RUNTIME_ZIP);
    try {
      fs.mkdirSync(fnaDir);
    } catch (e) {
      // Directory already exists.
    }
    await zlib.decompressFile(zipPath, fnaDir);
    appendStageLog('zip extract done');
    const markerFile = fs.openSync(marker, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(markerFile.fd, FNA_RUNTIME_REV);
    fs.closeSync(markerFile);
  } else {
    appendStageLog(`runtime already extracted (rev=${readyRev})`);
  }

  appendStageLog('stageFnaRuntime end');
  return `${fnaDir}/FnaProbe.dll`;
}

function removeDirIfExists(path: string): void {
  try {
    fs.rmdirSync(path);
  } catch (e) {
    // Directory did not exist.
  }
}

async function extractXap(uri: string): Promise<string> {
  const ctx = getContext();
  const zipPath = `${ctx.filesDir}/import.xap`;
  const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    fs.copyFileSync(src.fd, zipPath, 0);
  } finally {
    fs.closeSync(src);
  }

  const stage = `${ctx.filesDir}/xap_stage`;
  removeDirIfExists(stage);
  fs.mkdirSync(stage);
  await zlib.decompressFile(zipPath, stage);
  return stage;
}

class FnaSurfaceController extends XComponentController {
  public surfaceId: string = '';
  public surfaceWidth: number = 0;
  public surfaceHeight: number = 0;
  public generation: number = 0;

  onSurfaceCreated(surfaceId: string): void {
    this.surfaceId = surfaceId;
    this.generation++;
    appendStageLog(`surface created id=${surfaceId} gen=${this.generation}`);
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    const changed: boolean = surfaceId !== this.surfaceId ||
      rect.surfaceWidth !== this.surfaceWidth ||
      rect.surfaceHeight !== this.surfaceHeight;
    this.surfaceId = surfaceId;
    this.surfaceWidth = rect.surfaceWidth;
    this.surfaceHeight = rect.surfaceHeight;
    if (changed) {
      this.generation++;
      appendStageLog(`surface changed id=${surfaceId} ${rect.surfaceWidth}x${rect.surfaceHeight} gen=${this.generation}`);
    }
  }

  onSurfaceDestroyed(surfaceId: string): void {
    this.generation++;
    appendStageLog(`surface destroyed id=${surfaceId} gen=${this.generation}`);
    if (this.surfaceId === surfaceId) {
      this.surfaceId = '';
      this.surfaceWidth = 0;
      this.surfaceHeight = 0;
    }
  }

  public reset(): void {
    this.surfaceId = '';
    this.surfaceWidth = 0;
    this.surfaceHeight = 0;
    this.generation++;
  }
}

@Component
struct GameIcon {
  @Prop iconFile: string = '';
  @State pixel: image.PixelMap | undefined = undefined;

  aboutToAppear(): void {
    this.loadIcon();
  }

  private async loadIcon(): Promise<void> {
    if (!this.iconFile) {
      return;
    }
    try {
      const file = fs.openSync(this.iconFile, fs.OpenMode.READ_ONLY);
      const source: image.ImageSource = image.createImageSource(file.fd);
      const pixel: image.PixelMap = await source.createPixelMap();
      this.pixel = pixel;
      fs.closeSync(file);
    } catch (e) {
      // Use the placeholder icon.
    }
  }

  build() {
    if (this.pixel !== undefined) {
      Image(this.pixel)
        .width(64)
        .height(64)
        .objectFit(ImageFit.Cover)
        .borderRadius(14)
    } else {
      Image($r('app.media.game_placeholder'))
        .width(64)
        .height(64)
        .objectFit(ImageFit.Cover)
        .borderRadius(14)
    }
  }
}

@Entry
@Component
struct Index {
  @State games: GameInfo[] = [];
  @State page: string = 'library';
  @State loadingGames: boolean = true;
  @State importing: boolean = false;
  @State importingMessage: string = '';
  @State statusMessage: string = '';
  @State logsText: string = '';
  @State logsTitle: string = '运行日志';
  @State copyMessage: string = '';
  @State hasFailure: boolean = false;
  @State loadingGame: boolean = false;
  @State gameViewMounted: boolean = false;
  @State dialogTitle: string = '';
  @State dialogMessage: string = '';
  @State dialogConfirmText: string = '知道了';
  @State dialogCancelText: string = '';

  private gameSessionActive: boolean = false;
  private dialogAction: (() => void) | null = null;
  private launchInProgress: boolean = false;
  private orientationTask: Promise<void> | null = null;
  private currentGame: GameInfo | null = null;
  private retryCount: number = 0;

  private controller: FnaSurfaceController = new FnaSurfaceController();
  private timerId: number = -1;
  private touchWidth: number = 0;
  private touchHeight: number = 0;
  private touchEventLogged: boolean = false;
  private touchStatus: string = 'touch: no event yet';

  aboutToAppear(): void {
    this.timerId = setInterval(() => {
      this.pollStatus();
    }, 1000);
    this.initialize();
  }

  aboutToDisappear(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private async initialize(): Promise<void> {
    this.loadingGames = true;
    this.orientationTask = this.setPlayOrientation(false);
    clearLogsForRuntimeUpgrade();
    try {
      await stageFnaRuntime();
    } catch (err) {
      this.statusMessage = `运行环境初始化失败：${JSON.stringify(err)}`;
      appendStageLog(`runtime init failed: ${JSON.stringify(err)}`);
    }
    await this.refreshGames();
    this.checkLastFailure();
  }

  private surfaceReady(): boolean {
    return this.controller.surfaceId !== '' && this.controller.surfaceWidth > 0 && this.controller.surfaceHeight > 0;
  }

  private checkLastFailure(): void {
    try {
      const stdio = readLogTail('wpr_stdio.log', 300000);
      const crash = readLogTail('wpr_crash.log', 16000);
      const failure = findFailureText(stdio);
      this.hasFailure = failure.length > 0 || (crash !== '(missing)' && crash.trim().length > 0);
    } catch (e) {
      this.hasFailure = false;
    }
  }

  private async refreshGames(): Promise<void> {
    if (this.importing || this.page === 'game') {
      return;
    }
    this.loadingGames = true;
    try {
      await stageFnaRuntime();
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      const json: string = wprinterp.listGames(runtimeDll, ctx.filesDir);
      if (json && json.length > 2) {
        this.games = JSON.parse(json) as GameInfo[];
      } else {
        this.games = [];
      }
    } catch (err) {
      this.games = [];
      this.statusMessage = `读取游戏列表失败：${JSON.stringify(err)}`;
      appendStageLog(`listGames failed: ${JSON.stringify(err)}`);
    } finally {
      this.loadingGames = false;
    }
  }

  private pollStatus(): void {
    let status: string = '';
    try {
      status = wprinterp.getWprStatus();
    } catch (e) {
      return;
    }
    if (this.page !== 'game' || !this.gameSessionActive) {
      return;
    }
    if (this.loadingGame && (status.startsWith('正在运行') ||
        status.startsWith('运行结束') ||
        status.startsWith('初始化失败') ||
        status.startsWith('运行库加载失败') ||
        status.startsWith('内部调用返回空') ||
        status.startsWith('内部组件缺失') ||
        status.startsWith('运行异常'))) {
      this.loadingGame = false;
    }
    const failedResult: boolean = status.startsWith('运行结束，结果=') &&
      !status.startsWith('运行结束，结果=0');
    if ((status.startsWith('运行异常') || failedResult) && this.tryScheduleGraphicsRetry()) {
      return;
    }
    if (status.startsWith('运行结束') ||
        status.startsWith('初始化失败') ||
        status.startsWith('运行库加载失败') ||
        status.startsWith('内部调用返回空') ||
        status.startsWith('内部组件缺失') ||
        status.startsWith('运行异常')) {
      this.finishGame(status);
    }
  }

  private tryScheduleGraphicsRetry(): boolean {
    if (this.retryCount >= 2 || this.currentGame === null) {
      return false;
    }
    let hostLog: string = '';
    try {
      hostLog = readLogTail('wpr_host.log', 40000);
    } catch (e) {
      hostLog = '';
    }
    const transient: boolean = hostLog.indexOf('NativeWindow surface') >= 0 ||
      hostLog.indexOf('EGL_BAD_ALLOC') >= 0 ||
      hostLog.indexOf('NoSuitableGraphicsDeviceException') >= 0;
    if (!transient) {
      return false;
    }
    const game: GameInfo = this.currentGame;
    this.retryCount++;
    appendStageLog(`graphics surface failure, retrying launch ${this.retryCount}/2`);
    this.finishGame('运行异常');
    setTimeout(() => {
      this.runGame(game, true);
    }, 500);
    return true;
  }

  private async setPlayOrientation(landscape: boolean): Promise<void> {
    try {
      const win: window.Window = await window.getLastWindow(getContext());
      await win.setPreferredOrientation(landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT);
    } catch (e) {
      appendStageLog(`set orientation failed: ${JSON.stringify(e)}`);
    }
  }

  private async waitForPlayOrientation(landscape: boolean): Promise<void> {
    try {
      const win: window.Window = await window.getLastWindow(getContext());
      for (let i = 0; i < 40; i++) {
        const rect = win.getWindowProperties().windowRect;
        if ((landscape && rect.width > rect.height) || (!landscape && rect.height > rect.width)) {
          return;
        }
        await sleep(50);
      }
      appendStageLog(`orientation wait timed out (landscape=${landscape})`);
    } catch (e) {
      appendStageLog(`orientation query failed: ${JSON.stringify(e)}`);
    }
  }

  private exitGameToLibrary(): void {
    let requested: boolean = false;
    try {
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      const res: string = wprinterp.requestWprExit(runtimeDll);
      appendStageLog(`requestWprExit returned: ${res}`);
      requested = res.indexOf('exit requested') >= 0;
    } catch (e) {
      appendStageLog(`requestWprExit failed: ${JSON.stringify(e)}`);
    }
    if (!requested) {
      // Nothing is running (launch already failed/finished): go back now.
      this.finishGame('运行结束，结果=0');
    }
  }

  private unsupportedLogText(): string {
    let text: string = '';
    try {
      text = readLogTail('wpr_host.log', 24000);
    } catch (e) {
      text = '';
    }
    try {
      text += '\n' + readLogTail('wpr_stdio.log', 24000);
    } catch (e) {
      // Diagnostics only.
    }
    return text;
  }

  private notifyUnsupportedDialog(title: string): boolean {
    const reason: string = classifyUnsupportedReason(this.unsupportedLogText());
    if (reason.length === 0) {
      return false;
    }
    this.dialogTitle = title;
    this.dialogMessage = reason;
    this.dialogConfirmText = '知道了';
    this.dialogCancelText = '';
    this.dialogAction = null;
    this.statusMessage = reason;
    return true;
  }

  private showConfirmDialog(title: string, message: string, confirmText: string,
      cancelText: string, onConfirm: () => void): void {
    this.dialogTitle = title;
    this.dialogMessage = message;
    this.dialogConfirmText = confirmText;
    this.dialogCancelText = cancelText;
    this.dialogAction = onConfirm;
  }

  private closeDialog(): void {
    this.dialogTitle = '';
    this.dialogMessage = '';
    this.dialogConfirmText = '知道了';
    this.dialogCancelText = '';
    this.dialogAction = null;
  }

  private confirmDialog(): void {
    const action = this.dialogAction;
    this.closeDialog();
    if (action !== null) {
      action();
    }
  }

  private deleteGame(game: GameInfo): void {
    const name: string = game.Name;
    this.showConfirmDialog(
      '删除游戏',
      `确定删除《${name}》吗？已安装的游戏文件和该游戏的存档数据会一并删除。`,
      '删除',
      '取消',
      () => {
        this.performDeleteGame(game);
      }
    );
  }

  private async performDeleteGame(game: GameInfo): Promise<void> {
    try {
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      const res: string = wprinterp.deleteGame(runtimeDll, ctx.filesDir, game.ProductId);
      appendStageLog(`deleteGame(${game.ProductId}) returned: ${res}`);
      if (res === 'deleted') {
        this.statusMessage = `已删除《${game.Name}》`;
      } else {
        this.statusMessage = `删除失败：${res}`;
      }
    } catch (e) {
      appendStageLog(`deleteGame failed: ${JSON.stringify(e)}`);
      this.statusMessage = '删除失败';
    }
    await this.refreshGames();
  }

  private finishGame(status: string): void {
    this.gameSessionActive = false;
    this.gameViewMounted = false;
    this.page = 'library';
    this.loadingGame = false;
    this.touchEventLogged = false;
    this.orientationTask = this.setPlayOrientation(false);
    if (status.startsWith('运行结束，结果=')) {
      const code: number = Number(status.substring('运行结束，结果='.length));
      if (code !== 0) {
        this.hasFailure = true;
        if (!this.notifyUnsupportedDialog('暂不支持该游戏')) {
          this.statusMessage = `游戏异常退出（result=${code}）`;
        }
      }
    } else {
      this.hasFailure = true;
      if (!this.notifyUnsupportedDialog('暂不支持该游戏')) {
        this.statusMessage = `启动失败：${status}`;
      }
    }
    this.refreshGames();
  }

  private async runGame(game: GameInfo, isRetry: boolean = false): Promise<void> {
    if (this.importing || this.page === 'game' || this.launchInProgress) {
      return;
    }
    if (!isRetry) {
      this.retryCount = 0;
    }
    this.currentGame = game;
    this.launchInProgress = true;
    try {
      await stageFnaRuntime();
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      resetWprRunLogs();
      this.hasFailure = false;
      this.statusMessage = '';
      this.touchEventLogged = false;
      this.gameSessionActive = false;
      this.loadingGame = true;
      this.gameViewMounted = false;
      this.controller.reset();
      this.page = 'game';

      // XNA games default to landscape (WPR's Android GameActivity does the
      // same). The library itself stays portrait. Change orientation before
      // mounting the XComponent so FNA receives a landscape surface.
      // Wait for any pending portrait reset (finishGame/initialize) first so
      // two orientation requests cannot race and recreate the surface.
      if (this.orientationTask !== null) {
        try {
          await this.orientationTask;
        } catch (e) {
          // Ignore; the landscape request below is authoritative.
        }
        this.orientationTask = null;
      }
      await this.setPlayOrientation(true);
      await this.waitForPlayOrientation(true);
      this.gameViewMounted = true;

      // The XComponent is only mounted on the game page. Wait for its native
      // surface before starting WPR/SDL; otherwise the game would be handed a
      // stale or empty surface id. Require the surface id and size to stay
      // unchanged across a short settle window: a rotation or page transition
      // can deliver a surface that is destroyed right afterwards, which makes
      // eglCreateWindowSurface fail with EGL_BAD_ALLOC.
      const ready: boolean = await this.waitForStableSurface();
      if (!ready) {
        this.gameSessionActive = false;
        this.gameViewMounted = false;
        this.page = 'library';
        this.loadingGame = false;
        this.statusMessage = '游戏画面初始化失败，请重试';
        this.orientationTask = this.setPlayOrientation(false);
        return;
      }

      appendStageLog(`launch surface id=${this.controller.surfaceId} ${this.controller.surfaceWidth}x${this.controller.surfaceHeight} gen=${this.controller.generation} retry=${isRetry}`);
      const result: string = wprinterp.runWpr(
        runtimeDll,
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        ctx.filesDir,
        game.ProductId
      );
      appendStageLog(`runWpr(${game.ProductId}) returned: ${result}`);
      if (result.indexOf('start requested') < 0) {
        this.gameSessionActive = false;
        this.gameViewMounted = false;
        this.page = 'library';
        this.loadingGame = false;
        this.statusMessage = `无法启动：${result}`;
        this.orientationTask = this.setPlayOrientation(false);
        return;
      }
      this.gameSessionActive = true;
    } catch (err) {
      this.gameSessionActive = false;
      this.gameViewMounted = false;
      this.page = 'library';
      this.loadingGame = false;
      this.statusMessage = `启动失败：${JSON.stringify(err)}`;
      this.orientationTask = this.setPlayOrientation(false);
    } finally {
      this.launchInProgress = false;
    }
  }

  private async waitForSurface(): Promise<boolean> {
    for (let i = 0; i < 100; i++) {
      if (this.surfaceReady()) {
        return true;
      }
      await sleep(50);
    }
    return this.surfaceReady();
  }

  private async waitForStableSurface(): Promise<boolean> {
    if (!(await this.waitForSurface())) {
      return false;
    }
    for (let attempt = 0; attempt < 8; attempt++) {
      const gen: number = this.controller.generation;
      const sid: string = this.controller.surfaceId;
      const w: number = this.controller.surfaceWidth;
      const h: number = this.controller.surfaceHeight;
      await sleep(400);
      if (this.surfaceReady() &&
          this.controller.generation === gen &&
          this.controller.surfaceId === sid &&
          this.controller.surfaceWidth === w &&
          this.controller.surfaceHeight === h) {
        appendStageLog(`surface stable id=${sid} ${w}x${h} gen=${gen}`);
        return true;
      }
      appendStageLog(`surface settling gen=${gen} -> ${this.controller.generation}`);
    }
    return false;
  }

  private async waitForInstall(): Promise<string> {
    for (let i = 0; i < 360; i++) {
      const status: string = wprinterp.getWprStatus();
      if (status.startsWith('导入完成，结果=') ||
          status.startsWith('初始化失败') ||
          status.startsWith('运行库加载失败') ||
          status.startsWith('内部调用返回空') ||
          status.startsWith('内部组件缺失') ||
          status.startsWith('运行异常')) {
        return status;
      }
      await sleep(500);
    }
    return 'timeout';
  }

  private async importXap(): Promise<void> {
    if (this.importing || this.page === 'game') {
      return;
    }
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(getContext());
      const uris: string[] = await documentPicker.select(options);
      if (!uris || uris.length === 0) {
        return;
      }
      this.importing = true;
      this.importingMessage = '正在准备运行环境…';
      this.statusMessage = '';
      await stageFnaRuntime();
      this.importingMessage = '正在解压 XAP…';
      const xapDir: string = await extractXap(uris[0]);
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.importingMessage = '正在准备游戏…';
      const started: string = wprinterp.installXap(runtimeDll, ctx.filesDir, xapDir);
      appendStageLog(`installXap returned: ${started}`);
      if (started.indexOf('started') < 0) {
        this.importing = false;
        this.statusMessage = `导入失败：${started}`;
        return;
      }
      const finalStatus: string = await this.waitForInstall();
      this.importing = false;
      if (finalStatus === '导入完成，结果=0') {
        this.statusMessage = '导入完成，点击游戏列表中的“运行”开始游戏';
        await this.refreshGames();
      } else if (finalStatus.startsWith('导入完成，结果=')) {
        this.hasFailure = true;
        if (!this.notifyUnsupportedDialog('暂不支持该 XAP')) {
          this.statusMessage = `导入失败（${finalStatus}）`;
        }
      } else {
        this.hasFailure = true;
        if (!this.notifyUnsupportedDialog('暂不支持该 XAP')) {
          this.statusMessage = `导入失败：${finalStatus}`;
        }
      }
    } catch (err) {
      this.importing = false;
      this.statusMessage = `导入失败：${JSON.stringify(err)}`;
      appendStageLog(`import failed: ${JSON.stringify(err)}`);
    }
  }

  private composeLogs(): void {
    const hostTail = readLogTail('wpr_host.log', 16000);
    const host = hostTail.length > 6000 ? hostTail.substring(hostTail.length - 6000) : hostTail;
    const nativeLog = readLogTail('wpr_native.log', 6000);
    const stageAll = readLogTail('fna_stage.log', 6000);
    const stage = stageAll.length > 2500 ? stageAll.substring(stageAll.length - 2500) : stageAll;
    const stdio = readLogTail('wpr_stdio.log', 300000);
    const crash = readLogTail('wpr_crash.log', 16000);
    const failure = findFailureText(stdio);
    const hostError = findLastError(hostTail);
    let text: string = '';
    if (failure.length > 0) {
      text += `--- 错误 ---\n${failure}\n\n`;
    } else if (hostError.length > 0) {
      text += `--- 最后错误 ---\n${hostError}\n\n`;
    }
    if (crash !== '(missing)' && crash.trim().length > 0) {
      text += `--- 崩溃 ---\n${crash}\n\n`;
    }
    text += `--- 运行宿主 ---\n${host}\n--- 原生日志 ---\n${nativeLog}\n--- 启动阶段 ---\n${stage}\n--- 标准输出 ---\n${stdio}`;
    this.logsText = text;
    this.logsTitle = (failure.length > 0 || (crash !== '(missing)' && crash.trim().length > 0)) ? '运行异常日志' : '运行日志';
    this.copyMessage = '';
    this.page = 'logs';
  }

  private async copyLogs(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.logsText);
      const board = pasteboard.getSystemPasteboard();
      await board.setData(data);
      this.copyMessage = '已复制到剪贴板，可以直接粘贴发送';
    } catch (e) {
      this.copyMessage = '复制失败';
    }
  }

  private handleTouch(event: TouchEvent): void {
    if (!event.changedTouches || event.changedTouches.length === 0) {
      return;
    }
    const changed: TouchObject[] = event.changedTouches;
    let action: number = 3;
    if (event.type === TouchType.Down) {
      action = 0;
    } else if (event.type === TouchType.Move) {
      action = 1;
    } else if (event.type === TouchType.Up) {
      action = 2;
    }
    const pxWidth: number = this.controller.surfaceWidth;
    const pxHeight: number = this.controller.surfaceHeight;
    const useSurfacePixels: boolean = pxWidth > 0 && pxHeight > 0;
    if (!useSurfacePixels && (this.touchWidth <= 0 || this.touchHeight <= 0)) {
      this.touchStatus = 'touch but surface not ready';
      return;
    }
    const uiContext = this.getUIContext();
    for (let i = 0; i < changed.length; i++) {
      const touch: TouchObject = changed[i];
      let x: number = 0;
      let y: number = 0;
      if (useSurfacePixels) {
        x = uiContext.vp2px(touch.x) / pxWidth;
        y = uiContext.vp2px(touch.y) / pxHeight;
      } else {
        x = touch.x / this.touchWidth;
        y = touch.y / this.touchHeight;
      }
      let result: string = 'sendTouch not called';
      try {
        result = wprinterp.sendTouch(action, touch.id, x, y);
      } catch (err) {
        result = 'sendTouch threw';
      }
      if (action === 0) {
        this.touchStatus = `touch down id=${touch.id}`;
        if (!this.touchEventLogged) {
          this.touchEventLogged = true;
          appendStageLog(`touch down id=${touch.id} x=${touch.x} y=${touch.y} surface=${pxWidth}x${pxHeight} area=${this.touchWidth}x${this.touchHeight} n=${x.toFixed(3)},${y.toFixed(3)} => ${result}`);
        }
      } else if (action === 2) {
        this.touchStatus = `touch up id=${touch.id}`;
      }
    }
  }

  build() {
    Stack() {
      if (this.page === 'game' && this.gameViewMounted) {
        Stack() {
          XComponent({ type: XComponentType.SURFACE, controller: this.controller })
            .width('100%')
            .height('100%')
            .backgroundColor('#000000')

          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#00000000')
            .hitTestBehavior(HitTestMode.Block)
            .onTouch((event: TouchEvent) => {
              this.handleTouch(event);
            })
        }
        .width('100%')
        .height('100%')
        .onAreaChange((oldValue: Area, newValue: Area) => {
          const w: number = Number(newValue.width);
          const h: number = Number(newValue.height);
          if (w > 0 && h > 0 && (w !== this.touchWidth || h !== this.touchHeight)) {
            this.touchWidth = w;
            this.touchHeight = h;
            appendStageLog(`stack area ${w}x${h}`);
          }
        })
      }

      if (this.page === 'game') {
        Row() {
          Button('退出')
            .fontSize(12)
            .height(30)
            .padding({ left: 12, right: 12 })
            .backgroundColor('#66000000')
            .fontColor('#E6FFFFFF')
            .borderRadius(15)
            .onClick(() => {
              this.exitGameToLibrary();
            })
        }
        .width('100%')
        .height(44)
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Top)
        .padding({ top: 8, right: 14 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.page === 'library') {
        Column() {
          Row() {
            Image($r('app.media.app_icon'))
              .width(40)
              .height(40)
              .borderRadius(11)
            Column() {
              Text('XAP 运行器')
                .fontSize(27)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Text('本地 XAP 兼容运行环境')
                .fontSize(12)
                .fontColor('#8F93A0')
            }
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 11 })
            .layoutWeight(1)

            Button('导入 XAP')
              .fontSize(14)
              .height(38)
              .padding({ left: 15, right: 15 })
              .backgroundColor('#7B2CBF')
              .fontColor('#FFFFFF')
              .borderRadius(19)
              .onClick(() => {
                this.importXap();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('我的游戏')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
            Text(`共 ${this.games.length} 个`)
              .fontSize(12)
              .fontColor('#8F93A0')
              .margin({ left: 8 })
            Blank()
            Button('日志')
              .fontSize(12)
              .height(32)
              .padding({ left: 13, right: 13 })
              .backgroundColor('#20222B')
              .fontColor('#B9BBC6')
              .borderRadius(16)
              .onClick(() => {
                this.composeLogs();
              })
            Button('关于')
              .fontSize(12)
              .height(32)
              .padding({ left: 13, right: 13 })
              .backgroundColor('#20222B')
              .fontColor('#B9BBC6')
              .borderRadius(16)
              .margin({ left: 8 })
              .onClick(() => {
                this.page = 'about';
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 22 })

          if (this.hasFailure) {
            Row() {
              Text('上次运行出现异常')
                .fontSize(13)
                .fontColor('#FFD7D7')
                .layoutWeight(1)
              Button('查看日志')
                .fontSize(12)
                .height(30)
                .padding({ left: 12, right: 12 })
                .backgroundColor('#5A1F1F')
                .fontColor('#FFD7D7')
                .borderRadius(15)
                .onClick(() => {
                  this.composeLogs();
                })
            }
            .width('100%')
            .padding({ left: 14, right: 8, top: 7, bottom: 7 })
            .backgroundColor('#3A1515')
            .borderRadius(13)
            .margin({ top: 12 })
          }

          if (this.loadingGames) {
            Column({ space: 12 }) {
              LoadingProgress()
                .width(44)
                .height(44)
                .color('#9D4EDD')
              Text('正在读取游戏库…')
                .fontSize(13)
                .fontColor('#8F93A0')
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else if (this.games.length === 0) {
            Column({ space: 12 }) {
              Image($r('app.media.game_placeholder'))
                .width(96)
                .height(96)
                .objectFit(ImageFit.Cover)
                .borderRadius(22)
                .opacity(0.9)
              Text('还没有导入游戏')
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
              Text('点击右上角「导入 XAP」，把本地的 WP7/WP8 XAP 文件加入游戏库')
                .fontSize(13)
                .fontColor('#8F93A0')
                .textAlign(TextAlign.Center)
                .width('82%')
              Button('导入 XAP')
                .fontSize(15)
                .height(42)
                .padding({ left: 26, right: 26 })
                .backgroundColor('#7B2CBF')
                .fontColor('#FFFFFF')
                .borderRadius(21)
                .onClick(() => {
                  this.importXap();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 12 }) {
              ForEach(this.games, (game: GameInfo) => {
                ListItem() {
                  Row() {
                    GameIcon({ iconFile: game.IconFile })
                    Column() {
                      Text(game.Name)
                        .fontSize(17)
                        .fontWeight(FontWeight.Medium)
                        .fontColor('#FFFFFF')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${game.Author}  ·  v${game.Version}`)
                        .fontSize(12)
                        .fontColor('#A0A3AD')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ top: 3 })
                      if (game.Publisher.length > 0) {
                        Text(game.Publisher)
                          .fontSize(11)
                          .fontColor('#6F7380')
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .margin({ top: 2 })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    .margin({ left: 14, right: 10 })

                    Button('运行')
                      .fontSize(14)
                      .height(38)
                      .padding({ left: 16, right: 16 })
                      .backgroundColor('#7B2CBF')
                      .fontColor('#FFFFFF')
                      .borderRadius(19)
                      .onClick(() => {
                        this.runGame(game);
                      })
                    Button('删除')
                      .fontSize(12)
                      .height(30)
                      .padding({ left: 10, right: 10 })
                      .backgroundColor('#3A2228')
                      .fontColor('#FF9AA2')
                      .borderRadius(15)
                      .margin({ left: 6 })
                      .onClick(() => {
                        this.deleteGame(game);
                      })
                  }
                  .width('100%')
                  .padding(14)
                  .backgroundColor('#191B22')
                  .borderRadius(18)
                }
              }, (game: GameInfo) => game.ProductId)
            }
            .width('100%')
            .layoutWeight(1)
            .margin({ top: 14 })
            .padding({ bottom: 10 })
            .scrollBar(BarState.Off)
          }

          if (this.statusMessage.length > 0) {
            Text(this.statusMessage)
              .fontSize(12)
              .fontColor('#A0A3AD')
              .textAlign(TextAlign.Center)
              .width('100%')
              .margin({ top: 8, bottom: 8 })
          }

          Text('仅提供本地兼容运行环境，不包含游戏；与任何平台或游戏厂商无关联。')
            .fontSize(10)
            .fontColor('#6F7380')
            .textAlign(TextAlign.Center)
            .width('100%')
            .margin({ top: 4, bottom: 6 })
        }
        .width('100%')
        .height('100%')
        .padding({ left: 18, right: 18, top: 14 })
        .backgroundColor('#0E0F14')
      }

      if (this.page === 'about') {
        Column() {
          Row() {
            Button('返回')
              .fontSize(13)
              .height(34)
              .padding({ left: 14, right: 14 })
              .backgroundColor('#20222B')
              .fontColor('#D7D9E2')
              .borderRadius(17)
              .onClick(() => {
                this.page = 'library';
              })
            Text('关于')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .margin({ left: 12 })
            Blank()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Column({ space: 12 }) {
              Text('XAP 运行器')
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .width('100%')
              Text(`版本 ${APP_VERSION}`)
                .fontSize(12)
                .fontColor('#8F93A0')
                .width('100%')
              Text('免责声明')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .width('100%')
                .margin({ top: 10 })
              Text('本应用是本地 XAP 兼容运行环境，不包含任何游戏本体、游戏资源或账号服务。游戏名称、图标和内容由你导入的 XAP 提供，相关商标和版权归其各自权利人所有。')
                .fontSize(13)
                .fontColor('#B9BBC6')
                .lineHeight(20)
                .width('100%')
              Text('本应用与任何平台、游戏开发商或发行商没有关联，也未获得其官方认可或授权。')
                .fontSize(13)
                .fontColor('#B9BBC6')
                .lineHeight(20)
                .width('100%')
              Text('请仅导入你合法拥有并有权使用的 XAP 文件。本应用不提供游戏下载、XAP 解密或绕过技术措施的功能。')
                .fontSize(13)
                .fontColor('#B9BBC6')
                .lineHeight(20)
                .width('100%')
              Text('开源组件')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .width('100%')
                .margin({ top: 10 })
              Text('本应用包含 FNA、FNA3D、Mono、SDL2、FAudio、Theorafile、LLVM libc++ 等第三方组件。各组件的版权和许可证见仓库 THIRD_PARTY_NOTICES.md 与 third_party/licenses/。部分兼容层组件的授权信息也以该清单为准。')
                .fontSize(13)
                .fontColor('#B9BBC6')
                .lineHeight(20)
                .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ bottom: 24 })
          }
          .width('100%')
          .layoutWeight(1)
          .margin({ top: 12 })
          .backgroundColor('#111318')
          .padding(16)
          .borderRadius(16)
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 14 })
        .backgroundColor('#0E0F14')
      }

      if (this.page === 'logs') {
        Column() {
          Row() {
            Button('返回')
              .fontSize(13)
              .height(34)
              .padding({ left: 14, right: 14 })
              .backgroundColor('#20222B')
              .fontColor('#D7D9E2')
              .borderRadius(17)
              .onClick(() => {
                this.page = 'library';
                this.copyMessage = '';
              })
            Text(this.logsTitle)
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .margin({ left: 12 })
            Blank()
            Button('复制')
              .fontSize(13)
              .height(34)
              .padding({ left: 14, right: 14 })
              .backgroundColor('#7B2CBF')
              .fontColor('#FFFFFF')
              .borderRadius(17)
              .onClick(() => {
                this.copyLogs();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.copyMessage.length > 0) {
            Text(this.copyMessage)
              .fontSize(12)
              .fontColor('#9D4EDD')
              .margin({ top: 8 })
              .width('100%')
          }

          Scroll() {
            Text(this.logsText.length > 0 ? this.logsText : '(no logs)')
              .fontSize(11)
              .fontFamily('monospace')
              .lineHeight(17)
              .fontColor('#D8DAE3')
              .textAlign(TextAlign.Start)
              .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .margin({ top: 10 })
          .backgroundColor('#111318')
          .padding(12)
          .borderRadius(14)
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        .backgroundColor('#0E0F14')
      }

      if (this.page === 'game' && this.loadingGame) {
        Column({ space: 14 }) {
          LoadingProgress()
            .width(44)
            .height(44)
            .color('#9D4EDD')
          Text('正在启动游戏…')
            .fontSize(15)
            .fontColor('#FFFFFF')
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#CC000000')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.Block)
      }

      if (this.importing) {
        Column() {
          Column({ space: 14 }) {
            LoadingProgress()
              .width(48)
              .height(48)
              .color('#9D4EDD')
            Text(this.importingMessage)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
            Text('首次导入需要准备运行环境，请稍候')
              .fontSize(12)
              .fontColor('#8F93A0')
              .textAlign(TextAlign.Center)
          }
          .padding(26)
          .backgroundColor('#191B22')
          .borderRadius(20)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.Block)
      }
      if (this.dialogMessage.length > 0) {
        Column() {
          Column({ space: 14 }) {
            Text(this.dialogTitle)
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .width('100%')
            Text(this.dialogMessage)
              .fontSize(13)
              .fontColor('#C9CCD6')
              .lineHeight(20)
              .width('100%')
            Row({ space: 10 }) {
              if (this.dialogCancelText.length > 0) {
                Button(this.dialogCancelText)
                  .fontSize(14)
                  .height(38)
                  .layoutWeight(1)
                  .backgroundColor('#2A2D37')
                  .fontColor('#D7D9E2')
                  .borderRadius(19)
                  .onClick(() => {
                    this.closeDialog();
                  })
              }
              Button(this.dialogConfirmText.length > 0 ? this.dialogConfirmText : '知道了')
                .fontSize(14)
                .height(38)
                .layoutWeight(1)
                .backgroundColor('#7B2CBF')
                .fontColor('#FFFFFF')
                .borderRadius(19)
                .onClick(() => {
                  this.confirmDialog();
                })
            }
            .width('100%')
          }
          .padding(20)
          .width('82%')
          .backgroundColor('#1A1C24')
          .borderRadius(16)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor('#99000000')
        .onClick(() => {
          // Swallow taps on the dimmed background; child buttons still receive clicks.
        })
      }
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.TopStart)
    .backgroundColor('#0E0F14')
  }
}
