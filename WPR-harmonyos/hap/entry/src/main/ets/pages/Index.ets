import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';
import picker from '@ohos.file.picker';

const APP_VERSION = '0.0.20';
const FNA_RUNTIME_ZIP = 'fna_runtime.zip';
const SAMPLE_XAP = 'sample_touchtaprandombal.xap';
const FNA_RUNTIME_REV = '0.0.20';
const FNA_DIR_NAME = 'fna';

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

function resetFnaRunLogs(): void {
  truncateLog('fna_managed.log');
  truncateLog('fna_native.log');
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

  onSurfaceCreated(surfaceId: string): void {
    this.surfaceId = surfaceId;
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    this.surfaceId = surfaceId;
    this.surfaceWidth = rect.surfaceWidth;
    this.surfaceHeight = rect.surfaceHeight;
  }

  onSurfaceDestroyed(surfaceId: string): void {
    if (this.surfaceId === surfaceId) {
      this.surfaceId = '';
      this.surfaceWidth = 0;
      this.surfaceHeight = 0;
    }
  }
}

@Entry
@Component
struct Index {
  @State report: string = 'Choose a WP7/8 XAP to install and run.';
  @State stageStatus: string = '';
  @State fnaStatus: string = 'FNA not started';
  @State wprStatus: string = 'WPR not started';
  @State showDebug: boolean = false;
  @State touchStatus: string = 'touch: no event yet';
  private controller: FnaSurfaceController = new FnaSurfaceController();
  private timerId: number = -1;
  private touchWidth: number = 0;
  private touchHeight: number = 0;
  private touchEventLogged: boolean = false;

  aboutToAppear(): void {
    this.timerId = setInterval(() => {
      const wpr: string = wprinterp.getWprStatus();
      this.wprStatus = wpr.length > 400 ? `${wpr.substring(0, 400)}...` : wpr;
      const fna: string = wprinterp.getFnaStatus();
      this.fnaStatus = fna.length > 400 ? `${fna.substring(0, 400)}...` : fna;
      if (wpr.startsWith('WPR exited') &&
          (this.stageStatus.startsWith('Installing') ||
           this.stageStatus.startsWith('Starting') ||
           this.stageStatus.startsWith('Staging'))) {
        this.stageStatus = 'WPR run finished';
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private surfaceReady(): boolean {
    return this.controller.surfaceId !== '' && this.controller.surfaceWidth > 0 && this.controller.surfaceHeight > 0;
  }

  private async startFna(): Promise<void> {
    resetFnaRunLogs();
    appendStageLog(`=== startFna ${new Date().toISOString()} ===`);
    if (!this.surfaceReady()) {
      this.stageStatus = 'FNA surface not ready yet';
      appendStageLog('surface not ready');
      return;
    }

    appendStageLog(`surface=${this.controller.surfaceId} size=${this.controller.surfaceWidth}x${this.controller.surfaceHeight}`);
    this.stageStatus = 'FNA staging runtime (zip extract)...';
    try {
      const assembly = await stageFnaRuntime();
      this.stageStatus = 'FNA starting...';
      this.report = wprinterp.runFna(
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        assembly
      );
      appendStageLog(`runFna returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `FNA staging failed: ${JSON.stringify(err)}`;
      appendStageLog(`stage failed: ${JSON.stringify(err)}`);
    }
  }

  private async chooseXapAndRun(): Promise<void> {
    resetWprRunLogs();
    appendStageLog('=== chooseXapAndRun ===');
    if (!this.surfaceReady()) {
      this.stageStatus = 'Surface not ready yet';
      return;
    }

    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(getContext());
      const uris: string[] = await documentPicker.select(options);
      if (!uris || uris.length === 0) {
        this.stageStatus = 'No XAP selected';
        return;
      }

      appendStageLog(`picked uri: ${uris[0]}`);
      this.stageStatus = 'Copying and extracting XAP...';
      const xapDir: string = await extractXap(uris[0]);
      appendStageLog(`xap extracted: ${xapDir}`);

      this.stageStatus = 'Staging runtime...';
      await stageFnaRuntime();

      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.touchEventLogged = false;
      this.touchStatus = 'touch: waiting (press during game)';
      this.stageStatus = 'Installing XAP (patching DLLs)...';
      this.report = wprinterp.runXap(
        runtimeDll,
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        ctx.filesDir,
        xapDir
      );
      appendStageLog(`runXap returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `XAP failed: ${JSON.stringify(err)}`;
      appendStageLog(`chooseXapAndRun failed: ${JSON.stringify(err)}`);
    }
  }

  private async runLastGame(): Promise<void> {
    resetWprRunLogs();
    appendStageLog('=== runLastGame ===');
    if (!this.surfaceReady()) {
      this.stageStatus = 'Surface not ready yet';
      return;
    }

    try {
      this.stageStatus = 'Staging runtime...';
      await stageFnaRuntime();
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.touchEventLogged = false;
      this.touchStatus = 'touch: waiting (press during game)';
      this.stageStatus = 'Starting last game...';
      this.report = wprinterp.runWpr(
        runtimeDll,
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        ctx.filesDir
      );
      appendStageLog(`runWpr returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `WPR start failed: ${JSON.stringify(err)}`;
      appendStageLog(`runLastGame failed: ${JSON.stringify(err)}`);
    }
  }

  private async runBuiltinTestXap(): Promise<void> {
    resetWprRunLogs();
    appendStageLog('=== runBuiltinTestXap ===');
    if (!this.surfaceReady()) {
      this.stageStatus = 'Surface not ready yet';
      return;
    }

    try {
      this.stageStatus = 'Extracting built-in test XAP...';
      const ctx = getContext();
      const zipPath = stageRawFile('test_fnaprobe.xap');
      const stage = `${ctx.filesDir}/xap_stage`;
      removeDirIfExists(stage);
      fs.mkdirSync(stage);
      await zlib.decompressFile(zipPath, stage);

      this.stageStatus = 'Staging runtime...';
      await stageFnaRuntime();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.touchEventLogged = false;
      this.touchStatus = 'touch: waiting (press during game)';
      this.stageStatus = 'Installing built-in test XAP...';
      this.report = wprinterp.runXap(
        runtimeDll,
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        ctx.filesDir,
        stage
      );
      appendStageLog(`runXap(builtin) returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `built-in XAP failed: ${JSON.stringify(err)}`;
      appendStageLog(`runBuiltinTestXap failed: ${JSON.stringify(err)}`);
    }
  }

  // Public XNA sample: TouchTapRandomBall from the O'Reilly
  // "Windows Phone 7 XNA Cookbook" example repository. It exercises a real
  // WP7 XNA XAP (split XNA assembly references, XNB content, SpriteBatch,
  // SpriteFont, TouchPanel and GamePad polling).
  private async runSampleXap(): Promise<void> {
    resetWprRunLogs();
    appendStageLog('=== runSampleXap (TouchTapRandomBall) ===');
    if (!this.surfaceReady()) {
      this.stageStatus = 'Surface not ready yet';
      return;
    }
    try {
      this.stageStatus = 'Extracting public XNA sample...';
      const ctx = getContext();
      const zipPath = stageRawFile(SAMPLE_XAP);
      const stage = `${ctx.filesDir}/xap_stage`;
      removeDirIfExists(stage);
      fs.mkdirSync(stage);
      await zlib.decompressFile(zipPath, stage);

      this.stageStatus = 'Staging runtime...';
      await stageFnaRuntime();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.touchEventLogged = false;
      this.touchStatus = 'touch: waiting (press during game)';
      this.stageStatus = 'Installing public XNA sample...';
      this.report = wprinterp.runXap(
        runtimeDll,
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        ctx.filesDir,
        stage
      );
      appendStageLog(`runXap(sample) returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `sample failed: ${JSON.stringify(err)}`;
      appendStageLog(`runSampleXap failed: ${JSON.stringify(err)}`);
    }
  }

  private async runSelfTest(): Promise<void> {
    resetWprRunLogs();
    try {
      this.stageStatus = 'Running WPR file self-test...';
      await stageFnaRuntime();
      const ctx = getContext();
      const runtimeDll: string = `${ctx.filesDir}/${FNA_DIR_NAME}/WPR.dll`;
      this.report = wprinterp.runWprSelfTest(runtimeDll, ctx.filesDir);
      this.stageStatus = 'WPR file self-test finished';
    } catch (err) {
      this.stageStatus = `self-test failed: ${JSON.stringify(err)}`;
    }
  }

  private handleTouch(event: TouchEvent): void {
    if (!event.changedTouches || event.changedTouches.length === 0) {
      this.touchStatus = 'touch event without changedTouches';
      appendStageLog('touch event without changedTouches');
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
      this.touchStatus = `touch but surface not ready (${pxWidth}x${pxHeight})`;
      appendStageLog(`touch without dimensions surface=${pxWidth}x${pxHeight} area=${this.touchWidth}x${this.touchHeight}`);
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
        result = `sendTouch threw ${JSON.stringify(err)}`;
      }
      if (action === 0) {
        this.touchStatus = `touch down id=${touch.id} n=${x.toFixed(3)},${y.toFixed(3)} => ${result}`;
        if (!this.touchEventLogged) {
          this.touchEventLogged = true;
          appendStageLog(`touch down id=${touch.id} x=${touch.x} y=${touch.y} px=${pxWidth}x${pxHeight} area=${this.touchWidth}x${this.touchHeight} n=${x.toFixed(3)},${y.toFixed(3)} => ${result}`);
        }
      } else if (action === 2) {
        this.touchStatus = `touch up id=${touch.id} => ${result}`;
      } else if (action === 3) {
        this.touchStatus = `touch cancel id=${touch.id} => ${result}`;
      }
    }
  }

  private showWprLog(): void {
    const hostTail = readLogTail('wpr_host.log', 16000);
    const host = hostTail.length > 4000 ? hostTail.substring(hostTail.length - 4000) : hostTail;
    const nativeLog = readLogTail('wpr_native.log', 2000);
    const stageAll = readLogTail('fna_stage.log', 4000);
    const stage = stageAll.length > 1200 ? stageAll.substring(stageAll.length - 1200) : stageAll;
    const hostError = findLastError(hostTail);
    const stageError = findLastError(stageAll);
    let prefix = '';
    if (hostError.length > 0) {
      prefix = `--- LAST ERROR ---\n${hostError}\n`;
    } else if (stageError.length > 0) {
      prefix = `--- LAST STAGE ERROR ---\n${stageError}\n`;
    }
    this.report = `${prefix}--- WPR host ---\n${host}\n--- WPR native ---\n${nativeLog}\n--- stage ---\n${stage}`;
  }

  private showFnaLog(): void {
    const stage = readLogTail('fna_stage.log', 1500);
    const nativeLog = readLogTail('fna_native.log', 2000);
    const managed = readLogTail('fna_managed.log', 2500);
    this.report = `--- managed ---\n${managed}\n--- native ---\n${nativeLog}\n--- stage ---\n${stage}`;
  }

  build() {
    Column() {
      Text(`WPR -> HarmonyOS v${APP_VERSION}`)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .margin({ top: 16, bottom: 8 })

      Button('Choose XAP & Run')
        .width('80%')
        .margin({ bottom: 8 })
        .onClick(() => {
          this.chooseXapAndRun();
        })

      Button('Run last game')
        .width('80%')
        .margin({ bottom: 8 })
        .onClick(() => {
          this.runLastGame();
        })

      Button('Show WPR log')
        .width('80%')
        .margin({ bottom: 8 })
        .onClick(() => {
          this.showWprLog();
        })

      Button(this.showDebug ? 'Hide diagnostics' : 'Diagnostics')
        .width('50%')
        .height(30)
        .fontSize(12)
        .margin({ bottom: 8 })
        .onClick(() => {
          this.showDebug = !this.showDebug;
        })

      if (this.showDebug) {
        Button('Probe runtime')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 6 })
          .onClick(() => {
            this.report = wprinterp.probeRuntime();
          })

        Button('Start FNA probe (SDL2)')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 6 })
          .onClick(() => {
            this.startFna();
          })

        Button('Run built-in test XAP')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 6 })
          .onClick(() => {
            this.runBuiltinTestXap();
          })

        Button('Run public XNA sample')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 6 })
          .onClick(() => {
            this.runSampleXap();
          })

        Button('WPR file self-test')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 6 })
          .onClick(() => {
            this.runSelfTest();
          })

        Button('Show FNA log')
          .width('60%')
          .height(32)
          .fontSize(12)
          .margin({ bottom: 8 })
          .onClick(() => {
            this.showFnaLog();
          })
      }

      Text(this.stageStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(2)
        .height(40)
        .margin({ bottom: 2 })

      Text(this.wprStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(5)
        .height(74)
        .margin({ bottom: 6 })

      Scroll() {
        Text(this.report)
          .fontSize(11)
          .fontFamily('monospace')
          .textAlign(TextAlign.Start)
          .width('100%')
      }
      .height(110)
      .width('92%')
      .backgroundColor('#1F1F1F')
      .padding(8)
      .margin({ bottom: 8 })

      Text(this.touchStatus)
        .fontSize(10)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(2)
        .height(30)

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
      .layoutWeight(1)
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
    .width('100%')
    .height('100%')
    .padding(12)
  }
}
